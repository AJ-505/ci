# The language of ci

`ci` lets coding agents run heavy commands on a GitHub Actions runner, not on your machine. This file tells you what each word in the code, the output and the docs means. Each term has an example. The terms start simple and build on each other, so read them in order the first time.

## Commands

**Light command**:
A command that is cheap on the machine. It reads files, searches, or does git plumbing. A few light commands can write a file. The list is a memory policy, not a read-only guarantee.
_Example_: `ls -la`, `rg TODO src`, `git status`.
_Avoid_: local command, safe command

**Heavy command**:
A command that must run on a runner. It compiles, bundles, typechecks, tests, installs dependencies, or runs arbitrary code.
_Example_: `pnpm typecheck`, `cargo build`, `python train.py`.
_Avoid_: remote command, expensive command

**Classifier**:
The part of `ci` that gives a verdict of light or heavy for a command, and a reason for heavy.
_Example_: `ci classify "pnpm build"` prints `heavy: pnpm build installs or runs a toolchain`.

**Segment**:
One part of a command line between the separators `&&`, `||`, `;` and `|`. The classifier examines each segment.
_Example_: `git status && pnpm build` has two segments, `git status` and `pnpm build`.

**Wrapper**:
A word in front of the real command that only changes how the command runs. The classifier removes it.
_Example_: In `sudo env FOO=1 nice -n 5 pnpm build`, the wrappers are `sudo`, `env`, `FOO=1` and `nice -n 5`.

**Head word**:
The first word of a segment after the wrappers are removed. The classifier decides only from the head word, and for some tools, from the word after it.
_Example_: The head word of `time pnpm build` is `pnpm`.

**Allowlist**:
The list of head words that are light. A head word that is not on the list is heavy. The list comes from three files that `ci` reads in sequence: `light-allowlist.txt` next to the script, `~/.config/ci/allow`, and `.ci-allow` in the directory where you start `ci`.
_Example_: `rg` is on the list, so `rg foo` is light. `cargo` is not, so `cargo build` is heavy.
_Avoid_: whitelist, safe list

## Getting code to the runner

**Working tree**:
The files in your checkout as they are now, with edits that you did not commit and new files that git does not ignore.
_Example_: You edit `src/app.ts` and do not commit it. The edit is in the working tree.

**Snapshot**:
A git commit that `ci run` makes from the working tree, so that the runner sees the same files as you. Its parent is your HEAD. Your branch, index and files do not change. The push sends the snapshot and every ancestor commit that `origin` does not have.
_Example_: The commit `ci: agent snapshot 2026-11-06T16:12:48+01:00` that holds your edit to `src/app.ts`.
_Avoid_: copy, upload, bundle

**Temporary index**:
A private copy of git's staging area that `ci` uses to build the snapshot. It is why the snapshot does not change what you staged.
_Example_: `GIT_INDEX_FILE=/tmp/ci-index.Ab12 git add -A` stages into the temporary index, not into `.git/index`.

**Snapshot tag**:
The git tag that holds the snapshot on GitHub while the run is in progress. Its name starts with `ci-agent-`, then the time and a process number. The run starts on the default branch, and the `snapshot` input tells it to check out this tag. This way, all runs share the package cache of the default branch.
_Example_: `ci-agent-20261106-161249-534782`.

**Push**:
Sending git objects from the machine to a remote, here `origin` on GitHub. A push sends the commit and every ancestor commit that the remote does not have yet.
_Example_: `git push origin <snapshot>:refs/tags/ci-agent-...` sends the snapshot, and any local commits that you did not push before.

**Committed mode**:
The `--committed` flag. `ci run` then sends HEAD as it is and does not make a snapshot of the working tree.
_Example_: `ci run --committed -- "pnpm test"` tests the last commit and ignores edits that you did not commit.

**Bulk guard**:
The check that stops `ci run` before it packages a large directory that git does not ignore, or more than 50MB of untracked files.
_Example_: `refusing to package: node_modules exists and is not ignored by git`.

