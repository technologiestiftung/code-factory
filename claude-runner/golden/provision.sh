#!/usr/bin/env bash
# Runs inside a golden VM (Ubuntu arm64, user "admin") during build-golden.sh.
# Installs what every repo's jobs need and a checkout of the repo, then runs the repo's own
# .claude-runner/setup.sh from that checkout, if there is one.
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

# Checkout of the repo's branch in ~/warm/<GitHub repo name>. Jobs find it there (WARM_DIR).
WARM_DIR="/home/admin/warm/${REPO#*/}"
git clone --depth 1 --branch "$WARM_BRANCH" "https://github.com/$REPO.git" "$WARM_DIR"

# Actions tool cache: setup.sh can install toolchains here, so actions/setup-* find them offline.
TOOLCACHE=/opt/hostedtoolcache
sudo mkdir -p "$TOOLCACHE" && sudo chown admin:admin "$TOOLCACHE"

# Repo-specific setup from the repo itself, run in the checkout. It may append:
#   - KEY=VALUE lines to ~/.runner-env, for the environment of every job
#   - directories to ~/.runner-path, one per line, put in front of the jobs' PATH
touch ~/.runner-env ~/.runner-path
if [ -f "$WARM_DIR/.claude-runner/setup.sh" ]; then
  (cd "$WARM_DIR" && WARM_DIR="$WARM_DIR" TOOLCACHE="$TOOLCACHE" bash -euxo pipefail .claude-runner/setup.sh)
fi
sudo chown -R admin:admin "$WARM_DIR"

RUNNER_PATH="$(awk 'NF' ~/.runner-path | paste -sd: -)"
RUNNER_PATH="${RUNNER_PATH:+$RUNNER_PATH:}/home/admin/.local/bin:/home/admin/.bun/bin:/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin"
{
  echo "RUNNER_TOOL_CACHE=$TOOLCACHE"
  echo "AGENT_TOOLSDIRECTORY=$TOOLCACHE"
  echo "WARM_DIR=$WARM_DIR"
  echo "PATH=$RUNNER_PATH"
  cat ~/.runner-env
} > ~/actions-runner/.env
rm -f ~/.runner-env ~/.runner-path

# Shrink the image.
sudo apt-get clean
sudo rm -rf /var/lib/apt/lists/* /tmp/*
sudo fstrim -av || true
