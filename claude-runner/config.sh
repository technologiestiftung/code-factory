# shellcheck shell=bash disable=SC2034  # variables are used by the scripts that source this file
# Loads the host config ~/.config/baergpt-runner/config.json (not in git; see config.example.json).
# It is the only place for host settings: repos, Asana boards and users, GitHub App, VM sizes.
# Keys missing in the file use the defaults below. Secrets stay in the keychain.
CONFIG_FILE="${CONFIG_FILE:-$HOME/.config/baergpt-runner/config.json}"
[ -f "$CONFIG_FILE" ] || { echo "Missing $CONFIG_FILE (copy claude-runner/config.example.json)" >&2; exit 1; }
jq empty "$CONFIG_FILE" || { echo "$CONFIG_FILE is not valid JSON" >&2; exit 1; }

# cfg <jq path> <default>: a value from the config file, or the default.
cfg() { jq -r --arg d "$2" "($1) // \$d | tostring" "$CONFIG_FILE"; }

ORG="$(cfg .github.org technologiestiftung)"
# GitHub App that registers runners and, for Asana, dispatches claude-asana.yml. See README, setup.
GITHUB_APP_ID="$(cfg .github.app_id "")"
KEYCHAIN_SERVICE="$(cfg .github.app_key_keychain_service baergpt-runner-app-key)"
# Org runner group (Org settings → Actions → Runner groups) that all repos use.
RUNNER_GROUP_ID="$(cfg .github.runner_group_id "")"

RUNNER_SLOTS="$(cfg .runner.slots 2)"                # max VMs at once, across all repos
RUNNER_POLL_SECONDS="$(cfg .runner.poll_seconds 10)" # how often runner-loop.sh checks for queued jobs
RUNNER_IDLE_MINUTES="$(cfg .runner.idle_minutes 10)" # delete a VM that got no job in this time
GOLDEN_MAX_AGE_DAYS="$(cfg .runner.golden_max_age_days 7)" # nightly check rebuilds at least this often
VM_CPU="$(cfg .vm.cpu 4)"
VM_MEMORY_MB="$(cfg .vm.memory_mb 8192)"
VM_DISK_GB="$(cfg .vm.disk_gb 60)"
# Runner VMs: internet only, no host/LAN access. Needs softnet with the SUID bit (see README).
VM_NET_FLAGS="$(cfg .vm.net_flags --net-softnet)"

# Asana listener: enabled when .asana.boards is not empty. Secrets in the keychain:
#   ASANA_KEYCHAIN_SERVICE              PAT of the bot user
#   ASANA_CONTEXT_KEY_SERVICE-<name>    encryption key per repo, same value as its ASANA_CONTEXT_KEY secret
ASANA_KEYCHAIN_SERVICE="$(cfg .asana.token_keychain_service baergpt-asana-token)"
ASANA_CONTEXT_KEY_SERVICE="$(cfg .asana.context_key_keychain_service baergpt-asana-context-key)"
# Optional 1Password reference to the bot user's token. install.sh copies it into the keychain.
ASANA_PERSONAL_ACCESS_TOKEN_OP="$(cfg .asana.token_op "")"

# Fixed for all hosts: changed through a PR, and part of the golden image fingerprint.
BASE_IMAGE="ghcr.io/cirruslabs/ubuntu:24.04"
RUNNER_VERSION="2.338.2"
STATE_DIR="$HOME/.config/baergpt-runner/state"
SSH_KEY="$HOME/.config/baergpt-runner/id_ed25519"
SSH_OPTS="-o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null -o LogLevel=ERROR -o ConnectTimeout=5"
