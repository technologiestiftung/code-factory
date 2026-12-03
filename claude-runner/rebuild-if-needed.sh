#!/usr/bin/env bash
# Run nightly by launchd. For each repo in the config file, rebuilds its golden image if its branch has
# new commits, these scripts changed, or the image is older than $GOLDEN_MAX_AGE_DAYS (OS and package
# security updates).
set -euo pipefail

HERE="$(cd "$(dirname "$0")" && pwd)"
source "$HERE/config.sh"
source "$HERE/lib.sh"
export PATH="/opt/homebrew/bin:/usr/local/bin:$PATH"

log() { echo "$(date '+%F %T') $*"; }

status=0
for name in $(repo_names); do
  load_repo "$name" || { status=1; continue; }
  current="$(fingerprint)" || { log "$name: could not compute fingerprint"; status=1; continue; }
  previous="$(cat "$FINGERPRINT_FILE" 2>/dev/null || true)"
  age_days=999
  [ -f "$FINGERPRINT_FILE" ] && age_days=$(( ($(date +%s) - $(stat -f %m "$FINGERPRINT_FILE")) / 86400 ))

  if [ "$current" = "$previous" ] && [ "$age_days" -lt "$GOLDEN_MAX_AGE_DAYS" ] && tart get "$GOLDEN_VM" >/dev/null 2>&1; then
    log "$name: golden image up to date (${age_days}d old)"
    continue
  fi

  log "$name: rebuilding golden image (branch or scripts changed: $([ "$current" != "$previous" ] && echo yes || echo no), age: ${age_days}d)"
  # One failing repo must not block the others.
  if "$HERE/build-golden.sh" "$name"; then log "$name: rebuild done"; else log "$name: rebuild failed"; status=1; fi
done
exit "$status"
