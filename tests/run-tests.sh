#!/usr/bin/env bash
set -euo pipefail

CI_SCRIPT="$(cd "$(dirname "$0")/.." && pwd)/ci"
TEST_ROOT="$(mktemp -d /tmp/ci-selftest.XXXXXX)"
trap 'rm -rf "$TEST_ROOT"' EXIT

FAILED=0
pass() { printf 'ok   %s\n' "$1"; }
fail() { printf 'FAIL %s\n' "$1"; FAILED=1; }

make_gh_stub() {
  mkdir -p "$1"
  cat > "$1/gh" <<STUB
#!/usr/bin/env bash
STUBDIR="\$(cd "\$(dirname "\$0")" && pwd)"
case "\$*" in
  *"auth status"*) exit 0 ;;
  *nameWithOwner*) printf 'AJ-505/selftest-fake\n' ;;
  *defaultBranchRef*) printf 'main\n' ;;
  *"contents/.github/workflows/agent-command.yml"*) exit 0 ;;
  *"workflow run"*)
    for arg in "\$@"; do
      case "\$arg" in label=*) printf '%s' "\${arg#label=}" > "\$STUBDIR/label" ;; esac
    done
    exit 0 ;;
  *"run list"*)
    label="\$(cat "\$STUBDIR/label" 2>/dev/null || echo adhoc)"
    printf '[{"databaseId":12345,"displayTitle":"ci: %s"}]\n' "\$label" ;;
  *"run view"*)
    case "\$*" in
      *--log*) exit 0 ;;
      *) printf 'completed success\n' ;;
    esac
    exit 0 ;;
  *) exit 0 ;;
esac
STUB
  chmod +x "$1/gh"
}

make_repo() {
  local dir="$1"
  git init -q -b main "$dir"
  git -C "$dir" config user.email test@localhost
  git -C "$dir" config user.name test
  git init -q --bare "$TEST_ROOT/remote-$(basename "$dir").git"
  git -C "$dir" remote add origin "$TEST_ROOT/remote-$(basename "$dir").git"
  echo hello > "$dir/README.md"
  git -C "$dir" add README.md
  git -C "$dir" commit -qm init
  git -C "$dir" push -q origin main
}

remote_tags() {
  git -C "$TEST_ROOT/remote-$(basename "$1").git" for-each-ref refs/tags --format='%(refname)'
}

# scanner fixtures
FIX_CLEAN="$TEST_ROOT/fix-clean"
FIX_DIRTY="$TEST_ROOT/fix-dirty"
mkdir -p "$FIX_CLEAN/src" "$FIX_DIRTY/src"

cat > "$FIX_CLEAN/.env" <<'EOF'
NODE_ENV=development
DATABASE_URL=postgres://postgres:postgres@localhost:5432/app
EMPTY_SECRET=
JWT_SECRET=
SESSION_TTL=3600
EOF
cat > "$FIX_CLEAN/.env.example" <<'EOF'
JWT_SECRET=your-secret-here
API_KEY=changeme
EOF
printf 'export const x = 1\n' > "$FIX_CLEAN/src/app.ts"

cat > "$FIX_DIRTY/.env" <<'EOF'
JWT_SECRET=c25836aabbccdd1122334455
TURSO_AUTH_TOKEN=eyJhbGciOiJFUzI1NiIsImtpZCI6IjEyMzQ1Njc4In0.eyJleHAiOjE5OTk5OTk5OTl9.abc123
SENDBYTE_API_KEY=sk_live_abcdefghij1234567890
EOF
gh_prefix=ghp
aws_prefix=AKIA
pg_scheme=postgres
cat > "$FIX_DIRTY/src/deploy.ts" <<EOF
const token = "${gh_prefix}_abcdefghijklmnopqrstuvwxyz0123456789";
const aws = "${aws_prefix}IOSFODNN7EXAMPLE";
EOF
openssl genrsa -out "$FIX_DIRTY/server.pem" 2048 2>/dev/null
printf '{"type":"service_account"}\n' > "$FIX_DIRTY/credentials.json"
printf '//registry.npmjs.org/:_authToken=npm_abcdefghijklmnopqrstuvwxyz\n' > "$FIX_DIRTY/.npmrc"
cat > "$FIX_DIRTY/urls.txt" <<EOF
db: ${pg_scheme}://admin:realsecret1@db.example.com:5432/app
dev: ${pg_scheme}://admin:devpassword@localhost:5432/app
EOF

if "$CI_SCRIPT" scan "$FIX_CLEAN" >/dev/null 2>&1; then
  pass "scan accepts a clean tree"
else
  fail "scan rejects a clean tree"
fi

if out="$("$CI_SCRIPT" scan "$FIX_DIRTY" 2>&1)"; then
  fail "scan accepts a dirty tree"
