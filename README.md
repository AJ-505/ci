# ci

`ci` runs heavy commands from coding agents on a GitHub Actions runner, and keeps light commands on the machine. It was made for a laptop with 7GB of memory, where one `pnpm build` from an agent can start the OOM killer.

The words in this file have exact meanings. See [LANGUAGE.md](./LANGUAGE.md).

## Use

```bash
ci classify "pnpm typecheck"
ci run -- "pnpm typecheck"
ci run --committed -- "pnpm test"
ci run --artifact 'dist/*.AppImage' --out ./release -- "pnpm build"
ci install
ci install --repo OWNER/NAME --direct
ci doctor
ci runs
ci cleanup
```

## How a run works

1. `ci run` makes a snapshot of the working tree as a commit. Your branch, index and files do not change.
2. The secret gate scans the snapshot. If it finds a secret, nothing is pushed.
3. `ci` pushes the snapshot as a `ci-agent-*` tag and dispatches the runner workflow on that tag.
4. The runner installs dependencies and runs the command.
5. `ci` prints the command output from the run log, then deletes the tag.

## Needs

- `bash` 4 or later, GNU coreutils, `git`, `jq`
- `gh`, logged in with `gh auth login`
- The runner workflow on the default branch of the repo: `ci install`

## Warnings

- The snapshot and the run log go to GitHub. On a public repo, anyone can read them.
- The classifier is a memory policy, not a sandbox. Do not use it as a security control.

## Layout

| Path | What it is |
|---|---|
| `ci` | The CLI |
| `.github/workflows/agent-command.yml` | The runner workflow that `ci install` copies into each repo |
| `.github/workflows/check.yml` | Shellcheck, actionlint and the self test for this repo |
| `light-allowlist.txt` | The built-in allowlist |
| `rollout.sh` | Updates the runner workflow on every repo that has it |
| `tests/run-tests.sh` | The self test. It uses a stub `gh` and local bare repos |
