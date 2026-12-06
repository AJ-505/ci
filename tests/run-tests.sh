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
  *"dispatches"*)
    body="\$(cat)"
    label="\$(printf '%s' "\$body" | jq -r '.inputs.label // empty' 2>/dev/null || true)"
    printf '%s' "\$label" > "\$STUBDIR/label"
    printf '{"workflow_run_id":12345,"html_url":"https://github.com/AJ-505/selftest-fake/actions/runs/12345"}\n'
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
EOF
gh_prefix=ghp
aws_prefix=AKIA
stripe_prefix=sk_live
pg_scheme=postgres
printf 'SENDBYTE_API_KEY=%s_abcdefghij1234567890\n' "$stripe_prefix" >> "$FIX_DIRTY/.env"
cat > "$FIX_DIRTY/src/deploy.ts" <<EOF
const token = "${gh_prefix}_abcdefghijklmnopqrstuvwxyz0123456789";
const aws = "${aws_prefix}IOSFODNN7EXAMPLE";
const stripe = "${stripe_prefix}_abcdefghij1234567890";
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
  all=1
  for want in JWT_SECRET TURSO_AUTH_TOKEN server.pem credentials.json .npmrc github-token aws-access-key stripe-key credentialed-url; do
    if grep -q "$want" <<< "$out"; then continue; fi
    fail "scan missed $want"
    all=0
  done
  if grep -q "localhost" <<< "$out"; then
    fail "scan flagged a localhost URL"
  else
    pass "scan flags real secrets, spares localhost URLs"
  fi
  if [ "$all" -eq 1 ]; then
    pass "scan catches every dirty fixture class"
  fi
fi

FALSE_POSITIVE="$TEST_ROOT/false-positive"
mkdir -p "$FALSE_POSITIVE"
printf 'NODE_OPTIONS=--max-old-space-size=4096\nGIT_COMMIT=abcdef0123456789abcdef0123456789abcdef01\n' > "$FALSE_POSITIVE/.env"
if "$CI_SCRIPT" scan "$FALSE_POSITIVE" >/dev/null 2>&1; then
  pass "scan accepts common path and option values in a .env"
else
  fail "scan still blocks NODE_OPTIONS or GIT_COMMIT"
fi

IGNORE_DIR="$TEST_ROOT/ignore"
mkdir -p "$IGNORE_DIR/tests/fixtures/deep"
printf 'key = "%sIOSFODNN7EXAMPLE"\n' "$aws_prefix" > "$IGNORE_DIR/tests/fixtures/deep/aws.txt"
if "$CI_SCRIPT" scan "$IGNORE_DIR" >/dev/null 2>&1; then
  fail "scan accepted a fixture key without an ignore file"
else
  pass "scan flags a fixture key without an ignore file"
fi
printf '# fake keys for tests\ntests/fixtures/*\n' > "$IGNORE_DIR/.ci-secret-ignore"
if "$CI_SCRIPT" scan "$IGNORE_DIR" >/dev/null 2>&1; then
  pass ".ci-secret-ignore skips the listed paths, nested folders too"
else
  fail ".ci-secret-ignore did not skip tests/fixtures/*"
fi
printf '*\n' > "$IGNORE_DIR/.ci-secret-ignore"
if out="$("$CI_SCRIPT" scan "$IGNORE_DIR" 2>&1)"; then
  fail "a wildcard .ci-secret-ignore turned the gate off"
elif grep -q "ignoring the wildcard line" <<< "$out"; then
  pass "a wildcard .ci-secret-ignore is refused and the gate stays on"
else
  fail "wildcard .ci-secret-ignore gave the wrong error: $out"
fi
printf 'tests/fixtures/*\n' > "$IGNORE_DIR/.ci-secret-ignore"
printf 'TOKEN=%s_abcdefghijklmnopqrstuvwxyz0123456789\n' "$gh_prefix" > "$IGNORE_DIR/leak.txt"
if out="$("$CI_SCRIPT" scan "$IGNORE_DIR" 2>&1)"; then
  fail ".ci-secret-ignore hid a file that it does not list"
elif grep -q "leak.txt" <<< "$out" && ! grep -q "aws.txt" <<< "$out"; then
  pass ".ci-secret-ignore leaves the other paths in the scan"
else
  fail ".ci-secret-ignore scanned the wrong files: $out"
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

