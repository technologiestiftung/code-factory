# Claude self-hosted runner (Tart)

`@claude` mentions in issues and PRs run `.github/workflows/claude.yml` on a Mac host.
Each job gets a fresh Ubuntu arm64 VM, cloned (APFS copy-on-write) from its repo's golden image, and deleted afterwards.

Each repo in the host config gets its own golden image `<name>-golden`: a base Ubuntu with the repo checked out, plus what the repo's own `.claude-runner/setup.sh` installs.
The workflows (`claude.yml`, `claude-asana.yml`) are reusable workflows in [`.github/workflows/`](../.github/workflows). Each repo calls them from a short workflow of its own; see [`templates/`](../templates).

```
runner-loop.sh (LaunchAgent), every runner.poll_seconds:
  per repo: queued jobs with the repo's label − VMs still waiting for a job = VMs to start
  per VM (at most runner.slots at once, across repos):
    tart clone <name>-golden → boot → JIT-register runner → 1 job → tart delete
    no job within runner.idle_minutes → delete VM and runner registration
```

## Config

All host settings live in one file, `~/.config/code-factory/config.json` (per host, not in git). Start from [`config.example.json`](config.example.json):

```sh
mkdir -p ~/.config/code-factory && cp config.example.json ~/.config/code-factory/config.json
```

Or keep it in 1Password (e.g. as a Document item) and pull it to the host. The reference is remembered, and `install.sh` pulls again on every run (Touch ID):

```sh
./pull-config.sh "op://<vault>/<item>/config.json"
```

Edit the config in 1Password, then re-run `./install.sh`. The runner loop and the nightly rebuild read the local copy, since they run unattended.

| Key | Meaning |
|---|---|
| `github.org`, `github.app_id`, `github.runner_group_id` | org, runner App, runner group (setup step 2) |
| `repos[]` | `repo` (`owner/repo`), `branch` (the image is built from it), `label` (`runs-on` label, default `claude-<name>`) |
| `asana.boards` | Asana board GID → `owner/repo`. Several boards may share a repo; each board has exactly one |
| `asana.users` | Asana user GIDs allowed to trigger Claude, on every board |
| `asana.token_op` | optional 1Password reference to the bot user's token |
| `runner.slots`, `.poll_seconds`, `.idle_minutes`, `.golden_max_age_days` | default 2, 10, 10, 7 |
| `vm.cpu`, `.memory_mb`, `.disk_gb`, `.net_flags` | default 4, 8192, 60, `--net-softnet` |
| `asana.poll_seconds`, `.workflow` | default 10, `claude-asana.yml` |

Defaults are in [`config.sh`](config.sh). After a change, re-run `./install.sh`.

### Repos

`<name>` is the repo name in lowercase (`my-repo` for `owner/My_Repo`). The image is built from `branch`.

The repo itself decides what goes into its image (both files optional, see [`templates/.claude-runner/`](../templates/.claude-runner) for a Node example):

| File | Runs | Use |
|---|---|---|
| `.claude-runner/setup.sh` | once per image build, in the checkout (`WARM_DIR`) | install toolchains, CLIs, dependencies. Append `KEY=VALUE` to `~/.runner-env` and directories to `~/.runner-path` for the jobs' environment. Has `sudo`. |
| `.claude-runner/restore.sh` | at the start of each Claude job, in the job's checkout | reuse what `setup.sh` built in `$WARM_DIR`, e.g. move `node_modules` if the lockfile matches |

Add a repo:

1. Add the repo to `repos` in the config file.
2. Copy the caller workflows from `templates/` into the repo. Set `runner-label` to the repo's label. Add `.claude-runner/setup.sh` and `restore.sh` if the jobs need more than the base image.
3. Give the runner group and the runner App installation access to the repo.
4. Build its image: `./build-golden.sh <name>`. Then restart the loop: `./install.sh`.

The checkout clones without credentials, so it only works for public repos for now.

## Golden image contents

