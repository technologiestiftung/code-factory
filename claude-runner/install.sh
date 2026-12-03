#!/usr/bin/env bash
# Installs the runner loop as a LaunchAgent for the current user.
set -euo pipefail

HERE="$(cd "$(dirname "$0")" && pwd)"
# Refresh config.json from 1Password, if pull-config.sh was set up (see README, Config).
"$HERE/pull-config.sh"
source "$HERE/config.sh"
source "$HERE/lib.sh"
LOG_DIR="$HOME/Library/Logs/code-factory"

command -v tart >/dev/null || { echo "Install tart: brew install openai/tools/tart openai/tools/softnet"; exit 1; }
command -v jq >/dev/null || { echo "jq missing (ships with macOS)"; exit 1; }
[ -n "$(repo_names)" ] || { echo "No repos: add them to .repos in $CONFIG_FILE"; exit 1; }
for name in $(repo_names); do
  load_repo "$name"
  tart get "$GOLDEN_VM" >/dev/null 2>&1 || { echo "Golden VM $GOLDEN_VM missing. Run ./build-golden.sh $name first."; exit 1; }
done
[[ "$GITHUB_APP_ID" =~ ^[0-9]+$ ]] || { echo "Set .github.app_id (a number) in $CONFIG_FILE"; exit 1; }
[[ "$RUNNER_GROUP_ID" =~ ^[0-9]+$ ]] || { echo "Set .github.runner_group_id (a number) in $CONFIG_FILE"; exit 1; }
security find-generic-password -s "$KEYCHAIN_SERVICE" -w >/dev/null 2>&1 \
  || { echo "App key missing. See README, setup step 2 (stores it via security -i)."; exit 1; }

mkdir -p "$LOG_DIR" "$HOME/Library/LaunchAgents"
# Runner loop (always on) and nightly golden image rebuild check.
for LABEL in berlin.technologiestiftung.code-factory-runner berlin.technologiestiftung.code-factory-rebuild; do
  PLIST="$HOME/Library/LaunchAgents/$LABEL.plist"
  sed -e "s#__RUNNER_DIR__#$HERE#g" -e "s#__LOG_DIR__#$LOG_DIR#g" "$HERE/$LABEL.plist" > "$PLIST"
  launchctl bootout "gui/$(id -u)/$LABEL" 2>/dev/null || true
  launchctl bootstrap "gui/$(id -u)" "$PLIST"
done

# Bot user token: copied from 1Password into the keychain via stdin (not argv), then dropped from the shell.
if [ -n "$ASANA_PERSONAL_ACCESS_TOKEN_OP" ]; then
  command -v op >/dev/null || { echo "1Password CLI missing: brew install 1password-cli"; exit 1; }
  ASANA_PERSONAL_ACCESS_TOKEN="$(op read "$ASANA_PERSONAL_ACCESS_TOKEN_OP" | tr -d '[:space:]')" \
    || { echo "op read failed for .asana.token_op ($ASANA_PERSONAL_ACCESS_TOKEN_OP)"; exit 1; }
  [ -n "$ASANA_PERSONAL_ACCESS_TOKEN" ] || { echo ".asana.token_op ($ASANA_PERSONAL_ACCESS_TOKEN_OP) is empty in 1Password"; exit 1; }
  printf 'add-generic-password -U -a %s -s %s -w %s\n' "$USER" "$ASANA_KEYCHAIN_SERVICE" "$ASANA_PERSONAL_ACCESS_TOKEN" | security -i
  unset ASANA_PERSONAL_ACCESS_TOKEN
  echo "Asana bot user token copied from 1Password to keychain service $ASANA_KEYCHAIN_SERVICE."
fi

ASANA_LABEL=berlin.technologiestiftung.code-factory-asana-listener
ASANA_PLIST="$HOME/Library/LaunchAgents/$ASANA_LABEL.plist"
if [ "$(jq '.asana.boards // {} | length' "$CONFIG_FILE")" -gt 0 ]; then
  # Validate everything first: on failure the running listener stays untouched.
  security find-generic-password -s "$ASANA_KEYCHAIN_SERVICE" -w >/dev/null 2>&1 \
    || { echo "Asana bot user token missing. Set .asana.token_op, or run: security add-generic-password -U -a \"\$USER\" -s $ASANA_KEYCHAIN_SERVICE -w"; exit 1; }
  jq -e '.asana.users | type == "array" and length > 0 and all(type == "string" and test("^[0-9]+$"))' "$CONFIG_FILE" >/dev/null \
    || { echo ".asana.users: list of Asana user GIDs as strings, e.g. [\"1111\"]"; exit 1; }
  jq -e '.asana.boards | type == "object" and (keys | all(test("^[0-9]+$")))' "$CONFIG_FILE" >/dev/null \
    || { echo ".asana.boards: Asana project GID (string) → owner/repo"; exit 1; }
  for repo in $(jq -r '.asana.boards | [.[]] | unique | .[]' "$CONFIG_FILE"); do
    name="$(repo_short_name "$repo")"
    load_repo "$name" >/dev/null || { echo ".asana.boards: $repo is not in .repos"; exit 1; }
    security find-generic-password -s "$ASANA_CONTEXT_KEY_SERVICE-$name" -w >/dev/null 2>&1 \
      || { echo "Asana context key for $repo missing (keychain service $ASANA_CONTEXT_KEY_SERVICE-$name). See README, Asana setup."; exit 1; }
  done
  NODE_BIN="$(command -v node)" || { echo "node missing"; exit 1; }
  NEW_PLIST="$(mktemp)"
  sed -e "s#__RUNNER_DIR__#$HERE#g" -e "s#__LOG_DIR__#$LOG_DIR#g" -e "s#__NODE_BIN__#$NODE_BIN#g" \
    -e "s#__CONFIG_FILE__#$CONFIG_FILE#g" "$HERE/$ASANA_LABEL.plist" > "$NEW_PLIST"
  plutil -lint -s "$NEW_PLIST" || { rm -f "$NEW_PLIST"; echo "Generated Asana plist is invalid"; exit 1; }

  launchctl bootout "gui/$(id -u)/$ASANA_LABEL" 2>/dev/null || true
  mv "$NEW_PLIST" "$ASANA_PLIST"
  launchctl bootstrap "gui/$(id -u)" "$ASANA_PLIST"
  echo "Asana listener started for boards $(jq -r '.asana.boards | to_entries | map("\(.key) → \(.value)") | join(", ")' "$CONFIG_FILE"). Logs: $LOG_DIR/asana.log"
else
  # Disabled on purpose: stop it and remove its plist, so it does not come back at login.
  launchctl bootout "gui/$(id -u)/$ASANA_LABEL" 2>/dev/null || true
  rm -f "$ASANA_PLIST"
  echo "Asana listener disabled (.asana.boards is empty)."
fi
echo "Runner loop started. Logs: tail -f $LOG_DIR/runner.log"
echo "Nightly rebuild check at 03:00. Logs: $LOG_DIR/rebuild.log"
