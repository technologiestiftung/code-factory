#!/usr/bin/env bash
# Builds the "golden" Tart VM of one repo in the config file (.repos), that its runner VMs are cloned from.
#   ./build-golden.sh          # all repos in the config file
#   ./build-golden.sh <name>   # one repo, e.g. baergpt
# The image holds a checkout of the repo's branch and whatever its .claude-runner/setup.sh installs.
# rebuild-if-needed.sh runs this nightly when the branch has new commits.
set -euo pipefail

HERE="$(cd "$(dirname "$0")" && pwd)"
source "$HERE/config.sh"
source "$HERE/lib.sh"

# No argument: build every repo this host serves, one after another.
if [ $# -eq 0 ]; then
  status=0
  for name in $(repo_names); do "$0" "$name" || { echo "Build of $name failed"; status=1; }; done
  exit "$status"
fi
[ $# -eq 1 ] || { echo "Usage: $0 [repo name]   (one of: $(repo_names | tr '\n' ' '))"; exit 1; }
load_repo "$1"

LOCK="$HOME/.config/baergpt-runner/build.lock"
mkdir -p "$(dirname "$LOCK")"
mkdir "$LOCK" 2>/dev/null || { echo "Another build is running ($LOCK)"; exit 1; }
trap 'rmdir "$LOCK" 2>/dev/null || true' EXIT

BUILD_VM="$GOLDEN_VM-build"
# Taken before the build: if the branch moves meanwhile, the next nightly check rebuilds.
FINGERPRINT="$(fingerprint)"

# Bun and Claude Code: the versions the pinned claude-code-action would install itself.
# Read from this checkout's reusable workflow: keep it on the code-factory commit the repos pin.
ACTION_SHA="$(<"$HERE/../.github/workflows/claude.yml" grep -o 'anthropics/claude-code-action@[0-9a-f]\{40\}' | cut -d@ -f2)"
ACTION_RAW="https://raw.githubusercontent.com/anthropics/claude-code-action/$ACTION_SHA"
ACTION_YML="$(curl -fsSL "$ACTION_RAW/action.yml")"
RUN_TS="$(curl -fsSL "$ACTION_RAW/src/entrypoints/run.ts")"
BUN_VERSION="$(awk '/bun-version:/{print $2}' <<<"$ACTION_YML" | head -n1)"
CLAUDE_CODE_VERSION="$(grep -o 'claudeCodeVersion = "[^"]*"' <<<"$RUN_TS" | head -n1 | cut -d'"' -f2)"
[ -n "$BUN_VERSION" ] && [ -n "$CLAUDE_CODE_VERSION" ] || { echo "Could not read bun/Claude Code versions from action $ACTION_SHA"; exit 1; }

# These come from files on GitHub and end up in a remote shell command: allow plain values only.
# (REPO and WARM_BRANCH are checked by load_repo.)
for v in RUNNER_VERSION BUN_VERSION CLAUDE_CODE_VERSION; do
  [[ "${!v}" =~ ^[0-9]+(\.[0-9]+){1,3}$ ]] || { echo "Unexpected $v: '${!v}'"; exit 1; }
done

[ -f "$SSH_KEY" ] || { mkdir -p "$(dirname "$SSH_KEY")"; ssh-keygen -q -t ed25519 -N '' -f "$SSH_KEY"; }

cleanup() { tart stop "$BUILD_VM" >/dev/null 2>&1 || true; rmdir "$LOCK" 2>/dev/null || true; }
trap cleanup EXIT

tart delete "$BUILD_VM" >/dev/null 2>&1 || true
tart clone "$BASE_IMAGE" "$BUILD_VM"
tart set "$BUILD_VM" --cpu "$VM_CPU" --memory "$VM_MEMORY_MB" --disk-size "$VM_DISK_GB"
# Same isolation as runner VMs: installers and npm postinstall scripts run here, so no host/LAN access.
tart run --no-graphics $VM_NET_FLAGS "$BUILD_VM" >/dev/null 2>&1 &
IP="$(tart ip --wait 180 "$BUILD_VM")"

# Base image ships with admin/admin. Use it once to install our key, then disable password auth.
ASKPASS="$(mktemp)"; printf '#!/bin/sh\necho admin\n' > "$ASKPASS"; chmod +x "$ASKPASS"
until SSH_ASKPASS="$ASKPASS" SSH_ASKPASS_REQUIRE=force ssh $SSH_OPTS -o PubkeyAuthentication=no "admin@$IP" \
  "mkdir -p ~/.ssh && cat >> ~/.ssh/authorized_keys" < "$SSH_KEY.pub"; do sleep 3; done
rm -f "$ASKPASS"

ssh $SSH_OPTS -i "$SSH_KEY" "admin@$IP" \
  "RUNNER_VERSION=$RUNNER_VERSION BUN_VERSION=$BUN_VERSION CLAUDE_CODE_VERSION=$CLAUDE_CODE_VERSION \
   REPO=$REPO WARM_BRANCH=$WARM_BRANCH bash -s" < "$HERE/golden/provision.sh"

# Must succeed, or the image would keep admin/admin.
ssh $SSH_OPTS -i "$SSH_KEY" "admin@$IP" \
  "echo 'PasswordAuthentication no' | sudo tee /etc/ssh/sshd_config.d/99-no-password.conf >/dev/null \
   && echo 'admin:$(openssl rand -hex 24)' | sudo chpasswd"
# The connection drops on shutdown, so its exit code is meaningless.
ssh $SSH_OPTS -i "$SSH_KEY" "admin@$IP" "sudo shutdown -h now" || true

while tart list --format json | jq -e --arg n "$BUILD_VM" '.[] | select(.Name==$n and .State=="running")' >/dev/null; do sleep 2; done

tart delete "$GOLDEN_VM" >/dev/null 2>&1 || true
tart rename "$BUILD_VM" "$GOLDEN_VM"
echo "$FINGERPRINT" > "$FINGERPRINT_FILE"
echo "Golden image ready: $GOLDEN_VM ($REPO@$WARM_BRANCH, runner $RUNNER_VERSION, bun $BUN_VERSION, claude $CLAUDE_CODE_VERSION)"