All repos: Docker, `git`, `gh`, `jq`, 1Password CLI, Actions runner, a checkout of the branch in `~/warm/<repo>` (`WARM_DIR` in jobs), an empty Actions tool cache in `/opt/hostedtoolcache`.
Bun and Claude Code at the versions pinned inside the `claude-code-action` SHA from code-factory's `.github/workflows/claude.yml`. Keep the host's code-factory checkout on the commit the repos pin.
Everything else comes from the repo's `.claude-runner/setup.sh`.

## Setup

1. Install tools:
   ```sh
   brew install openai/tools/tart openai/tools/softnet gh
   gh auth login
   sudo chown root:wheel "$(readlink -f "$(which softnet)")" && sudo chmod u+s "$(readlink -f "$(which softnet)")"
   ```
   `jq` ships with macOS. The Asana listener also needs Node ≥ 24 on the host. Runner VMs use `softnet` (internet only, no host/LAN access), which needs the SUID bit. Re-run the `chmod` after `brew upgrade softnet`.
2. Org admin: create a runner group, e.g. `claude` (Org settings → Actions → Runner groups), with repository access limited to the repos in the config file. Turn on **Allow public repositories**. Leave workflow access unrestricted: GitHub requires a pinned ref there, and PR review comments run from the PR ref. Put its ID in `github.runner_group_id` in the config file:
   ```sh
   gh api orgs/technologiestiftung/actions/runner-groups -q '.runner_groups[] | "\(.id) \(.name)"'
   ```
   Then create an org-owned GitHub App (no webhook). Permissions: organization **Self-hosted runners: Read and write**, repository **Actions: Read and write** (read: find queued jobs; write: the Asana listener starts workflows). Install it on the org with access to the repos in the config file only. Set its App ID as `github.app_id`. Generate a private key and store it in the keychain, then delete the file:
   ```sh
   # Via stdin (security -i), so the key never shows up in the process list.
   printf 'add-generic-password -U -a %s -s code-factory-app-key -w %s\n' "$USER" "$(base64 -i app.pem)" | security -i
   rm app.pem
   ```
   This App only registers runners. Comments, commits and PRs come from the Claude GitHub App (step 6) as `claude[bot]`.
3. Build the golden image of each repo (~20 min each):
   ```sh
   ./build-golden.sh            # all repos; or ./build-golden.sh <name>
   ```
4. Start the runner loop:
   ```sh
   ./install.sh
   tail -f ~/Library/Logs/code-factory/runner.log
   ```
5. Add the repo secret `ANTHROPIC_API_KEY` (an org API key from console.anthropic.com).
6. Install the Claude GitHub App on the repo: https://github.com/apps/claude

## Operations

- Nightly at 03:00, `rebuild-if-needed.sh` rebuilds each repo's golden image when its branch has new commits, these scripts, its config entry or the VM settings changed, or it is older than 7 days. Builds run one at a time. Log: `~/Library/Logs/code-factory/rebuild.log`.
- Manual rebuild: `./build-golden.sh <name>`. Running VMs are unaffected; new clones use the new image.
- Jobs run the repo's `.claude-runner/restore.sh` to reuse what the image holds.
- Stop: `launchctl bootout gui/$(id -u)/berlin.technologiestiftung.code-factory-runner` (and `...-rebuild`, `berlin.technologiestiftung.code-factory-asana-listener`).
- Tune `runner.*` and `vm.*` in the config file (see Config).
- A job waits about 30 s longer than with pre-started VMs: the VM boots after the job is queued.
- The host must stay logged in (LaunchAgent). Disable sleep: `sudo pmset -a sleep 0`.

## Asana

@-mention the Asana bot user (e.g. `Claude`) in a task comment or description on one of the boards in `asana.boards`. Plain text "@claude" does not trigger.
`asana-listener.mts` (LaunchAgent) polls the boards every 10 s and starts `.github/workflows/claude-asana.yml` in the board's repo, with the task as input.
A task on boards of two different repos is refused with a comment. Claude answers, or opens a PR against the repo's base branch, or pushes to an existing PR. The listener posts the reply as a comment by the bot user; its own comments never re-trigger.
The bot user's token stays in the keychain on this Mac. It never reaches GitHub or Claude.

