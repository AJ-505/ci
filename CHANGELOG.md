# Changelog

## 0.1.0

The first public release.

- Classify a command as light or heavy, with a reason.
- Run a heavy command on a GitHub Actions runner, from the working tree.
- Make a snapshot of the working tree, and leave the branch, the index and the
  files as they are.
- Scan the snapshot and the commits that the push would send for secrets,
  before the push.
- Skip files with fake secrets that `.ci-secret-ignore` lists.
- Refuse a command that contains a secret, because the runner writes the
  command in the log.
- Exit with the exit code of the command.
- Share one package cache across runs, for pnpm, npm and bun.
- Cancel the run on GitHub when `ci run` is stopped.
- Download a run artifact with `--artifact` and `--out`.
- Add and update the runner workflow with `ci install`.
- Check the setup with `ci doctor`, list runs with `ci runs`, and remove
  leftover tags with `ci cleanup`.
