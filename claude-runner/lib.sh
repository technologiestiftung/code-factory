# shellcheck shell=bash disable=SC2034  # variables are used by the scripts that source this file
# Helpers shared by build-golden.sh, rebuild-if-needed.sh and runner-loop.sh. Requires config.sh.
LIB_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

REPOS_CONF="$LIB_DIR/repos.conf"

# Lines of repos.conf without comments and blank lines.
repo_lines() { sed -e 's/#.*//' "$REPOS_CONF" | awk 'NF'; }

# Short name of owner/repo: used for the golden VM, runner VMs and RUNNER_REPOS.
repo_short_name() { tr 'A-Z_.' 'a-z--' <<<"${1#*/}"; }

# Repos this host serves: every repo in repos.conf, or only those named in $RUNNER_REPOS.
repo_names() {
  local repo
  repo_lines | while read -r repo _; do
    name="$(repo_short_name "$repo")"
    if [ -z "$RUNNER_REPOS" ] || tr -s ', ' '\n' <<<"$RUNNER_REPOS" | grep -qx "$name"; then echo "$name"; fi
  done
}

# Sets the variables of repo <name> from its line in repos.conf:
#   REPO, WARM_BRANCH, RUNNER_LABEL, RUNNER_LABELS, REPO_NAME, GOLDEN_VM, FINGERPRINT_FILE
# REPO_DIR (optional, environment): local checkout of REPO, used when a file is not on WARM_BRANCH yet.
load_repo() {
  local name="$1" repo branch label
  REPO="" WARM_BRANCH="" RUNNER_LABEL=""
  while read -r repo branch label; do
    [ "$(repo_short_name "$repo")" = "$name" ] && { REPO="$repo" WARM_BRANCH="$branch" RUNNER_LABEL="$label"; break; }
  done < <(repo_lines)
  [ -n "$REPO" ] || { echo "$name is not in $REPOS_CONF" >&2; return 1; }
  # These end up in shell commands and VM names: allow plain values only.
  [[ "$name" =~ ^[a-z0-9][a-z0-9-]*$ ]] || { echo "Invalid repo name: '$name'" >&2; return 1; }
  [[ "$REPO" =~ ^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+$ ]] || { echo "$REPOS_CONF: unexpected repo '$REPO'" >&2; return 1; }
  [[ "$WARM_BRANCH" =~ ^[A-Za-z0-9._/-]+$ ]] || { echo "$REPOS_CONF: unexpected branch '$WARM_BRANCH' for $REPO" >&2; return 1; }
  RUNNER_LABEL="${RUNNER_LABEL:-claude-$name}"
  [[ "$RUNNER_LABEL" =~ ^[A-Za-z0-9._-]+$ ]] || { echo "$REPOS_CONF: unexpected label '$RUNNER_LABEL'" >&2; return 1; }
  REPO_NAME="$name"
  RUNNER_LABELS="self-hosted,linux,ARM64,tart,$RUNNER_LABEL"
  GOLDEN_VM="$name-golden"
  FINGERPRINT_FILE="$HOME/.config/baergpt-runner/$name-golden.fingerprint"
}

# A file from $WARM_BRANCH of $REPO on GitHub. Falls back to the local checkout $REPO_DIR
# (e.g. claude.yml before it is merged into $WARM_BRANCH).
repo_file() {
  curl -fsSL "https://raw.githubusercontent.com/$REPO/$WARM_BRANCH/$1" 2>/dev/null \
    || { [ -n "${REPO_DIR:-}" ] && cat "$REPO_DIR/$1"; }
}

# Hash of everything that goes into the golden image of the loaded repo: the last commit on
# WARM_BRANCH (its setup.sh, dependencies, claude.yml), these scripts and the repo's line in repos.conf.
fingerprint() {
  local head
  head="$(git ls-remote "https://github.com/$REPO.git" "refs/heads/$WARM_BRANCH" | cut -f1)"
  [ -n "$head" ] || { echo "Could not read $WARM_BRANCH of $REPO" >&2; return 1; }
  {
    echo "$head"
    cat "$LIB_DIR/config.sh" "$LIB_DIR/build-golden.sh" "$LIB_DIR/golden/provision.sh"
    echo "$REPO $WARM_BRANCH $RUNNER_LABEL"
  } | shasum -a 256 | cut -d' ' -f1
}
