#!/usr/bin/env bash
# LaunchAgent entry point: loads config.sh (defaults, keychain service names) and starts the Asana
# listener with Node. The listener reads repos, boards and users from the config file itself.
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
source "$HERE/config.sh"
export CONFIG_FILE ORG GITHUB_APP_ID KEYCHAIN_SERVICE ASANA_KEYCHAIN_SERVICE ASANA_CONTEXT_KEY_SERVICE
exec "${NODE_BIN:-node}" "$HERE/asana-listener.mts"
