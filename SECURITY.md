# Security

`ci` copies your code to a GitHub Actions runner and prints what the command
wrote. So it handles your code and the output of your commands. This file says
what `ci` protects, and what it does not.

## Report a problem

Use a private GitHub security advisory on this repository. Do not open a public
issue for a way around the secret gate, a leak, or a token that someone can see.

Include the version (`ci version`), the command, and the smallest repository
that shows the problem.

## What the tool protects

The secret gate runs before each push. It scans the files of the snapshot
commit, and every commit that the push would send. If it finds a secret, it
does not push.

The gate looks for private keys, common token formats, registry credentials,
cloud credential files, URLs with a password in them, and secret-looking `.env`
values. It also scans the command, because the runner writes the command in the
log.

## What the tool does not protect

The gate is a guard against mistakes. It is not a sandbox and not a complete
secret scanner.

- A secret in a format that the rules do not know can get through.
- The gate does not scan a path that `.ci-secret-ignore` lists. Put only files
  with fake secrets in that list.
- A secret that the command prints goes into the run log. Before the command
  starts, the runner tells GitHub to hide known token formats and
  secret-looking `.env` values in the log. This does not catch everything.
- A secret that is already on GitHub stays there. The gate cannot remove
  history.
- The classifier only decides where a command runs, to save memory. It is not a
  security boundary.
- On a public repository, anyone can read the snapshot tag while the run is in
  progress. This includes the files that you did not commit. The objects can
  stay on GitHub after the tag is deleted.

Think of the runner as a machine that can read the snapshot and the repository
token. Keep secrets out of the files that `ci` sends.

## Supported versions

Security fixes go to the latest release. After you update `ci`, update the
runner workflow too, with `ci install --direct`, or merge the pull request that
`ci install` opens.