# export-ignore must not hide a file from the gate
EXPORT_REPO="$TEST_ROOT/repo-export"
make_repo "$EXPORT_REPO"
printf 'secret.txt export-ignore\n' > "$EXPORT_REPO/.gitattributes"
printf 'GITHUB_TOKEN=%s_abcdefghijklmnopqrstuvwxyz0123456789\n' "$gh_prefix" > "$EXPORT_REPO/secret.txt"
git -C "$EXPORT_REPO" add -A
git -C "$EXPORT_REPO" commit -qm export
git -C "$EXPORT_REPO" push -q origin main
if out="$(cd "$EXPORT_REPO" && PATH="$STUB:$PATH" "$CI_SCRIPT" run -- pnpm build 2>&1)"; then
  fail "run pushed a tree where export-ignore hid a secret"
else
  if grep -q "secret.txt" <<< "$out"; then
    pass "gate scans the exact tree, not git archive"
  else
    fail "export-ignore still hides a secret: $out"
  fi
fi

# a secret in unpushed history also reaches the remote
HISTORY_REPO="$TEST_ROOT/repo-history"
make_repo "$HISTORY_REPO"
printf 'TOKEN=%s_abcdefghijklmnopqrstuvwxyz0123456789\n' "$gh_prefix" > "$HISTORY_REPO/leak.txt"
git -C "$HISTORY_REPO" add -A
git -C "$HISTORY_REPO" commit -qm leak
git -C "$HISTORY_REPO" rm -q leak.txt
git -C "$HISTORY_REPO" commit -qm remove
if out="$(cd "$HISTORY_REPO" && PATH="$STUB:$PATH" "$CI_SCRIPT" run -- pnpm build 2>&1)"; then
  fail "run pushed a secret that lives only in unpushed history"
else
  if grep -q "leak.txt" <<< "$out"; then
    pass "gate scans the history that the push would send"
  else
    fail "gate missed the unpushed secret: $out"
  fi
fi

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
rc=0
"$CI_SCRIPT" scan HEAD >/dev/null 2>&1 || rc=$?
if [ "$rc" -eq 0 ]; then
  pass "scan accepts a clean ref"
else
  fail "scan rejects a clean ref (exit $rc)"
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

# a command that contains a token is refused before any GitHub call
rm -f "$GH_LOG"
if out="$(cd "$HELP_REPO" && PATH="$HELP_STUB:$PATH" "$CI_SCRIPT" run -- "echo ${gh_prefix}_abcdefghijklmnopqrstuvwxyz0123456789" 2>&1)"; then
  fail "run dispatched a command that contains a token"
elif grep -q "the command contains a secret" <<< "$out" && [ ! -s "$GH_LOG" ]; then
  pass "run refuses a command that contains a secret before any dispatch"
else
  fail "command secret gate went wrong: $out"
fi

# invalid values are refused before any GitHub call
for bad in timeout:abc timeout:0 timeout:999 deps:maybe deps:install; do
  key="${bad%%:*}"
  val="${bad#*:}"
  rm -f "$GH_LOG"
  rc=0
  out="$(cd "$HELP_REPO" && PATH="$HELP_STUB:$PATH" "$CI_SCRIPT" run "--$key" "$val" -- pnpm build 2>&1)" || rc=$?
  if [ "$rc" -eq 0 ] || [ -s "$GH_LOG" ]; then
    fail "ci run --$key $val was accepted or reached gh"
  else
    pass "ci run --$key $val is refused before dispatch"
  fi
done

if out="$("$CI_SCRIPT" version 2>&1)" && [ "$out" = "ci $(cat "$(dirname "$CI_SCRIPT")/VERSION")" ]; then
  pass "version prints the VERSION file"
else
  fail "version is wrong: $out"
fi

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
  *"contents/.github/workflows/agent-command.yml"*)
    case "$*" in *"--jq .content"*) [ -z "${CI_TEST_WORKFLOW_B64:-}" ] || cat "$CI_TEST_WORKFLOW_B64" ;; esac
    exit 0 ;;
  *"workflow run"*)
    for arg in "$@"; do
      case "$arg" in label=*) printf '%s' "${arg#label=}" > "$CI_TEST_GH_LOG.label" ;; esac
    done
    exit 0 ;;
  *"dispatches"*)
    body="$(cat)"
    printf '%s\n' "$(printf '%s' "$body" | jq -c .)" >> "$CI_TEST_GH_LOG"
    printf '%s' "$(printf '%s' "$body" | jq -r '.inputs.label')" > "$CI_TEST_GH_LOG.label"
    printf '{"workflow_run_id":12345,"html_url":"https://github.com/AJ-505/selftest-fake/actions/runs/12345"}\n'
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

