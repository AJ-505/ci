# Security

`ci` moves code to a GitHub Actions runner and prints the result. It handles
repository content and command output, so the security model matters.

## Report a problem

Use a private GitHub security advisory on this repository. Do not open a public
issue for a bypass, a leak, or a token exposure.

Include the version (`ci version`), the command, and the smallest repository
that shows the problem.

## What the tool protects

The secret gate runs before any push. It scans the exact tree at the snapshot
commit and every commit in the range that the push would send. If it finds a
match, it refuses to push.

The gate recognises private keys, common token formats, registry credentials,
cloud credential files, credentialed URLs, and secret-looking `.env` values.

## What the tool does not protect

The gate is a guard against mistakes. It is not a sandbox and not a complete
secret scanner.

- A secret in a format that the rules do not know can pass.
- A secret that the command prints is in the run log. The runner masks known
  formats and secret-shaped `.env` values, but masking is best effort.
- A secret that is already on the remote stays there. The gate cannot remove
  history.
- The classifier is a memory policy. It is not a security boundary.
- On a public repository, the snapshot tag is public. Uncommitted files become
  readable by anyone during the run, and the objects can stay in the repository
  after the tag is deleted.

Treat the runner as a machine that can read the snapshot and the repository
token. Keep secrets out of the tree.

## Supported versions

Security fixes go to the latest release. Reinstall the workflow after you
upgrade the CLI (`ci install --direct` or the pull request from `ci install`).
