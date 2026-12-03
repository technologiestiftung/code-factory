#!/usr/bin/env bash
# Starts runner VMs on demand. Every $RUNNER_POLL_SECONDS it asks GitHub for queued jobs of each
# repo (.repos in the config file) whose labels include the repo's runner label. For each queued job without
# a waiting VM, and while fewer than $RUNNER_SLOTS VMs run, it:
#   clones the repo's golden VM -> boots it -> registers a just-in-time runner -> runs one job -> deletes the VM.
# A VM that gets no job within $RUNNER_IDLE_MINUTES is deleted, with its runner registration.
set -euo pipefail

HERE="$(cd "$(dirname "$0")" && pwd)"
source "$HERE/config.sh"
source "$HERE/lib.sh"
export PATH="/opt/homebrew/bin:/usr/local/bin:$PATH"

log() { echo "$(date '+%F %T') [$1] ${*:2}"; }

b64url() { openssl base64 -A | tr '+/' '-_' | tr -d '='; }

gh_api() {
  local token="$1" method="$2" path="$3"; shift 3
  curl -fsS -X "$method" \
    -H "Authorization: Bearer $token" \
    -H "Accept: application/vnd.github+json" \
    -H "X-GitHub-Api-Version: 2022-11-28" \
    "https://api.github.com$path" "$@"
}

# Short-lived installation token for the runner GitHub App (no personal token involved).
app_token() {
  local now header payload unsigned sig jwt installation_id
  now="$(date +%s)"
  header="$(printf '{"alg":"RS256","typ":"JWT"}' | b64url)"
  payload="$(printf '{"iat":%d,"exp":%d,"iss":"%s"}' $((now - 60)) $((now + 540)) "$GITHUB_APP_ID" | b64url)"
  unsigned="$header.$payload"
  # Key goes through a pipe, never to disk.
  sig="$(printf '%s' "$unsigned" | openssl dgst -sha256 \
    -sign <(security find-generic-password -s "$KEYCHAIN_SERVICE" -w | base64 -d) | b64url)"
  jwt="$unsigned.$sig"
  installation_id="$(gh_api "$jwt" GET "/orgs/$ORG/installation" | jq -er .id)"
  gh_api "$jwt" POST "/app/installations/$installation_id/access_tokens" | jq -er .token
}

# Installation tokens live 1 h. The poll loop reuses one for 50 min.
TOKEN="" TOKEN_AT=0
cached_token() {
  if [ -z "$TOKEN" ] || [ $(( $(date +%s) - TOKEN_AT )) -gt 3000 ]; then
    TOKEN="$(app_token)" && TOKEN_AT="$(date +%s)"
  fi
}

# Number of queued jobs in $REPO that ask for $RUNNER_LABEL. Needs the App's "Actions: Read" on the repo.
queued_jobs() {
  local token="$1" count=0 run n
  for run in $(gh_api "$token" GET "/repos/$REPO/actions/runs?status=queued&per_page=100" | jq -r '.workflow_runs[].id'); do
    n="$(gh_api "$token" GET "/repos/$REPO/actions/runs/$run/jobs?filter=latest&per_page=100" \
      | jq --arg l "$RUNNER_LABEL" '[.jobs[] | select(.status == "queued" and (.labels | index($l)))] | length')"
    count=$((count + n))
  done
  echo "$count"
}

# Prints "<runner id> <encoded JIT config>" for a new runner named $1.
jit_config() {
  local name="$1" token labels_json
  token="$(app_token)"
  labels_json="$(jq -cn --arg l "$RUNNER_LABELS" '$l | split(",")')"
  jq -n --arg name "$name" --arg group "$RUNNER_GROUP_ID" --argjson labels "$labels_json" \
    '{name: $name, runner_group_id: ($group | tonumber), labels: $labels, work_folder: "_work"}' \
  | gh_api "$token" POST "/orgs/$ORG/actions/runners/generate-jitconfig" -d @- \
  | jq -er '"\(.runner.id) \(.encoded_jit_config)"'
}

