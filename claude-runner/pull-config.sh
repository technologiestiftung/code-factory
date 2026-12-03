#!/usr/bin/env bash
# Copies the host config from 1Password to ~/.config/code-factory/config.json.
#   ./pull-config.sh op://<vault>/<item>/config.json   # first time: remembers the reference
#   ./pull-config.sh                                   # later: pulls again (install.sh runs this)
# Without a remembered reference it does nothing, so a hand-written config.json keeps working.
# The runner loop and the nightly rebuild run unattended and can't use `op` (Touch ID), so they
# read the local copy.
set -euo pipefail

CONFIG_FILE="${CONFIG_FILE:-$HOME/.config/code-factory/config.json}"
REF_FILE="$(dirname "$CONFIG_FILE")/config.op"

if [ $# -gt 0 ]; then
  [[ "$1" =~ ^op://[^/]+/[^/]+/.+ ]] || { echo "Usage: $0 [op://<vault>/<item>/<file or field>]"; exit 1; }
  mkdir -p "$(dirname "$CONFIG_FILE")"
  printf '%s\n' "$1" > "$REF_FILE"
fi
[ -f "$REF_FILE" ] || exit 0

ref="$(cat "$REF_FILE")"
command -v op >/dev/null || { echo "1Password CLI missing: brew install 1password-cli"; exit 1; }
tmp="$(mktemp "$CONFIG_FILE.XXXXXX")"
trap 'rm -f "$tmp"' EXIT
op read "$ref" > "$tmp" || { echo "op read failed for $ref"; exit 1; }
jq empty "$tmp" 2>/dev/null || { echo "$ref is not valid JSON; $CONFIG_FILE left unchanged"; exit 1; }
chmod 600 "$tmp"
mv "$tmp" "$CONFIG_FILE"
echo "Config pulled from $ref to $CONFIG_FILE."
