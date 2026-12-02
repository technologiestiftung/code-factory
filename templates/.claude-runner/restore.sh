#!/usr/bin/env bash
# Example for a Node repo. Copy it to .claude-runner/restore.sh in your repo and adapt it.
#
# Runs at the start of every Claude job, in the job's checkout. WARM_DIR is the checkout that
# setup.sh prepared in the golden image. Reuse what it built instead of installing again.
set -euo pipefail

if [ -d "${WARM_DIR:-}" ] && cmp -s package-lock.json "$WARM_DIR/package-lock.json"; then
  echo "Lockfile matches the golden image, reusing node_modules"
  # Moving is instant: same disk.
  (cd "$WARM_DIR" && find . -maxdepth 3 -name node_modules -type d -prune) | while read -r d; do
    mkdir -p "$(dirname "$d")" && mv "$WARM_DIR/$d" "$d"
  done
else
  echo "Lockfile differs from the golden image, running npm ci"
  npm ci --prefer-offline --no-audit --no-fund
fi