# Runs one VM for one job of the loaded repo. State files ($STATE_DIR/<vm> and <vm>.idle) are
# created by the caller, so the poll loop counts this VM right away.
run_vm() {
  local vm="$1" name="$REPO_NAME"
  local idle_file="$STATE_DIR/$vm.idle" runner_file="$STATE_DIR/$vm.runner"
  log "$name" "cloning $vm from $GOLDEN_VM"
  if tart clone "$GOLDEN_VM" "$vm"; then
    # shellcheck disable=SC2086 # VM_NET_FLAGS holds several flags
    tart run --no-graphics $VM_NET_FLAGS "$vm" >/dev/null 2>&1 &
    local tart_pid=$!

    (
      set -e
      ip="$(tart ip --wait 180 "$vm")"
      # shellcheck disable=SC2086 # SSH_OPTS holds several options
      until ssh $SSH_OPTS -i "$SSH_KEY" "admin@$ip" true 2>/dev/null; do sleep 2; done
      registration="$(jit_config "$vm")"
      read -r runner_id jit <<<"$registration"
      echo "$runner_id" > "$runner_file"
      log "$name" "$vm online at $ip, waiting for a job"
      # No job in time (e.g. it was cancelled or another VM took it): stop the VM, which ends ssh.
      ( sleep $((RUNNER_IDLE_MINUTES * 60))
        [ -f "$idle_file" ] && log "$name" "$vm got no job in ${RUNNER_IDLE_MINUTES} min, stopping" && tart stop "$vm" >/dev/null 2>&1
      ) &
      watchdog=$!
      # JIT config goes through stdin so it never shows up in a process list.
      # shellcheck disable=SC2086,SC2016
      ssh $SSH_OPTS -i "$SSH_KEY" "admin@$ip" \
        'read -r JIT; cd ~/actions-runner && exec ./run.sh --jitconfig "$JIT"' <<<"$jit" \
      | while IFS= read -r line; do
          case "$line" in *"Running job"*) rm -f "$idle_file"; log "$name" "$vm: ${line##*: }" ;; esac
        done
      kill "$watchdog" 2>/dev/null || true
    ) || log "$name" "$vm exited with error"
  else
    log "$name" "clone of $GOLDEN_VM failed"
    sleep 30
  fi

  # A runner that never got a job stays registered: remove it.
  if [ -f "$idle_file" ] && [ -s "$runner_file" ]; then
    gh_api "$(app_token)" DELETE "/orgs/$ORG/actions/runners/$(cat "$runner_file")" >/dev/null 2>&1 \
      || log "$name" "could not remove runner registration of $vm"
  fi
  log "$name" "deleting $vm"
  tart stop "$vm" >/dev/null 2>&1 || true
  [ -n "${tart_pid:-}" ] && { wait "$tart_pid" 2>/dev/null || true; }
  tart delete "$vm" >/dev/null 2>&1 || true
  rm -f "$STATE_DIR/$vm" "$idle_file" "$runner_file"
}

# Remove VMs and state left over from a crash.
mkdir -p "$STATE_DIR"
rm -f "$STATE_DIR"/*
REPOS="$(repo_names)"
for name in $REPOS; do
  tart list --format json | jq -r --arg p "$name-runner-" '.[] | select(.Source=="local") | .Name | select(startswith($p))' \
    | while read -r vm; do
        tart stop "$vm" >/dev/null 2>&1 || true
        tart delete "$vm" >/dev/null 2>&1 || true
      done
done

trap 'kill 0' EXIT INT TERM
log main "serving $(tr '\n' ' ' <<<"$REPOS")with up to $RUNNER_SLOTS VMs"
while true; do
  if ! cached_token; then log main "could not get an App token"; sleep "$RUNNER_POLL_SECONDS"; continue; fi
  for name in $REPOS; do
    load_repo "$name" || continue
    tart get "$GOLDEN_VM" >/dev/null 2>&1 || { log "$name" "no golden image, run ./build-golden.sh $name"; continue; }
    running="$(find "$STATE_DIR" -type f ! -name '*.*' | wc -l | tr -d ' ')"
    [ "$running" -lt "$RUNNER_SLOTS" ] || break
    queued="$(queued_jobs "$TOKEN")" || { log "$name" "could not list queued jobs"; continue; }
    waiting="$(grep -lx "$name" "$STATE_DIR"/* 2>/dev/null | while read -r f; do [ -f "$f.idle" ] && echo; done | wc -l | tr -d ' ')"
    need=$((queued - waiting))
    while [ "$need" -gt 0 ] && [ "$running" -lt "$RUNNER_SLOTS" ]; do
      vm="$name-runner-$(date +%s)-$RANDOM"
      echo "$name" > "$STATE_DIR/$vm"
      touch "$STATE_DIR/$vm.idle"
      run_vm "$vm" &
      need=$((need - 1)); running=$((running + 1))
    done
  done
  sleep "$RUNNER_POLL_SECONDS"
done