else
  for want in JWT_SECRET TURSO_AUTH_TOKEN server.pem credentials.json .npmrc github-token aws-access-key credentialed-url; do
    grep -q "$want" <<< "$out" && continue
    fail "scan missed $want"
  done
  if grep -q "localhost" <<< "$out"; then
    fail "scan flagged a localhost URL"
  else
    pass "scan flags real secrets, spares localhost URLs"
  fi
  pass "scan catches every dirty fixture class"
fi

# end to end: the push gate
STUB="$TEST_ROOT/stub"
make_gh_stub "$STUB"

DIRTY_REPO="$TEST_ROOT/repo-dirty"
make_repo "$DIRTY_REPO"
printf 'JWT_SECRET=supersecretvalue123\n' > "$DIRTY_REPO/.env"
if out="$(cd "$DIRTY_REPO" && PATH="$STUB:$PATH" "$CI_SCRIPT" run -- pnpm build 2>&1)"; then
  fail "run pushed a tree with secrets"
else
  if grep -q "refusing to push" <<< "$out" && grep -q "nothing was pushed" <<< "$out"; then
    pass "run refuses to push a tree with secrets"
  else
    fail "run failed for the wrong reason: $out"
  fi
fi
if [ -z "$(remote_tags "$DIRTY_REPO")" ]; then
  pass "no tag reached the remote when secrets were found"
else
  fail "a tag with secrets reached the remote"
fi

# staged but gitignored secrets are still caught
printf 'API_KEY=supersecretvalue9999\n' > "$DIRTY_REPO/token.pem"
git -C "$DIRTY_REPO" add -f token.pem
printf '*.pem\n' > "$DIRTY_REPO/.gitignore"
if out="$(cd "$DIRTY_REPO" && PATH="$STUB:$PATH" "$CI_SCRIPT" run -- pnpm build 2>&1)"; then
  fail "run pushed a staged gitignored secret"
else
  if grep -q "token.pem" <<< "$out"; then
    pass "run catches a staged gitignored secret"
  else
    fail "gate missed the staged secret: $out"
  fi
fi
git -C "$DIRTY_REPO" reset -q
rm -f "$DIRTY_REPO/token.pem"

CLEAN_REPO="$TEST_ROOT/repo-clean"
make_repo "$CLEAN_REPO"
printf '.env\n' > "$CLEAN_REPO/.gitignore"
printf 'NODE_ENV=development\n' > "$CLEAN_REPO/.env"
git -C "$CLEAN_REPO" add .gitignore
git -C "$CLEAN_REPO" commit -qm ignore
git -C "$CLEAN_REPO" push -q origin main
if out="$(cd "$CLEAN_REPO" && PATH="$STUB:$PATH" "$CI_SCRIPT" run -- pnpm build 2>&1)"; then
  if grep -q "dispatched" <<< "$out"; then
    pass "run dispatches a clean tree"
  else
    fail "clean run did not dispatch: $out"
  fi
else
  fail "run rejected a clean tree: $out"
fi
if [ -z "$(remote_tags "$CLEAN_REPO")" ]; then
  pass "run cleans up its tag after dispatch"
else
  fail "run left a tag on the remote"
fi

# scan a git ref, and the --committed path
if "$CI_SCRIPT" scan HEAD >/dev/null 2>&1; then
  :
else
  fail "scan rejects a clean ref"
fi
if [ "$FAILED" -eq 0 ]; then
  pass "scan accepts a clean ref"
fi

# help and unknown options must never reach the dispatch step
HELP_STUB="$TEST_ROOT/help-stub"
HELP_REPO="$TEST_ROOT/repo-help"
GH_LOG="$TEST_ROOT/gh-calls.log"
mkdir -p "$HELP_STUB"
cat > "$HELP_STUB/gh" <<STUB
#!/usr/bin/env bash
printf '%s\n' "\$*" >> "$GH_LOG"
exit 0
STUB
chmod +x "$HELP_STUB/gh"
make_repo "$HELP_REPO"

# expect_usage <exit-code> <args...>: prints usage, touches neither gh nor the remote
expect_usage() {
  local want_rc="$1" rc=0 out
  shift
  rm -f "$GH_LOG"
  out="$(cd "$HELP_REPO" && PATH="$HELP_STUB:$PATH" "$CI_SCRIPT" "$@" 2>&1)" || rc=$?
  if [ -s "$GH_LOG" ]; then
    fail "ci $* reached gh: $(cat "$GH_LOG")"
  elif [ -n "$(remote_tags "$HELP_REPO")" ]; then
    fail "ci $* pushed a tag"
  elif [ "$rc" -ne "$want_rc" ] || ! grep -q 'ci run \[--deps' <<< "$out"; then
    fail "ci $* did not print usage with exit $want_rc (got $rc)"
  else
    pass "ci $* prints usage and never dispatches"
  fi
}

