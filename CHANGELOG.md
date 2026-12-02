# Changelog

## 0.1.0

First public release.

- Classify a command as light or heavy, with a reason.
- Run a heavy command on a GitHub Actions runner from the working tree.
- Snapshot the working tree without touching the branch, index, or files.
- Scan the exact tree and the pushed history for secrets before the push.
- Keep the command off the log when it contains a secret.
- Download a run artifact with `--artifact` and `--out`.
- Install and update the runner workflow with `ci install`.
- Check the setup with `ci doctor`, list runs with `ci runs`, and remove
  leftover tags with `ci cleanup`.
