#!/usr/bin/env bash
# BärGPT setup inside the golden VM. Run by golden/provision.sh in the warm checkout ($WARM_DIR),
# after Docker and Node are installed. Versions come from the checkout of WARM_BRANCH.
set -euxo pipefail

PLAYWRIGHT_VERSION="$(jq -r '.overrides["playwright-core"]' package.json)"
SUPABASE_VERSION="$(awk '$1=="supabase-cli"{print $2}' .tool-versions)"
for v in PLAYWRIGHT_VERSION SUPABASE_VERSION; do
  [[ "${!v}" =~ ^[0-9]+(\.[0-9]+){1,3}$ ]] || { echo "Unexpected $v: '${!v}'"; exit 1; }
done

# Supabase CLI
curl -fsSL "https://github.com/supabase/cli/releases/download/v$SUPABASE_VERSION/supabase_linux_arm64.tar.gz" \
  | sudo tar -xz -C /usr/local/bin supabase

# Playwright system deps + browsers (shared path, reused by every job)
export PLAYWRIGHT_BROWSERS_PATH=/opt/ms-playwright
sudo mkdir -p "$PLAYWRIGHT_BROWSERS_PATH" && sudo chown admin:admin "$PLAYWRIGHT_BROWSERS_PATH"
sudo env PATH="$PATH" npx -y "playwright@$PLAYWRIGHT_VERSION" install-deps
npx -y "playwright@$PLAYWRIGHT_VERSION" install chromium firefox webkit
echo "PLAYWRIGHT_BROWSERS_PATH=$PLAYWRIGHT_BROWSERS_PATH" >> ~/.runner-env

# Installed node_modules (the warm-node-modules action moves them into the job if the lockfile
# matches), npm cache and Supabase Docker images.
npm ci --no-audit --no-fund
(cd apps/backend \
  && sudo env PATH="$PATH" SUPABASE_INTERNAL_IMAGE_REGISTRY=ghcr.io supabase start \
       --exclude studio,realtime,imgproxy,edge-runtime,supavisor,postgres-meta \
  && sudo env PATH="$PATH" supabase stop --no-backup)
