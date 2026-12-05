# Contributing

Thank you for your interest. `ci` is a small shell project. Parts of it touch
secrets and git history, so changes to those parts need strong tests.

## Setup

You need bash 4 or later, GNU coreutils, git, jq, and the GitHub CLI (`gh`).

```bash
git clone https://github.com/AJ-505/ci.git
cd ci
ln -s "$PWD/ci" ~/.local/bin/ci
```

Log in to GitHub once with `gh auth login`. To try a real run, add the runner
workflow to a test repository with `ci install --direct`.

## Test

The self test uses a fake `gh` and local git repositories, so it does not need
the network.

```bash
bash tests/run-tests.sh
```

The `check` workflow also runs shellcheck and actionlint. To run the same
checks on your machine, install both tools, then run:

```bash
shellcheck -S warning -e SC2053 ci rollout.sh tests/run-tests.sh
actionlint
```

## Rules

- The classifier only decides where a command runs, to save memory. Do not
  describe it as a sandbox.
- Add a test for each change in behaviour. A change to the secret gate needs a
  test that fails without the change.
- Never print a secret in a finding. Print the place and the rule name.
- Keep the runner workflow and the CLI in step. A new input needs a change to
  the workflow, and `ci install` must update old copies.
- Do not add a dependency that plain shell can do without.

## Pull requests

Say what changed and what you tested. Include the command output. A change to
the secret gate or to the snapshot needs a test that fails on the old code.
