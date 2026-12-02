# Claude self-hosted runner (Tart)

`@claude` mentions in issues and PRs run `.github/workflows/claude.yml` on a Mac host.
Each job gets a fresh Ubuntu arm64 VM, cloned (APFS copy-on-write) from its repo's golden image, and deleted afterwards.

Each repo the host serves has a folder `repos/<name>/` and its own golden image `<name>-golden`.
The workflows (`claude.yml`, `claude-asana.yml`) live in each repo; see [`templates/`](../templates).

```
runner-loop.sh (LaunchAgent), every RUNNER_POLL_SECONDS:
  per repo: queued jobs with the repo's label − VMs still waiting for a job = VMs to start
  per VM (at most RUNNER_SLOTS at once, across repos):
    tart clone <name>-golden → boot → JIT-register runner → 1 job → tart delete
    no job within RUNNER_IDLE_MINUTES → delete VM and runner registration
```

## Repos

`repos/<name>/repo.conf` (required):

| Key | Meaning |
|---|---|
| `REPO` | `owner/repo` on GitHub |
| `WARM_BRANCH` | Branch the image is built from (versions, `node_modules`) |
| `RUNNER_LABEL` | Label in the workflows' `runs-on` (default `claude-<name>`) |
| `RUNNER_GROUP` | Runner group ID (default `RUNNER_GROUP_ID` in `config.sh`) |
| `FINGERPRINT_FILES` | Files on `WARM_BRANCH` that trigger a rebuild when they change (`claude.yml` always does) |

`repos/<name>/provision.sh` (optional): repo-specific setup inside the VM, run in the warm checkout. It can add `KEY=VALUE` lines to `~/.runner-env` for the runner's environment.

`RUNNER_REPOS` in the host env file limits the host to some repos (default: all folders).
`REPO_DIR` points to a local checkout, to build an image before a changed `claude.yml` reaches `WARM_BRANCH`: `REPO_DIR=~/Developer/baergpt ./build-golden.sh baergpt`.

Add a repo:

1. Create `repos/<name>/repo.conf` (and `provision.sh` if needed).
2. Copy the workflows from `templates/` into the repo. Set `runs-on` to the repo's label.
3. Give the runner group and the runner App installation access to the repo.
4. Build its image: `./build-golden.sh <name>`. Then restart the loop: `./install.sh`.

The warm checkout clones without credentials, so it only works for public repos for now.

## Golden image contents

All repos: Docker, `gh`, 1Password CLI, Actions runner, a checkout of `WARM_BRANCH` in `~/warm/<repo>`, Node from its `.nvmrc` (in the Actions tool cache) and npm from `packageManager`.
Bun and Claude Code at the versions pinned inside the `claude-code-action` SHA from the repo's `claude.yml`.

BärGPT (`repos/baergpt/provision.sh`): Supabase CLI (`.tool-versions`) and its Docker images, Playwright browsers and deps, and installed `node_modules` that jobs reuse.

## Setup

1. Install tools:
   ```sh
   brew install openai/tools/tart openai/tools/softnet gh
   gh auth login
   sudo chown root:wheel "$(readlink -f "$(which softnet)")" && sudo chmod u+s "$(readlink -f "$(which softnet)")"
   ```
   `jq` ships with macOS. The Asana listener also needs Node ≥ 24 on the host. Runner VMs use `softnet` (internet only, no host/LAN access), which needs the SUID bit. Re-run the `chmod` after `brew upgrade softnet`.
2. Org admin: create a runner group `baergpt-claude` (Org settings → Actions → Runner groups) with repository access limited to `baergpt`. Turn on **Allow public repositories**. Leave workflow access unrestricted: GitHub requires a pinned ref there, and PR review comments run from the PR ref. Put its ID in `RUNNER_GROUP_ID` in `config.sh`:
   ```sh
   gh api orgs/technologiestiftung/actions/runner-groups -q '.runner_groups[] | "\(.id) \(.name)"'
   ```
   Then create an org-owned GitHub App (no webhook). Permissions: organization **Self-hosted runners: Read and write**, repository **Actions: Read and write** (read: find queued jobs; write: the Asana listener starts workflows). Install it on the org with access to the repos in `repos/` only. Set its App ID as `GITHUB_APP_ID` in `config.sh`. Generate a private key and store it in the keychain, then delete the file:
   ```sh
   # Via stdin (security -i), so the key never shows up in the process list.
   printf 'add-generic-password -U -a %s -s baergpt-runner-app-key -w %s\n' "$USER" "$(base64 -i app.pem)" | security -i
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
   tail -f ~/Library/Logs/baergpt-runner/runner.log
   ```
5. Add the repo secret `ANTHROPIC_API_KEY` (an org API key from console.anthropic.com).
6. Install the Claude GitHub App on the repo: https://github.com/apps/claude

## Operations

