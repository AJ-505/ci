# ci

I became significantly more resource constrained as I ran more and more agents
in parallel. This made me scramble for ways to get more compute. One of those
ways is GitHub Actions, so I built a small CLI tool to allow agents to run
arbitrary commands through GitHub's runners.

## What it does

A coding agent often runs heavy commands, such as `pnpm build`, `cargo test` or
`pnpm typecheck`. On a small machine, a few agents that do this at the same time
can use all the memory. Then the system stops programs to get memory back.

`ci` sends heavy commands to a GitHub Actions runner. A runner is a virtual
machine that GitHub lends you. The runner gets a copy of your working tree,
runs the command, and `ci` prints the output on your machine. Light commands,
such as `ls`, `rg` or `git status`, stay on your machine.

The words in this file have exact meanings. See [LANGUAGE.md](./LANGUAGE.md).

> [!NOTE]
> The tradeoff with this tool is that you will be making your GitHub Actions
> much noisier. Please do due diligence to ensure that your team is okay with
> this, and that your repo is set up properly to work well with this. I mostly
> use it for my own personal projects.
>
> Here is what "noisier" means:
>
> - Each command is one workflow run in the Actions tab of the repository.
>   The run shows the default branch, because `ci` starts it there to share a
>   package cache. The code that it runs is the snapshot, not the branch.
> - Each run pushes a `ci-agent-*` tag to the repository, then deletes it. A
>   workflow that starts on every push, or on every tag, also starts for each
>   of these tags. Make sure that your other workflows ignore them.
> - On a private repository, each run uses Actions minutes.
> - Anyone who can read the repository can read the run logs, and the code
>   that each run got.

## Install

```bash
git clone https://github.com/AJ-505/ci.git
ln -s "$PWD/ci/ci" ~/.local/bin/ci
ci version
```

You can also download the tarball from the
[latest release](https://github.com/AJ-505/ci/releases/latest).

Log in to GitHub once with `gh auth login`. Then add the runner workflow to each
repository that will use `ci`:

```bash
ci install              # opens a pull request
ci install --direct     # pushes straight to the default branch
```

`ci install` also updates an old copy of the workflow.

## Tell your agent to use it

Add this to your global (or repo-specific, depending on what's appropriate)
`AGENTS.md` or `CLAUDE.md`:

```markdown
Prefer to run heavy commands in GitHub's runners, using the `ci` tool. Run most
commands there, falling back to this machine on commands that only make sense to
run locally. Run `ci --help` for more info.
```

## Use

```bash
ci classify "pnpm typecheck"
ci run -- "pnpm typecheck"
ci run --committed -- "pnpm test"
ci run --artifact 'dist/*.AppImage' --out ./release -- "pnpm build"
ci install --repo OWNER/NAME --direct
ci doctor
ci runs
ci cleanup
```

`ci run` exits with the exit code of the command, so a script or an agent can
tell if the command failed.

One argument is a shell string, so `ci run -- "pnpm build && pnpm test"` works.
With more than one argument, each argument stays as it is:
`ci run -- pnpm test --filter "foo bar"` sends `foo bar` as one argument.

If you stop `ci run`, for example with Ctrl-C, it cancels the run on GitHub.

## How a run works

1. `ci run` makes a snapshot of the working tree as a commit. Your branch,
   index and files do not change.
2. The secret gate scans the snapshot, and every commit that the push would
   send. If it finds a secret, nothing is pushed.
3. `ci` pushes the snapshot as a `ci-agent-*` tag. It starts the runner
   workflow on the default branch, and tells it to check out the tag.
4. The runner installs the JavaScript packages, then runs the command.
5. `ci` prints the command output from the run log, then deletes the tag.

## What the runner sets up

The runner is `ubuntu-latest`. It has 2 cores and about 8GB of memory.

The workflow sets up Node.js. It uses the version in `.nvmrc`, or in `engines`
in `package.json`, or 22. Then it finds the package manager from the lock file
(pnpm, bun, yarn or npm), and installs the packages. Use `--deps none` to skip
the install.

For pnpm, npm and bun, the runner keeps a package cache, so the next run
installs faster. A run can only read the caches of its own branch and of the
default branch. So `ci` starts each run on the default branch, and all runs
share one cache.

The workflow does not install packages for other languages. GitHub puts Python,
Rust, Go, Java and other tools on the runner, so a command such as
`ci run -- "cargo test"` works. The command must install its own packages, and
there is no cache for them.

## The secret gate

A secret is a password, a token or a private key. The secret gate stops a
secret before it gets to GitHub.

The gate reads the files as git stores them, so a `.gitattributes`
`export-ignore` line cannot hide a file. It also scans the commits that you did
not push yet, because a tag push sends them too.

It looks for private keys, common token formats, registry credentials, cloud
credential files, URLs with a password in them, and secret-looking `.env`
values. It also scans the command, because the runner writes the command in
the log.

### Files with fake secrets

Some repositories have fake secrets on purpose, for example in test fixtures.
The gate cannot tell them from real ones, so it stops every run. To skip those
files, list them in a `.ci-secret-ignore` file at the top of the repository:

```gitignore
# Fake AWS keys for the parser tests
tests/fixtures/*
```

Each line is a glob pattern for a path from the top of the repository. A `*`
also matches `/`, so `tests/fixtures/*` covers every file in that folder and
below it. A line that is only `*` does not work, because it would turn the
gate off.

The gate is a guard against mistakes. It is not a sandbox and not a complete
secret scanner. Read [SECURITY.md](./SECURITY.md) before you use it on a
repository with real secrets.

## Requirements

- Linux is the supported platform.
- macOS needs bash 4 or later, and GNU coreutils on your `PATH`
  (`brew install bash coreutils`, then add the `gnubin` folder to your `PATH`).
- `git`, `jq`, `gh`, and GNU `timeout`. `unzip` is optional. It makes the log
  download more reliable.
- `gh` logged in, with permission to push tags and start workflows.

## Warnings

- The snapshot and the run log go to GitHub. On a public repository, anyone
  can read them. The snapshot has the files that you did not commit and did not
  ignore. The objects can stay on GitHub after the tag is deleted.
- The runner can read the repository token. Checkout does not keep the token in
  `.git/config`, but a command that asks GitHub for a token can still get one.
- The classifier is a memory policy, not a sandbox. Some light commands, such
  as `awk` and `sed`, can still run other programs.
- The runner workflow must be on the default branch. `ci install` updates an
  old copy.

## Layout

| Path | What it is |
|---|---|
| `ci` | The command line tool |
| `VERSION` | The version that `ci version` prints |
| `light-allowlist.txt` | The commands that are light |
| `.github/workflows/agent-command.yml` | The runner workflow. `ci install` copies it into each repository |
| `.github/workflows/check.yml` | Shellcheck, actionlint and the self test for this repository |
| `.github/workflows/release.yml` | Makes the release tarball when a `v*` tag is pushed |
| `rollout.sh` | Updates the runner workflow on every repository that has it |
| `tests/run-tests.sh` | The self test. It uses a fake `gh` and local repositories |

## License

[MIT](./LICENSE)