ART_WORKFLOW_B64="$TEST_ROOT/art-workflow.b64"
base64 < "$(dirname "$CI_SCRIPT")/.github/workflows/agent-command.yml" > "$ART_WORKFLOW_B64"

art_run() {
  rm -f "$ART_LOG"
  (cd "$ART_REPO" && PATH="$ART_STUB:$PATH" CI_TEST_GH_LOG="$ART_LOG" CI_TEST_WORKFLOW_B64="$ART_WORKFLOW_B64" \
    XDG_CACHE_HOME="$TEST_ROOT/cache" "$CI_SCRIPT" "$@" 2>&1)
}

if out="$(art_run run --artifact 'dist/*.AppImage' --out "$ART_OUT" -- pnpm build)"; then
  if grep -qF -- '"artifact":"dist/*.AppImage"' "$ART_LOG" \
    && grep -qF -- "-n ci-artifact" "$ART_LOG" \
    && grep -qF -- "run download 12345" "$ART_LOG" \
    && grep -qF -- "--dir $ART_OUT" "$ART_LOG" \
    && grep -q "artifact saved to $ART_OUT" <<< "$out"; then
    pass "run --artifact passes the path and extracts it flat into --out"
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

if out="$(art_run run -- pnpm build)" \
  && jq -e 'select(.ref == "refs/heads/main" and (.inputs.snapshot | startswith("refs/tags/ci-agent-")))' \
    < <(grep -o '{"ref".*}' "$ART_LOG") >/dev/null; then
  pass "run starts on the default branch and passes the snapshot tag, so runs share a cache"
else
  fail "run dispatched the wrong ref or snapshot: $(grep -o '{"ref".*}' "$ART_LOG")"
fi

rm -f "$ART_LOG"
if out="$(cd "$ART_REPO" && PATH="$ART_STUB:$PATH" CI_TEST_GH_LOG="$ART_LOG" XDG_CACHE_HOME="$TEST_ROOT/cache" "$CI_SCRIPT" run -- pnpm build 2>&1)" \
  && grep -q "workflow on main is old" <<< "$out" \
  && jq -e 'select((.ref | startswith("refs/tags/ci-agent-")) and (.inputs | has("snapshot") | not))' \
    < <(grep -o '{"ref".*}' "$ART_LOG") >/dev/null; then
  pass "run with an old workflow starts on the tag, sends no snapshot input, and says to run ci install"
else
  fail "run with an old workflow went wrong: $out $(grep -o '{"ref".*}' "$ART_LOG")"
fi

if out="$(art_run run -- pnpm build)" && ! grep -qF "run download" "$ART_LOG" && ! grep -qE 'artifact=[^ ]' "$ART_LOG"; then
  pass "run without --artifact neither sends nor downloads an artifact"
else
  fail "plain run touched the artifact path: $out"
fi

out="$(art_run run -- printf '%s\n' "a b" 2>&1)" || true
dispatched_cmd="$({ grep -o '{"ref".*}' "$ART_LOG" | head -1; } | jq -r '.inputs.cmd_b64' | base64 -d)"
if grep -qF 'a\ b' <<< "$dispatched_cmd"; then
  pass "run keeps argument boundaries for a multi-word argument"
else
  fail "run lost argument boundaries: $dispatched_cmd"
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

IGNORE_REPO="$TEST_ROOT/repo-ignore"
make_repo "$IGNORE_REPO"
mkdir -p "$IGNORE_REPO/fixtures"
printf 'key = "%sIOSFODNN7EXAMPLE"\n' "$aws_prefix" > "$IGNORE_REPO/fixtures/aws.txt"
if (cd "$IGNORE_REPO" && PATH="$STUB:$PATH" "$CI_SCRIPT" run -- pnpm build >/dev/null 2>&1); then
  fail "run pushed a fixture key without an ignore file"
else
  pass "run refuses a fixture key without an ignore file"
fi
printf 'fixtures/*\n' > "$IGNORE_REPO/.ci-secret-ignore"
if out="$(cd "$IGNORE_REPO" && PATH="$STUB:$PATH" "$CI_SCRIPT" run -- pnpm build 2>&1)" && grep -q dispatched <<< "$out"; then
  pass "run dispatches when .ci-secret-ignore lists the fixture"
else
  fail "run ignored .ci-secret-ignore: $out"