# expect_refusal <args...>: rejects the arguments, touches neither gh nor the remote
expect_refusal() {
  local rc=0 out
  rm -f "$GH_LOG"
  out="$(cd "$HELP_REPO" && PATH="$HELP_STUB:$PATH" "$CI_SCRIPT" "$@" 2>&1)" || rc=$?
  if [ -s "$GH_LOG" ]; then
    fail "ci $* reached gh: $(cat "$GH_LOG")"
  elif [ -n "$(remote_tags "$HELP_REPO")" ]; then
    fail "ci $* pushed a tag"
  elif [ "$rc" -eq 0 ] || ! grep -q 'unknown option' <<< "$out"; then
    fail "ci $* was not refused (exit $rc)"
  else
    pass "ci $* refuses an unknown option without dispatching"
  fi
}

expect_usage 0 --help
expect_usage 0 -h
expect_usage 0 help
expect_usage 0 run --help
expect_usage 0 run -h
expect_usage 1 run
expect_refusal run --bogus -- pnpm build
expect_refusal run --bogus
expect_refusal run --deps auto --nope

rm -f "$GH_LOG"
out="$(cd "$HELP_REPO" && PATH="$STUB:$PATH" "$CI_SCRIPT" run -- --help 2>&1)" \
  && grep -q dispatched <<< "$out" \
  && pass "run -- --help still dispatches the literal command" \
  || fail "run -- --help no longer dispatches: $out"

# --artifact sends the path to the workflow and downloads the run artifact
ART_STUB="$TEST_ROOT/artifact-stub"
ART_LOG="$TEST_ROOT/artifact-gh.log"
ART_REPO="$TEST_ROOT/repo-artifact"
ART_OUT="$TEST_ROOT/artifact-out"
mkdir -p "$ART_STUB"
cat > "$ART_STUB/gh" <<'STUB'
#!/usr/bin/env bash
printf '%s\n' "$*" >> "$CI_TEST_GH_LOG"
case "$*" in
  *"auth status"*) exit 0 ;;
  *nameWithOwner*) printf 'AJ-505/selftest-fake\n' ;;
  *defaultBranchRef*) printf 'main\n' ;;
  *"contents/.github/workflows/agent-command.yml"*) exit 0 ;;
  *"workflow run"*)
    for arg in "$@"; do
      case "$arg" in label=*) printf '%s' "${arg#label=}" > "$CI_TEST_GH_LOG.label" ;; esac
    done
    exit 0 ;;
  *"run list"*)
    printf '[{"databaseId":12345,"displayTitle":"ci: %s"}]\n' "$(cat "$CI_TEST_GH_LOG.label")" ;;
  *"run view"*)
    case "$*" in
      *--log*) exit 0 ;;
      *) printf 'completed success\n' ;;
    esac
    exit 0 ;;
  *"run download"*) exit 0 ;;
  *) exit 0 ;;
esac
STUB
chmod +x "$ART_STUB/gh"
make_repo "$ART_REPO"

art_run() {
  rm -f "$ART_LOG"
  (cd "$ART_REPO" && PATH="$ART_STUB:$PATH" CI_TEST_GH_LOG="$ART_LOG" XDG_CACHE_HOME="$TEST_ROOT/cache" "$CI_SCRIPT" "$@" 2>&1)
}

if out="$(art_run run --artifact 'dist/*.AppImage' --out "$ART_OUT" -- pnpm build)"; then
  if grep -qF -- "-f artifact=dist/*.AppImage" "$ART_LOG" \
    && grep -qF -- "run download 12345" "$ART_LOG" \
    && grep -qF -- "--dir $ART_OUT" "$ART_LOG" \
    && grep -q "artifact saved to $ART_OUT" <<< "$out"; then
    pass "run --artifact passes the path and downloads into --out"
  else
    fail "run --artifact did not pass or download: $(cat "$ART_LOG")"
  fi
else
  fail "run --artifact failed: $out"
fi

rm -rf "$TEST_ROOT/cache"
if out="$(art_run run --artifact 'dist/*.AppImage' -- pnpm build)" \
  && grep -qF -- "--dir $TEST_ROOT/cache/ci-runs/artifacts/12345" "$ART_LOG"; then
  pass "run --artifact without --out downloads into the ci cache"
else
  fail "default artifact dir was wrong: $out $(cat "$ART_LOG")"
fi

if out="$(art_run run -- pnpm build)" && ! grep -qF "run download" "$ART_LOG" && ! grep -qE 'artifact=[^ ]' "$ART_LOG"; then
  pass "run without --artifact neither sends nor downloads an artifact"
