# ci

`ci` runs heavy commands from coding agents on a GitHub Actions runner, and
keeps light commands on the machine. It was made for a laptop with 7GB of
memory, where one `pnpm build` from an agent can start the OOM killer.

The words in this file have exact meanings. See [LANGUAGE.md](./LANGUAGE.md).

## Install

```bash
git clone https://github.com/AJ-505/ci.git
ln -s "$PWD/ci/ci" ~/.local/bin/ci
ci version
```

Log in once with `gh auth login`. Then install the runner workflow in each
repository that will use `ci`:

```bash
ci install              # opens a pull request
ci install --direct     # pushes straight to the default branch
```

`ci install` also updates an old copy of the workflow.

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

`ci run -- pnpm test --filter "foo bar"` keeps the argument boundaries. A
single argument is a shell string, so `ci run -- "pnpm build && pnpm test"`
works too.

## How a run works

1. `ci run` makes a snapshot of the working tree as a commit. Your branch,
   index and files do not change.
2. The secret gate scans the exact tree and every commit that the push would
   send. If it finds a secret, nothing is pushed.
3. `ci` pushes the snapshot as a `ci-agent-*` tag and dispatches the runner
   workflow on that tag.
4. The runner installs dependencies and runs the command.
5. `ci` prints the command output from the run log, then deletes the tag.

## The secret gate

The gate reads the tree as git stores it, so a `.gitattributes` `export-ignore`
line cannot hide a file. It also scans the unpushed history, because a tag push
sends every ancestor commit that `origin` does not have.

It checks private keys, common token formats, registry credentials, cloud
credential files, credentialed URLs, and secret-looking `.env` values. It also
checks the command string, because the runner echoes the command into the log.

The gate is a guard against mistakes. It is not a sandbox and not a complete
secret scanner. Read [SECURITY.md](./SECURITY.md) before you use it on a
repository with real secrets.

## Requirements

- Linux is the supported platform.
- macOS needs bash 4 or later and GNU coreutils on your `PATH`
  (`brew install bash coreutils`, then add the `gnubin` directory).
- `git`, `jq`, `gh`, and GNU `timeout`. `unzip` is optional and makes log
  download more reliable.
- `gh` logged in, with permission to push tags and dispatch workflows.

## Warnings

- The snapshot and the run log go to GitHub. On a public repository, anyone can
  read them. The snapshot includes files that you did not commit and did not
  ignore. The objects can stay in the repository after the tag is deleted.
- The runner can read the repository token. Checkout does not keep the token in
  `.git/config`, but any command that asks GitHub for one can still get it.
- The classifier is a memory policy, not a sandbox.
- The runner workflow must be on the default branch. A stale copy is updated by
  `ci install`.

## Layout

| Path | What it is |
|---|---|
| `ci` | The CLI |
| `VERSION` | The version that `ci version` prints |
| `.github/workflows/agent-command.yml` | The runner workflow that `ci install` copies into each repo |
| `.github/workflows/check.yml` | Shellcheck, actionlint and the self test for this repo |
| `.github/workflows/release.yml` | Builds the release tarball on a `v*` tag |
| `light-allowlist.txt` | The built-in allowlist |
| `rollout.sh` | Updates the runner workflow on every repo that has it |
| `tests/run-tests.sh` | The self test. It uses a stub `gh` and local bare repos |