fi

# the exit code of the command comes back from the run log
EXIT_STUB="$TEST_ROOT/exit-stub"
EXIT_LOG="$TEST_ROOT/exit-gh.log"
EXIT_REPO="$TEST_ROOT/repo-exit"
mkdir -p "$EXIT_STUB"
cat > "$EXIT_STUB/gh" <<'STUB'
#!/usr/bin/env bash
case "$*" in *"--input -"*) cat > /dev/null ;; esac
printf '%s\n' "$*" >> "$CI_TEST_GH_LOG"
case "$*" in
  *"auth status"*) exit 0 ;;
  *nameWithOwner*) printf 'AJ-505/selftest-fake\n' ;;
  *defaultBranchRef*) printf 'main\n' ;;
  *"contents/.github/workflows/agent-command.yml"*) exit 0 ;;
  *"dispatches"*)
    printf '{"workflow_run_id":12345,"html_url":"https://github.com/AJ-505/selftest-fake/actions/runs/12345"}\n' ;;
  *"run view"*)
    case "$*" in
      *--log*) printf '%b' "$CI_TEST_RUN_LOG" ;;
      *)
        if [ -n "${CI_TEST_HANG:-}" ]; then
          printf 'in_progress \n'
        else
          printf 'completed %s\n' "$CI_TEST_CONCLUSION"
        fi
        ;;
    esac
    exit 0 ;;
  *) exit 0 ;;
esac
STUB
chmod +x "$EXIT_STUB/gh"
make_repo "$EXIT_REPO"

# expect_exit <want> <conclusion> <log>: ci run exits with <want>
expect_exit() {
  local want="$1" conclusion="$2" log="$3" rc=0
  rm -f "$EXIT_LOG"
  (cd "$EXIT_REPO" && PATH="$EXIT_STUB:$PATH" CI_TEST_GH_LOG="$EXIT_LOG" CI_TEST_CONCLUSION="$conclusion" \
    CI_TEST_RUN_LOG="$log" XDG_CACHE_HOME="$TEST_ROOT/cache" "$CI_SCRIPT" run -- make >/dev/null 2>&1) || rc=$?
  if [ "$rc" -eq "$want" ]; then
    pass "run exits $want for a $conclusion run with log [${log//\\n/ }]"
  else
    fail "run exited $rc, not $want, for a $conclusion run with log [$log]"
  fi
}
expect_exit 0 success 'x\t<<<CI_EXIT_0>>>\n'
expect_exit 3 failure 'x\t<<<CI_OUTPUT_START>>>\nx\t<<<CI_EXIT_9>>>\nx\t<<<CI_OUTPUT_END>>>\nx\t<<<CI_EXIT_3>>>\n'
expect_exit 124 failure 'x\t<<<CI_EXIT_124>>>\n'
expect_exit 1 failure 'no marker from an old workflow\n'
expect_exit 1 failure 'x\t<<<CI_EXIT_0>>>\n'

# a stopped ci run cancels the run on GitHub and deletes its tag
rm -f "$EXIT_LOG"
(cd "$EXIT_REPO" && PATH="$EXIT_STUB:$PATH" CI_TEST_GH_LOG="$EXIT_LOG" CI_TEST_HANG=1 \
  XDG_CACHE_HOME="$TEST_ROOT/cache" exec "$CI_SCRIPT" run -- make >/dev/null 2>&1) &
RUN_PID=$!
for _ in $(seq 1 50); do
  grep -q "run view" "$EXIT_LOG" 2>/dev/null && break
  sleep 0.2
done
kill -TERM "$RUN_PID"
rc=0
wait "$RUN_PID" || rc=$?
if [ "$rc" -eq 143 ] && grep -q "run cancel 12345" "$EXIT_LOG" && [ -z "$(remote_tags "$EXIT_REPO")" ]; then
  pass "a stopped run cancels the GitHub run and deletes its tag"
else
  fail "stop did not cancel cleanly (exit $rc, tags: $(remote_tags "$EXIT_REPO")): $(cat "$EXIT_LOG")"
fi

# a failed gh lookup prints why, and never exits without a message
FLAKY_STUB="$TEST_ROOT/flaky-stub"
mkdir -p "$FLAKY_STUB"
cat > "$FLAKY_STUB/gh" <<'STUB'
#!/usr/bin/env bash
case "$*" in
  *"auth status"*) exit 0 ;;
  *nameWithOwner*|*defaultBranchRef*) exit 1 ;;
  *) exit 0 ;;