- Nightly at 03:00, `rebuild-if-needed.sh` rebuilds each repo's golden image when its inputs on `WARM_BRANCH` changed (`FINGERPRINT_FILES`, `claude.yml`, these scripts, the repo's folder) or it is older than 7 days. Builds run one at a time. Log: `~/Library/Logs/baergpt-runner/rebuild.log`.
- Manual rebuild: `./build-golden.sh <name>`. Running VMs are unaffected; new clones use the new image.
- Jobs reuse the image's `node_modules` when `package-lock.json` matches the baked checkout, else they run `npm ci` from the baked cache.
- Stop: `launchctl bootout gui/$(id -u)/berlin.technologiestiftung.baergpt-runner` (and `...-rebuild`, `berlin.technologiestiftung.baergpt-asana-listener`).
- Tune `RUNNER_SLOTS` (max VMs across all repos), `RUNNER_POLL_SECONDS`, `RUNNER_IDLE_MINUTES`, `VM_CPU`, `VM_MEMORY_MB`, `GOLDEN_MAX_AGE_DAYS` in `config.sh`.
- A job waits about 30 s longer than with pre-started VMs: the VM boots after the job is queued.
- The host must stay logged in (LaunchAgent). Disable sleep: `sudo pmset -a sleep 0`.

## Asana

@-mention the bot user `Claude (Prototyping)` in a task comment or description on one of the configured Asana boards. Plain text "@claude" does not trigger.
`asana-listener.mts` (LaunchAgent) polls the boards every 10 s (`ASANA_POLL_SECONDS`) and starts `.github/workflows/claude-asana.yml` with the task as input.
Claude answers, or opens a PR against `staging`, or pushes to an existing PR. The listener posts the reply as a comment by the bot user; its own comments never re-trigger.
The bot user's token stays in the keychain on this Mac. It never reaches GitHub or Claude.

Setup:

1. Runner App: add repository permission **Actions: Read and write**, and give its installation access to `baergpt`.
2. Log in to Asana as the bot user `Claude (Prototyping)`, add it to every configured board, and create a personal access token for it (My settings → Apps → Developer apps). Store the token (`-U` replaces an old one):
   ```sh
   security add-generic-password -U -a "$USER" -s baergpt-asana-token -w   # prompts for the token
   ```
   Or store it in 1Password and set `ASANA_PERSONAL_ACCESS_TOKEN_OP` (e.g. `op://Vault/Item/ASANA_PERSONAL_ACCESS_TOKEN`) in `~/.config/baergpt-runner/env`; `install.sh` then copies it into the keychain on every run.
   The listener reads the token and the bot's user GID (`/users/me`) once at startup. After changing the token, restart it: `launchctl kickstart -k gui/$(id -u)/berlin.technologiestiftung.baergpt-asana-listener`.
3. Create the key that encrypts tasks and replies (run logs and artifacts are public). It goes to the keychain and the secret `ASANA_CONTEXT_KEY` of the environment `asana` (deployment branches: `main` only), and never appears on screen:
   ```sh
   KEY="$(openssl rand -base64 32)"
   printf 'add-generic-password -U -a %s -s baergpt-asana-context-key -w %s\n' "$USER" "$KEY" | security -i
   printf '%s' "$KEY" | gh secret set ASANA_CONTEXT_KEY -R technologiestiftung/baergpt --env asana
   unset KEY
   ```
4. Set `ASANA_PROJECT_GIDS` (the number in each board URL, comma-separated) and `ASANA_ALLOWED_USERS` (Asana user GIDs, comma-separated; command in `config.sh`) in `~/.config/baergpt-runner/env` (per host, not in git), or store them in 1Password and set `ASANA_PROJECT_GIDS_OP` / `ASANA_ALLOWED_USERS_OP` there instead (e.g. `op://Vault/Item/field`; `install.sh` reads them with `op read`). Then run `./install.sh`. Log: `~/Library/Logs/baergpt-runner/asana.log`.
5. `claude-asana.yml` must be on `main`: GitHub only starts manually dispatched workflows from the default branch.
6. First test (check `asana.log`):
   - Mention `@Claude (Prototyping)` in a comment as an allowed user: Claude replies. As a user not in the list: the denial reply appears.
   - Edit a description to mention the bot, once as an allowed user and once as another user. The listener attributes it to the author of the latest `notes_changed` story; confirm Asana returns those stories with `created_by`, else every description request is denied.

Only users in `ASANA_ALLOWED_USERS` can trigger Claude; other board members get a reply asking them to get their user ID added. To add someone, edit the env file and re-run `./install.sh`. The context still contains everyone's comments on that task.
Tasks on that board are sent to the Claude API. Keep personal and confidential data out of them.

## Security

- Public repo: only `OWNER`/`MEMBER`/`COLLABORATOR` can trigger the workflow.
- Only `claude.yml` and `claude-asana.yml` target the `baergpt-claude` label. Keep other workflows on GitHub-hosted runners.
- Keep "Require approval for all outside collaborators" enabled under Settings → Actions. Fork PR runs need a maintainer's approval and get no secrets.
- Runner VMs run with `--net-softnet` (see `VM_NET_FLAGS`), so a job cannot reach the LAN.
- The runner App can only manage org runners. It cannot read code, settings or secrets.
  With Asana enabled, it can also start and read workflow runs in `baergpt` (Actions: Read and write).
- `claude.yml` refuses fork PRs: their code would run with write credentials.
- The App key stays on the host. Installation tokens live 1 h. VMs receive only a single-use JIT runner config.