**Leftover tag**:
A snapshot tag that stays on GitHub because `ci` could not delete it. `ci cleanup` deletes leftover tags.
_Example_: The process of `ci run` is killed with `kill -9` while a run is in progress. The tag stays. A normal stop, such as Ctrl-C, cancels the run and deletes the tag.

## The secret gate

**Secret gate**:
The scan that `ci run` does before the push. It reads the exact tree at the snapshot and every commit in the range that the push would send. It also scans the command string, because the runner puts the command in the log. If it finds a secret, nothing goes to GitHub.
_Example_: `refusing to push: the tree or history that would ship to the runner contains secrets`.
_Avoid_: secret check, leak check

**History scan**:
The part of the secret gate that reads every commit between `origin/<default branch>` and the snapshot. A tag push sends those commits, so a secret in one of them would reach GitHub.
_Example_: You commit a token, delete it in the next commit, and run `ci`. The gate still sees the token in the first commit and refuses to push.

**Command scan**:
The part of the secret gate that reads the command string before dispatch. The runner echoes the command into the log, and on a public repository anyone can read that log.

**Secret rule**:
One pattern that the secret gate looks for, with a short name.
_Example_: The rule `github-token` matches `ghp_` followed by 30 or more letters and digits.

**Secret ignore file**:
The file `.ci-secret-ignore` at the top of a repository. Each line is a glob pattern for a path. The secret gate does not scan a path that matches. Use it only for files with fake secrets, such as test fixtures. A `*` also matches `/`. A line that is only `*` does not work, because it would turn the gate off.
_Example_: `tests/fixtures/*` skips every file in `tests/fixtures` and below it.

**Placeholder**:
A value in a `.env` file that is clearly not a real secret, so the gate accepts it.
_Example_: `API_KEY=changeme`, `JWT_SECRET=your-secret-here`.

**Credentialed URL**:
A URL that has a user name and password in it. The gate rejects it unless the host is `localhost`, `127.0.0.1` or `host.docker.internal`.
_Example_: `postgres://admin:hunter22@db.example.com/app` is rejected. `postgres://postgres:postgres@localhost/app` is accepted.