esac
STUB
chmod +x "$FLAKY_STUB/gh"
for sub in "run -- make" "runs" "cleanup"; do
  rc=0
  # shellcheck disable=SC2086
  out="$(cd "$EXIT_REPO" && PATH="$FLAKY_STUB:$PATH" "$CI_SCRIPT" $sub 2>&1)" || rc=$?
  if [ "$rc" -ne 0 ] && grep -q "could not get the GitHub repository" <<< "$out"; then
    pass "ci $sub explains a failed gh lookup"
  else
    fail "ci $sub failed without a reason (exit $rc): $out"
  fi
done
rc=0
out="$(cd "$EXIT_REPO" && PATH="$FLAKY_STUB:$PATH" "$CI_SCRIPT" doctor 2>&1)" || rc=$?
if [ "$rc" -ne 0 ] && grep -q "could not read the repository from GitHub" <<< "$out" && grep -q "Actions minutes" <<< "$out"; then
  pass "ci doctor reports a failed gh lookup and finishes its checks"
else
  fail "ci doctor stopped on a failed gh lookup (exit $rc): $out"
fi

# a gh lookup that fails once is tried again
ONCE_STUB="$TEST_ROOT/once-stub"
mkdir -p "$ONCE_STUB"
cat > "$ONCE_STUB/gh" <<'STUB'
#!/usr/bin/env bash
case "$*" in
  *nameWithOwner*)
    if [ ! -f "$CI_TEST_GH_LOG.failed" ]; then touch "$CI_TEST_GH_LOG.failed"; exit 1; fi
    printf 'AJ-505/selftest-fake\n' ;;
  *) exec "$CI_TEST_REAL_STUB" "$@" ;;
esac
STUB
chmod +x "$ONCE_STUB/gh"
rm -f "$EXIT_LOG" "$EXIT_LOG.failed"
rc=0
out="$(cd "$EXIT_REPO" && PATH="$ONCE_STUB:$PATH" CI_TEST_REAL_STUB="$EXIT_STUB/gh" CI_TEST_GH_LOG="$EXIT_LOG" \
  CI_TEST_CONCLUSION=success CI_TEST_RUN_LOG='x\t<<<CI_EXIT_0>>>\n' XDG_CACHE_HOME="$TEST_ROOT/cache" \
  "$CI_SCRIPT" run -- make 2>&1)" || rc=$?
if [ "$rc" -eq 0 ] && [ -f "$EXIT_LOG.failed" ] && grep -q dispatched <<< "$out"; then
  pass "run tries a failed gh lookup again and goes on"
else
  fail "run gave up on a gh lookup that failed once (exit $rc): $out"
fi

# git can report a failed tag push when the tag did get to origin
SHIM="$TEST_ROOT/git-shim"
REAL_GIT="$(command -v git)"
mkdir -p "$SHIM"
cat > "$SHIM/git" <<SHIMEOF
#!/usr/bin/env bash
"$REAL_GIT" "\$@"
rc=\$?
case "\$*" in
  *"push --quiet --force origin "*refs/tags/ci-agent-*) echo "fake: cannot lock ref" >&2; exit 1 ;;
esac
exit \$rc
SHIMEOF
chmod +x "$SHIM/git"
rm -f "$EXIT_LOG"
rc=0
out="$(cd "$EXIT_REPO" && PATH="$SHIM:$EXIT_STUB:$PATH" CI_TEST_GH_LOG="$EXIT_LOG" CI_TEST_CONCLUSION=success \
  CI_TEST_RUN_LOG='x\t<<<CI_EXIT_0>>>\n' XDG_CACHE_HOME="$TEST_ROOT/cache" "$CI_SCRIPT" run -- make 2>&1)" || rc=$?
if [ "$rc" -eq 0 ] && grep -q "is on origin. going on" <<< "$out" && [ -z "$(remote_tags "$EXIT_REPO")" ]; then
  pass "run goes on when the tag got to origin, and deletes it after"
else
  fail "run stopped on a push that worked (exit $rc, tags: $(remote_tags "$EXIT_REPO")): $out"
fi

cat > "$SHIM/git" <<SHIMEOF
#!/usr/bin/env bash
case "\$*" in
  *"push --quiet --force origin "*refs/tags/ci-agent-*) echo "fake: rejected" >&2; exit 1 ;;
