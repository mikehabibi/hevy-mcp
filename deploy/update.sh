#!/usr/bin/env bash
# Deploys new commits from mikehabibi/hevy-mcp (main) to the mcp LXC.
# Run every 5 minutes by hevy-mcp-update.timer; safe to run by hand.
#   bash deploy/update.sh           rebuild only if main moved since the last successful deploy
#   bash deploy/update.sh --force   rebuild now
# If a build fails, the running container is left alone and the next run tries again.
set -euo pipefail

main() {
  local repo compose state before after deployed
  repo="$(cd "$(dirname "$0")/.." && pwd)"   # /opt/mcp/hevy-mcp
  compose="$(dirname "$repo")"              # /opt/mcp
  state="$repo/.git/deployed-sha"

  # One deploy at a time (the timer and a manual run can't overlap).
  exec 9>"$repo/.git/deploy.lock"
  flock -n 9 || { echo "update: another deploy is running"; exit 0; }

  cd "$repo"
  before="$(git rev-parse HEAD)"
  git fetch -q origin main
  if ! git merge --ff-only -q origin/main; then
    echo "update: can't fast-forward $repo (local edits?). Fix with: git -C $repo status"
    exit 1
  fi
  after="$(git rev-parse HEAD)"
  deployed="$(cat "$state" 2>/dev/null || true)"

  if [[ "$after" == "$deployed" && "${1:-}" != "--force" ]]; then
    exit 0
  fi

  echo "update: deploying ${after:0:7} (was ${deployed:0:7})"
  cd "$compose"
  docker compose up -d --build hevy-server
  echo "$after" > "$state"
  docker image prune -f >/dev/null
  echo "update: done"
}

# Wrapped in main so a git pull that changes this file can't affect the run in progress.
main "$@"
