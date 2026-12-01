# shellcheck shell=bash disable=SC2034  # variables are used by the scripts that source this file
# Helpers shared by build-golden.sh, rebuild-if-needed.sh and runner-loop.sh. Requires config.sh.
LIB_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

# Repos this host serves: $RUNNER_REPOS, or every folder in repos/.
repo_names() {
  if [ -n "$RUNNER_REPOS" ]; then
    tr ', ' '\n\n' <<<"$RUNNER_REPOS" | grep -v '^$'
  else
    find "$LIB_DIR/repos" -mindepth 2 -maxdepth 2 -name repo.conf | awk -F/ '{print $(NF-1)}' | sort
  fi
}

# Sets the per-repo variables for repo <name> from repos/<name>/repo.conf:
#   REPO, WARM_BRANCH, RUNNER_LABEL, RUNNER_GROUP, FINGERPRINT_FILES (from repo.conf)
#   REPO_NAME, REPO_RUNNER_GROUP_ID, RUNNER_LABELS, GOLDEN_VM, FINGERPRINT_FILE, REPO_PROVISION (derived)
# REPO_DIR (optional, environment): local checkout of REPO, used when a file is not on WARM_BRANCH yet.
load_repo() {
  local name="$1" conf="$LIB_DIR/repos/$1/repo.conf"
  [[ "$name" =~ ^[a-z0-9][a-z0-9-]*$ ]] || { echo "Invalid repo name: '$name'" >&2; return 1; }
  [ -f "$conf" ] || { echo "Missing $conf" >&2; return 1; }
  REPO="" WARM_BRANCH="" RUNNER_LABEL="" RUNNER_GROUP="" FINGERPRINT_FILES=""
  # shellcheck disable=SC1090
  source "$conf"
  [ -n "$REPO" ] && [ -n "$WARM_BRANCH" ] || { echo "$conf: set REPO and WARM_BRANCH" >&2; return 1; }
  [[ "$WARM_BRANCH" =~ ^[A-Za-z0-9._/-]+$ ]] || { echo "$conf: unexpected WARM_BRANCH '$WARM_BRANCH'" >&2; return 1; }
  REPO_NAME="$name"
  RUNNER_LABEL="${RUNNER_LABEL:-claude-$name}"
  RUNNER_LABELS="self-hosted,linux,ARM64,tart,$RUNNER_LABEL"
  REPO_RUNNER_GROUP_ID="${RUNNER_GROUP:-$RUNNER_GROUP_ID}"
  GOLDEN_VM="$name-golden"
  FINGERPRINT_FILE="$HOME/.config/baergpt-runner/$name-golden.fingerprint"
  REPO_PROVISION="$LIB_DIR/repos/$name/provision.sh"
}

# A file from $WARM_BRANCH of $REPO on GitHub. Falls back to the local checkout $REPO_DIR
# (e.g. claude.yml before it is merged into $WARM_BRANCH).
repo_file() {
  curl -fsSL "https://raw.githubusercontent.com/$REPO/$WARM_BRANCH/$1" 2>/dev/null \
    || { [ -n "${REPO_DIR:-}" ] && cat "$REPO_DIR/$1"; }
}

# Hash of everything that goes into the golden image of the loaded repo.
fingerprint() {
  {
    for f in $FINGERPRINT_FILES .github/workflows/claude.yml; do
      repo_file "$f"
    done
    cat "$LIB_DIR/config.sh" "$LIB_DIR/build-golden.sh" "$LIB_DIR/golden/provision.sh" \
      "$LIB_DIR/repos/$REPO_NAME/repo.conf"
    [ -f "$REPO_PROVISION" ] && cat "$REPO_PROVISION"
  } | shasum -a 256 | cut -d' ' -f1
}
