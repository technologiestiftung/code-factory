#!/usr/bin/env bash
# Runs inside a golden VM (Ubuntu arm64, user "admin") during build-golden.sh.
# Installs what every repo's jobs need, a warm checkout of the repo, then the repo's own
# provision script (repos/<name>/provision.sh, copied to /tmp/repo-provision.sh) if there is one.
set -euxo pipefail

: "${RUNNER_VERSION:?}" "${BUN_VERSION:?}" "${CLAUDE_CODE_VERSION:?}" "${REPO:?}" "${WARM_BRANCH:?}"
export DEBIAN_FRONTEND=noninteractive

sudo apt-get update
sudo apt-get -y upgrade
sudo apt-get install -y --no-install-recommends \
  build-essential ca-certificates curl git gnupg jq unzip zip xz-utils rsync \
  python3 libicu-dev

# Docker
sudo install -m 0755 -d /etc/apt/keyrings
curl -fsSL https://download.docker.com/linux/ubuntu/gpg | sudo gpg --dearmor -o /etc/apt/keyrings/docker.gpg
echo "deb [arch=arm64 signed-by=/etc/apt/keyrings/docker.gpg] https://download.docker.com/linux/ubuntu $(. /etc/os-release && echo "$VERSION_CODENAME") stable" \
  | sudo tee /etc/apt/sources.list.d/docker.list >/dev/null

# GitHub CLI
curl -fsSL https://cli.github.com/packages/githubcli-archive-keyring.gpg | sudo tee /etc/apt/keyrings/githubcli.gpg >/dev/null
echo "deb [arch=arm64 signed-by=/etc/apt/keyrings/githubcli.gpg] https://cli.github.com/packages stable main" \
  | sudo tee /etc/apt/sources.list.d/github-cli.list >/dev/null

# 1Password CLI
curl -fsSL https://downloads.1password.com/linux/keys/1password.asc | sudo gpg --dearmor -o /etc/apt/keyrings/1password.gpg
echo "deb [arch=arm64 signed-by=/etc/apt/keyrings/1password.gpg] https://downloads.1password.com/linux/debian/arm64 stable main" \
  | sudo tee /etc/apt/sources.list.d/1password.list >/dev/null

sudo apt-get update
sudo apt-get install -y docker-ce docker-ce-cli containerd.io docker-buildx-plugin docker-compose-plugin gh 1password-cli
sudo usermod -aG docker admin
sudo systemctl start docker

# Bun and Claude Code for anthropics/claude-code-action
# (claude.yml passes path_to_bun_executable / path_to_claude_code_executable).
curl -fsSL https://bun.sh/install | bash -s "bun-v$BUN_VERSION"
curl -fsSL https://claude.ai/install.sh | bash -s -- "$CLAUDE_CODE_VERSION"
~/.bun/bin/bun --version
~/.local/bin/claude --version

# GitHub Actions runner (registered per job via --jitconfig)
mkdir -p ~/actions-runner
curl -fsSL "https://github.com/actions/runner/releases/download/v$RUNNER_VERSION/actions-runner-linux-arm64-$RUNNER_VERSION.tar.gz" \
  | tar -xz -C ~/actions-runner

# Warm checkout in ~/warm/<GitHub repo name>; the warm-node-modules action looks for it there.
WARM_DIR="/home/admin/warm/${REPO#*/}"
git clone --depth 1 --branch "$WARM_BRANCH" "https://github.com/$REPO.git" "$WARM_DIR"

# Node from the repo's .nvmrc into the Actions tool cache, so actions/setup-node finds it offline.
# npm at the version in package.json "packageManager", if set.
TOOLCACHE=/opt/hostedtoolcache
RUNNER_PATH=/home/admin/.local/bin:/home/admin/.bun/bin:/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin
sudo mkdir -p "$TOOLCACHE" && sudo chown admin:admin "$TOOLCACHE"
if [ -f "$WARM_DIR/.nvmrc" ]; then
  NODE_VERSION="$(tr -d 'v \n' < "$WARM_DIR/.nvmrc")"
  [[ "$NODE_VERSION" =~ ^[0-9]+(\.[0-9]+){2}$ ]] || { echo "Unexpected .nvmrc: '$NODE_VERSION'"; exit 1; }
  NODE_DIR="$TOOLCACHE/node/$NODE_VERSION/arm64"
  mkdir -p "$NODE_DIR"
  curl -fsSL "https://nodejs.org/dist/v$NODE_VERSION/node-v$NODE_VERSION-linux-arm64.tar.xz" \
    | tar -xJ --strip-components=1 -C "$NODE_DIR"
  touch "$NODE_DIR.complete"
  echo "export PATH=$NODE_DIR/bin:\$PATH" | sudo tee /etc/profile.d/node.sh >/dev/null
  export PATH="$NODE_DIR/bin:$PATH"
  RUNNER_PATH="$NODE_DIR/bin:$RUNNER_PATH"
  NPM_VERSION="$(jq -r '(.packageManager // "") | select(startswith("npm@")) | split("@")[1] | split("+")[0]' "$WARM_DIR/package.json" 2>/dev/null || true)"
  if [ -n "$NPM_VERSION" ]; then
    [[ "$NPM_VERSION" =~ ^[0-9]+(\.[0-9]+){2}$ ]] || { echo "Unexpected npm version: '$NPM_VERSION'"; exit 1; }
    npm install -g "npm@$NPM_VERSION"
  fi
fi

# Repo-specific setup. It runs in $WARM_DIR and may add KEY=VALUE lines to ~/.runner-env
# for the runner's environment.
touch ~/.runner-env
if [ -f /tmp/repo-provision.sh ]; then
  (cd "$WARM_DIR" && WARM_DIR="$WARM_DIR" TOOLCACHE="$TOOLCACHE" bash -euxo pipefail /tmp/repo-provision.sh)
fi
sudo chown -R admin:admin "$WARM_DIR"

{
  echo "RUNNER_TOOL_CACHE=$TOOLCACHE"
  echo "AGENT_TOOLSDIRECTORY=$TOOLCACHE"
  echo "PATH=$RUNNER_PATH"
  cat ~/.runner-env
} > ~/actions-runner/.env
rm -f ~/.runner-env

# Shrink the image.
sudo apt-get clean
sudo rm -rf /var/lib/apt/lists/* /tmp/*
sudo fstrim -av || true
