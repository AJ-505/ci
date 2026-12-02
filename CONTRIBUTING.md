# Contributing

Thanks for the interest. This is a small shell project with a high bar for
behaviour that touches secrets or git history.

## Setup

You need bash 4 or later, GNU coreutils, git, jq, and the GitHub CLI.

```bash
git clone https://github.com/AJ-505/ci.git
cd ci
ln -s "$PWD/ci" ~/.local/bin/ci
```

Log in once with `gh auth login`. Install the runner workflow in a test
repository with `ci install --direct`.

## Test

The self test uses a stub `gh` and local bare repositories, so it needs no
network access.

```bash
bash tests/run-tests.sh
```

The CI check also runs shellcheck and actionlint. Run the same checks locally:

```bash
shellcheck -S warning -e SC2053 ci rollout.sh tests/run-tests.sh
./actionlint
```

## Rules

- Keep the classifier a memory policy. Do not describe it as a sandbox.
- Add a test for every behaviour change. A secret gate change needs a fixture
  that fails without the fix.
- Do not print a secret in a finding. Print the location and the rule name.
- Keep the runner workflow and the CLI in step. A new input needs a workflow
  change, and `ci install` must update old copies.
- Do not add a dependency that a plain shell can avoid.

## Pull requests

Describe what changed and what you tested. Include the command output. A
change to the gate or to the snapshot path needs a test that fails on the old
code.