Setup:

1. Runner App: add repository permission **Actions: Read and write**, and give its installation access to each repo in `asana.boards`.
2. Log in to Asana as the bot user, add it to every configured board, and create a personal access token for it (My settings → Apps → Developer apps). Store the token (`-U` replaces an old one):
   ```sh
   security add-generic-password -U -a "$USER" -s code-factory-asana-token -w   # prompts for the token
   ```
   Or store it in 1Password and set `asana.token_op` (e.g. `op://Vault/Item/ASANA_PERSONAL_ACCESS_TOKEN`); `install.sh` then copies it into the keychain on every run.
   The listener reads the token and the bot's user GID (`/users/me`) once at startup. After changing the token, restart it: `launchctl kickstart -k gui/$(id -u)/berlin.technologiestiftung.code-factory-asana-listener`.
3. Per repo: create the key that encrypts tasks and replies (run logs and artifacts are public). It goes to the keychain (service `code-factory-asana-context-key-<name>`) and the secret `ASANA_CONTEXT_KEY` of the repo's environment `claude`, and never appears on screen:
   ```sh
   NAME=my-repo REPO=technologiestiftung/my-repo
   KEY="$(openssl rand -base64 32)"
   printf 'add-generic-password -U -a %s -s code-factory-asana-context-key-%s -w %s\n' "$USER" "$NAME" "$KEY" | security -i
   printf '%s' "$KEY" | gh secret set ASANA_CONTEXT_KEY -R "$REPO" --env claude
   unset KEY
   ```
4. In the config file, set `asana.boards` (the number in each board URL → `owner/repo`) and `asana.users` (Asana user GIDs). Find user GIDs:
   ```sh
   curl -s -H "Authorization: Bearer $(security find-generic-password -s code-factory-asana-token -w)" \
     "https://app.asana.com/api/1.0/users?workspace=<workspace gid>" | jq -r '.data[] | "\(.gid) \(.name)"'
   ```
   Then run `./install.sh`. Log: `~/Library/Logs/code-factory/asana.log`.
5. Each repo's caller `claude-asana.yml` must be on its default branch: GitHub only starts manually dispatched workflows from there.
6. First test (check `asana.log`):
   - Mention the bot user in a comment as an allowed user: Claude replies. As a user not in the list: the denial reply appears.
   - Edit a description to mention the bot, once as an allowed user and once as another user. The listener attributes it to the author of the latest `notes_changed` story; confirm Asana returns those stories with `created_by`, else every description request is denied.

Only users in `asana.users` can trigger Claude; other board members get a reply asking them to get their user ID added. To add someone, edit the config file and re-run `./install.sh`. The context still contains everyone's comments on that task.
Tasks on that board are sent to the Claude API. Keep personal and confidential data out of them.

## Security

- Public repo: only `OWNER`/`MEMBER`/`COLLABORATOR` can trigger the workflow.
- Only `claude.yml` and `claude-asana.yml` target the repos' runner labels. Keep other workflows on GitHub-hosted runners.
- Keep "Require approval for all outside collaborators" enabled under Settings → Actions. Fork PR runs need a maintainer's approval and get no secrets.
- Runner VMs run with `--net-softnet` (see `vm.net_flags`), so a job cannot reach the LAN.
- The runner App can only manage org runners. It cannot read code, settings or secrets.
  With Asana enabled, it can also start and read workflow runs in the repos (Actions: Read and write).
- `claude.yml` refuses fork PRs: their code would run with write credentials.
- `claude.yml` stops when the thread has text from anyone who is not `OWNER`/`MEMBER`/`COLLABORATOR` or a trusted bot (code-factory's `.github/scripts/claude-thread-authors.mts`). Other threads and later comments that Claude reads itself with `gh` are not checked.
- The App key stays on the host. Installation tokens live 1 h. VMs receive only a single-use JIT runner config.