**Masking**:
Telling GitHub to show `***` in the run log for a value. The runner workflow masks values whose key looks secret, credentialed URLs, and values that look like tokens. It leaves ordinary values readable.
_Example_: A `.env` line `API_KEY=abc...` makes that value show as `***`. `NODE_ENV=production` stays readable.
_Read_: [Masking a value in a log](https://docs.github.com/en/actions/reference/workflows-and-actions/workflow-commands#masking-a-value-in-a-log)

## The GitHub side

**Runner**:
The GitHub hosted virtual machine that runs the command. It has 2 cores and about 8GB of memory. It does not have your secrets, browser or SSH keys.
_Example_: `ubuntu-latest`.
_Read_: [GitHub hosted runners](https://docs.github.com/en/actions/concepts/runners/github-hosted-runners)

**Runner workflow**:
The file `.github/workflows/agent-command.yml`. Each repo that uses `ci run` must have it on its default branch. It checks out the snapshot, installs dependencies and runs the command.
_Avoid_: action, pipeline

**Default branch**:
The branch that GitHub treats as the main branch of a repo. `ci` uses the runner workflow from this branch only, so a local edit to the workflow cannot run.
_Example_: `main`.

**Dispatch**:
A request to GitHub to start a workflow now. `ci run` sends one dispatch for each command.

**workflow_dispatch**:
The GitHub event that starts one named workflow on request, with inputs that the workflow declares. This is how `ci run` starts the runner workflow. GitHub refuses inputs that the workflow does not declare.
_Example_: `gh workflow run agent-command --ref main -f snapshot=refs/tags/ci-agent-... -f cmd_b64=cG5wbSBidWlsZA==`.
_Read_: [The workflow_dispatch event](https://docs.github.com/en/actions/reference/workflows-and-actions/events-that-trigger-workflows#workflow_dispatch), [Create a workflow dispatch event (REST)](https://docs.github.com/en/rest/actions/workflows#create-a-workflow-dispatch-event)

**Input**:
A named value that a dispatch gives to the runner workflow.
_Example_: `cmd_b64` (the command in base64), `label`, `deps`, `timeout`, `artifact`, `snapshot`.

**Run**:
One execution of a workflow on a runner, from start to end.
_Example_: `https://github.com/OWNER/REPO/actions/runs/45254999294`.

**Run ID**:
The number that identifies a run.
_Example_: `45254999294`.

**Run label**:
A unique name that `ci run` puts in the run title, so that it can find its run in the list of runs.
_Example_: The run title `ci: agent-210128-242761`.

**Dispatch reply**:
What GitHub sends back when it accepts a dispatch. By default it is empty (HTTP 204). With `return_run_details: true`, it contains the run ID and URL (HTTP 200). `ci run` asks for the details so that it does not have to search for its run.
_Example_: `{"workflow_run_id": 45254999294, "html_url": "https://github.com/.../runs/45254999294"}`.
_Read_: [Workflow dispatch API now returns run IDs](https://github.blog/changelog/2026-02-19-workflow-dispatch-api-now-returns-run-ids)

**Run log**:
The full text that a run writes, with a step name and time on each line. GitHub keeps it with the run.

**Output markers**:
The two lines `<<<CI_OUTPUT_START>>>` and `<<<CI_OUTPUT_END>>>` that the runner workflow writes around the command output. `ci run` prints only the text between them.

**Exit marker**:
The line `<<<CI_EXIT_N>>>` that the runner workflow writes after the command, where `N` is the exit code of the command. `ci run` exits with the same code. A failed run without the marker, for example from an old runner workflow, makes `ci run` exit with 1.
_Example_: `<<<CI_EXIT_124>>>` after a command that timed out.

**Artifact**:
A file or group of files that a run uploads to GitHub, so that you can download it after the run. `--artifact PATH` tells the runner what to upload, and `--out DIR` tells `ci` where to save it.
_Example_: `ci run --artifact 'dist/*.AppImage' --out ./release -- pnpm build`.
_Read_: [Storing workflow data as artifacts](https://docs.github.com/en/actions/tutorials/store-and-share-data)

**Minutes**:
The time that GitHub counts for runs in private repos. GitHub Free gives 2,000 minutes each month. Runs in public repos are free.
_Read_: [Billing for GitHub Actions](https://docs.github.com/en/billing/concepts/product-billing/github-actions)

## Maintenance

**Install**:
Putting the runner workflow on the default branch of a repo. By default `ci install` opens a pull request. With `--direct`, it pushes to the default branch. It replaces an old copy, so it is also the update command.
_Example_: `ci install --repo OWNER/NAME --direct`.

**Rollout**:
Updating the runner workflow on every repo that already has it, with `rollout.sh deploy`. Set `CI_ROLLOUT_OWNER` to the account or organization to scan.

**Stale workflow**:
A runner workflow that is older than the `ci` script, so it does not declare every input that `ci run` sends. GitHub then refuses the dispatch. `ci install` replaces it.
_Example_: `HTTP 422: Unexpected inputs provided: ["artifact"]`.

## Git terms used above

**Tag**:
A name that points at one commit and does not move, unlike a branch.
_Read_: [Git Basics: Tagging](https://git-scm.com/book/en/v2/Git-Basics-Tagging)

**export-ignore**:
A `.gitattributes` setting that tells `git archive` to leave a file out. It does not change what `git push` sends, and it does not hide a file from the secret gate, because the gate reads the tree with `git grep`.
_Example_: `secret.txt export-ignore`.
_Read_: [gitattributes: export-ignore](https://git-scm.com/docs/gitattributes#_export_ignore)