esac
exec "$REAL_GIT" "\$@"
SHIMEOF
rc=0
out="$(cd "$EXIT_REPO" && PATH="$SHIM:$EXIT_STUB:$PATH" CI_TEST_GH_LOG="$EXIT_LOG" "$CI_SCRIPT" run -- make 2>&1)" || rc=$?
if [ "$rc" -ne 0 ] && grep -q "could not push" <<< "$out" && [ -z "$(remote_tags "$EXIT_REPO")" ]; then
  pass "run stops with a reason when the tag push really fails"
else
  fail "a failed push went wrong (exit $rc): $out"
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

# an identical installed workflow is left alone
UPD_STUB="$TEST_ROOT/update-stub"
UPD_LOG="$TEST_ROOT/update-gh.log"
UPD_REPO="$TEST_ROOT/repo-update"
UPD_B64="$TEST_ROOT/workflow.b64"
mkdir -p "$UPD_STUB"
base64 < "$(dirname "$CI_SCRIPT")/.github/workflows/agent-command.yml" > "$UPD_B64"
cat > "$UPD_STUB/gh" <<'STUB'
#!/usr/bin/env bash
case "$*" in *"--input -"*) cat > /dev/null ;; esac
printf '%s\n' "$*" >> "$CI_TEST_GH_LOG"
sha=0123456789abcdef0123456789abcdef01234567
case "$*" in
  *"auth status"*) exit 0 ;;
  *nameWithOwner*) printf 'AJ-505/selftest-fake\n' ;;
  *"contents/.github/workflows/agent-command.yml"*) cat "$CI_TEST_B64" ;;
  *".default_branch"*) printf 'main\n' ;;
  *"git/ref/heads/main"*) printf '%s\n' "$sha" ;;
  *"git/blobs"*|*"git/trees"*|*"git/commits"*) printf '{"sha":"%s"}\n' "$sha" ;;
  *"pr list"*) exit 0 ;;
  *) exit 0 ;;
esac
STUB
chmod +x "$UPD_STUB/gh"
make_repo "$UPD_REPO"
rm -f "$UPD_LOG"
out="$(cd "$UPD_REPO" && PATH="$UPD_STUB:$PATH" CI_TEST_GH_LOG="$UPD_LOG" CI_TEST_B64="$UPD_B64" "$CI_SCRIPT" install 2>&1)"
if grep -q "up to date" <<< "$out" && ! grep -q "git/blobs" "$UPD_LOG"; then
  pass "install leaves an identical workflow alone"
else
  fail "install rewrote an identical workflow: $out $(cat "$UPD_LOG")"
fi

# classify
for c in 'pnpm typecheck' 'ls & cargo build' 'echo $(cargo build)' 'echo `cargo build`' \
  'find . -exec pnpm build \;' 'git -c alias.x="!pnpm build" x' 'git bisect run pnpm build' \
  'opencode run "pnpm build"' 'ls "$(pnpm build)"' 'echo "`pnpm build`"' 'cat <(pnpm build)' \
  'tee >(pnpm build)' 'git -C . -c alias.x=!make x' 'git --config-env=alias.x=X x' \
  'git -C sub bisect run make'; do
  verdict="$("$CI_SCRIPT" classify "$c")"
  case "$verdict" in
    heavy*) pass "classify sends [$c] to ci" ;;
    *) fail "classify kept [$c] local: $verdict" ;;
  esac
done
for c in 'ls -la' 'rg "foo|bar" src' "rg 'a|b'" "awk '{print \$1}'" 'git status' 'nice -n 5 rg TODO src' \
  "echo '\$(not run)'" 'git -C sub status' 'git --git-dir=.git log' 'git commit -c HEAD'; do
  verdict="$("$CI_SCRIPT" classify "$c")"
  if [ "$verdict" = "light" ]; then
    pass "classify keeps [$c] local"
  else
    fail "classify sent [$c] to ci: $verdict"
  fi
done

TRUST_DIR="$TEST_ROOT/trust"
mkdir -p "$TRUST_DIR"
printf '*\n' > "$TRUST_DIR/.ci-allow"
verdict="$(cd "$TRUST_DIR" && "$CI_SCRIPT" classify 'cargo build' 2>/dev/null)"
if [ "$verdict" = "light" ]; then
  fail "a wildcard .ci-allow disabled the policy"
else
  pass "a wildcard .ci-allow is ignored"
fi

if [ "$FAILED" -eq 1 ]; then
  echo "SELFTEST: FAILED"
  exit 1
fi
echo "SELFTEST: all checks passed"
