#!/usr/bin/env bash
set -euo pipefail

CI_HOME="$(cd "$(dirname "$0")" && pwd)"
WORKFLOW_FILE="$CI_HOME/.github/workflows/agent-command.yml"
WORKFLOW_PATH=".github/workflows/agent-command.yml"
OWNER="${CI_ROLLOUT_OWNER:-}"

die() {
  printf '%s\n' "$*" >&2
  exit 1
}

usage() {
  cat <<'USAGE'
rollout.sh: one-time maintenance for the agent-command workflow across repos.

  rollout.sh deploy         update the workflow on every non-fork repo that has it
  rollout.sh cleanup-tags   delete every leftover ci-agent-* tag on every repo
  rollout.sh alerts         list secret scanning alerts on every repo

Set CI_ROLLOUT_OWNER to the account or organization to scan.
USAGE
}

list_repos() {
  [ -n "$OWNER" ] || die "set CI_ROLLOUT_OWNER to the account or organization to scan"
  gh repo list "$OWNER" --limit 300 --json nameWithOwner,isFork --jq '.[] | select(.isFork == false) | .nameWithOwner'
}

default_branch() {
  gh api "repos/$1" --jq .default_branch
}

has_workflow() {
  gh api "repos/$1/contents/$WORKFLOW_PATH?ref=$2" >/dev/null 2>&1
}

workflow_content() {
  gh api "repos/$1/contents/$WORKFLOW_PATH?ref=$2" --jq .content | base64 -d
}

deploy_workflow() {
  local repo="$1" branch="$2" base blob tree commit
  base="$(gh api "repos/$repo/git/ref/heads/$branch" --jq .object.sha)"
  blob="$(gh api --method POST "repos/$repo/git/blobs" \
    --input - <<< "$(jq -n --arg content "$(base64 < "$WORKFLOW_FILE" | tr -d '\n')" '{content: $content, encoding: "base64"}')" \
    --jq .sha)"
  tree="$(gh api --method POST "repos/$repo/git/trees" \
    --input - <<< "$(jq -n --arg base "$base" --arg blob "$blob" '{base_tree: $base, tree: [{path: "'"$WORKFLOW_PATH"'", mode: "100644", type: "blob", sha: $blob}]}')" \
    --jq .sha)"
  commit="$(gh api --method POST "repos/$repo/git/commits" \
    --input - <<< "$(jq -n --arg tree "$tree" --arg parent "$base" '{message: "ci: update the agent command runner workflow", tree: $tree, parents: [$parent]}')" \
    --jq .sha)"
  gh api --method PATCH "repos/$repo/git/refs/heads/$branch" \
    --input - <<< "$(jq -n --arg sha "$commit" '{sha: $sha, force: false}')" >/dev/null
}

cmd_deploy() {
  local repo branch updated=0 skipped=0 failed=0
  local local_hash remote_hash
  local_hash="$(sha256sum "$WORKFLOW_FILE" | cut -d' ' -f1)"
  while IFS= read -r repo; do
    branch="$(default_branch "$repo")"
    if ! has_workflow "$repo" "$branch"; then
      skipped=$((skipped + 1))
      continue
    fi
    remote_hash="$(workflow_content "$repo" "$branch" | sha256sum | cut -d' ' -f1)"
    if [ "$remote_hash" = "$local_hash" ]; then
      skipped=$((skipped + 1))
      continue
    fi
    if deploy_workflow "$repo" "$branch"; then
      printf 'deployed %s\n' "$repo"
      updated=$((updated + 1))
    else
      printf 'FAILED  %s\n' "$repo"
      failed=$((failed + 1))
    fi
  done < <(list_repos)
  printf 'deploy: updated %d, skipped %d, failed %d\n' "$updated" "$skipped" "$failed"
}

cmd_cleanup_tags() {
  local repo ref deleted=0
  while IFS= read -r repo; do
    while IFS= read -r ref; do
      [ -n "$ref" ] || continue
      if gh api --method DELETE "repos/$repo/git/$ref" >/dev/null 2>&1; then
        printf 'deleted %s %s\n' "$repo" "${ref#refs/}"
        deleted=$((deleted + 1))
      else
        printf 'FAILED  %s %s\n' "$repo" "$ref"
      fi
    done < <(gh api "repos/$repo/git/matching-refs/tags/ci-agent-" --jq '.[].ref' 2>/dev/null || true)
  done < <(list_repos)
  printf 'cleanup-tags: deleted %d\n' "$deleted"
}

cmd_alerts() {
  local repo
  while IFS= read -r repo; do
    for state in open resolved; do
      gh api "repos/$repo/secret-scanning/alerts?state=$state&per_page=100" \
        --jq '.[] | [.number, .state, .secret_type_display_name, .created_at] | @tsv' 2>/dev/null \
        | while IFS=$'\t' read -r num st kind created; do
            printf '%s #%s %s %s %s\n' "$repo" "$num" "$st" "$created" "$kind"
          done || true
    done
  done < <(list_repos)
}

case "${1:-}" in
  deploy) cmd_deploy ;;
  cleanup-tags) cmd_cleanup_tags ;;
  alerts) cmd_alerts ;;
  ""|-h|--help) usage ;;
  *) usage; die "unknown argument: $1" ;;
esac
