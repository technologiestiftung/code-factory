#!/usr/bin/env bash
# Example for a Node repo. Copy it to .claude-runner/setup.sh in your repo and adapt it.
#
# Runs once per golden image build, inside the VM (Ubuntu arm64, user "admin", passwordless sudo),
# in a checkout of the branch set in the runner host config. Docker, git, gh, jq, Bun and Claude Code are there already.
# Available: WARM_DIR (this checkout), TOOLCACHE (Actions tool cache).
# To set up the jobs' environment, append:
#   KEY=VALUE lines to ~/.runner-env
#   directories to ~/.runner-path (put in front of PATH)
set -euxo pipefail

# Node from .nvmrc into the tool cache, so actions/setup-node finds it offline.
NODE_VERSION="$(tr -d 'v \n' < .nvmrc)"
[[ "$NODE_VERSION" =~ ^[0-9]+(\.[0-9]+){2}$ ]] || { echo "Unexpected .nvmrc: '$NODE_VERSION'"; exit 1; }
NODE_DIR="$TOOLCACHE/node/$NODE_VERSION/arm64"
mkdir -p "$NODE_DIR"
curl -fsSL "https://nodejs.org/dist/v$NODE_VERSION/node-v$NODE_VERSION-linux-arm64.tar.xz" \
  | tar -xJ --strip-components=1 -C "$NODE_DIR"
touch "$NODE_DIR.complete"
export PATH="$NODE_DIR/bin:$PATH"
echo "$NODE_DIR/bin" >> ~/.runner-path

# npm at the version in package.json "packageManager", if set.
NPM_VERSION="$(jq -r '(.packageManager // "") | select(startswith("npm@")) | split("@")[1] | split("+")[0]' package.json)"
if [ -n "$NPM_VERSION" ]; then
  [[ "$NPM_VERSION" =~ ^[0-9]+(\.[0-9]+){2}$ ]] || { echo "Unexpected npm version: '$NPM_VERSION'"; exit 1; }
  npm install -g "npm@$NPM_VERSION"
fi

# Installed node_modules for restore.sh, and a filled npm cache for when the lockfile differs.
npm ci --no-audit --no-fund