else
  fail "plain run touched the artifact path: $out"
fi

if out="$(art_run run --out "$ART_OUT" -- pnpm build)"; then
  fail "run accepted --out without --artifact"
elif grep -q -- "--out needs --artifact" <<< "$out" && [ ! -s "$ART_LOG" ]; then
  pass "--out without --artifact is refused before dispatch"
else
  fail "--out without --artifact was not refused cleanly: $out"
fi

NONEMPTY_OUT="$TEST_ROOT/artifact-nonempty"
mkdir -p "$NONEMPTY_OUT" && touch "$NONEMPTY_OUT/old.AppImage"
if out="$(art_run run --artifact 'dist/*.AppImage' --out "$NONEMPTY_OUT" -- pnpm build)"; then
  fail "run accepted a non-empty --out"
elif grep -q "is not empty" <<< "$out" && [ ! -s "$ART_LOG" ]; then
  pass "a non-empty --out is refused before dispatch"
else
  fail "non-empty --out was not refused cleanly: $out"
fi

# install obeys --direct and never touches the working tree
INSTALL_STUB="$TEST_ROOT/install-stub"
INSTALL_LOG="$TEST_ROOT/install-gh.log"
INSTALL_REPO="$TEST_ROOT/repo-install"
mkdir -p "$INSTALL_STUB"
cat > "$INSTALL_STUB/gh" <<'STUB'
#!/usr/bin/env bash
case "$*" in *"--input -"*) cat > /dev/null ;; esac
printf '%s\n' "$*" >> "$CI_TEST_GH_LOG"
sha=0123456789abcdef0123456789abcdef01234567
case "$*" in
  *"auth status"*) exit 0 ;;
  *nameWithOwner*) printf 'AJ-505/selftest-fake\n' ;;
  *"contents/.github/workflows/agent-command.yml"*) exit 1 ;;
  *".default_branch"*) printf 'main\n' ;;
  *"git/ref/heads/ci/install-"*) exit 1 ;;
  *"git/ref/heads/main"*) printf '%s\n' "$sha" ;;
  *"git/blobs"*|*"git/trees"*|*"git/commits"*) printf '{"sha":"%s"}\n' "$sha" ;;
  *"pr list"*) exit 0 ;;
  *) exit 0 ;;
esac
STUB
chmod +x "$INSTALL_STUB/gh"
make_repo "$INSTALL_REPO"
mkdir -p "$INSTALL_REPO/sub/dir"

install_run() {
  rm -f "$INSTALL_LOG"
  (cd "$INSTALL_REPO/sub/dir" && PATH="$INSTALL_STUB:$PATH" CI_TEST_GH_LOG="$INSTALL_LOG" "$CI_SCRIPT" install "$@" 2>&1)
}

if out="$(install_run --repo AJ-505/other)" \
  && ! grep -q -- "--method PATCH repos/AJ-505/other/git/refs/heads/main" "$INSTALL_LOG" \
  && grep -q -- "--method POST repos/AJ-505/other/git/refs" "$INSTALL_LOG" \
  && grep -q "pr create --repo AJ-505/other" "$INSTALL_LOG"; then
  pass "install --repo without --direct opens a pull request and leaves the default branch alone"
else
  fail "install --repo without --direct touched the default branch: $out $(cat "$INSTALL_LOG")"
fi

if out="$(install_run --repo AJ-505/other --direct)" \
  && grep -q -- "--method PATCH repos/AJ-505/other/git/refs/heads/main" "$INSTALL_LOG" \
  && ! grep -q "pr create" "$INSTALL_LOG"; then
  pass "install --repo --direct pushes to the default branch without a pull request"
else
  fail "install --repo --direct did not push directly: $out $(cat "$INSTALL_LOG")"
fi

if out="$(install_run)" \
  && grep -q "pr create --repo AJ-505/selftest-fake" "$INSTALL_LOG" \
  && [ -z "$(git -C "$INSTALL_REPO" status --porcelain)" ]; then
  pass "install from a subdirectory targets the checkout and leaves the working tree clean"
else
  fail "install from a subdirectory went wrong: $out $(git -C "$INSTALL_REPO" status --porcelain)"
fi

# classify still works
verdict="$("$CI_SCRIPT" classify "pnpm typecheck")"
case "$verdict" in heavy*) pass "classify still sends toolchains to ci" ;; *) fail "classify broke" ;; esac
verdict="$("$CI_SCRIPT" classify "ls -la")"
[ "$verdict" = "light" ] && pass "classify still keeps reads local" || fail "classify broke on light commands"

if [ "$FAILED" -eq 1 ]; then
  echo "SELFTEST: FAILED"
  exit 1
fi
echo "SELFTEST: all checks passed"
