# KStudio: control one runner that lives in a kbox MicroVM.
# KStudio prepends these variables:
#   OR_ACTION     start | stop | restart | logs | remove | update
#   OR_CONTAINER  the box, e.g. kstudio-beelink-01
#   OR_TOKEN      remove token (remove only; empty skips deregistration)
#   OR_DELETE     1 to delete the runner's volume after removing
#   OR_VERSION    runner release to update to (update only)
#   OR_SHA256     each package's SHA-256 (update only)
#   OR_IMAGE      runner image used by the throwaway box that deregisters it
#
# kbox inspect only emits JSON and has no `inspect -f` / docker-style labels,
# so the volume is derived from the box name: install_kbox.sh names both
# `kstudio-<runner>`. No Docker daemon is involved.

set -u
say() { printf '%s\n' "$*"; }
fail() { printf 'error: %s\n' "$*" >&2; exit 1; }

PATH="$PATH:/usr/local/bin:/opt/homebrew/bin:$HOME/.kbox/bin"
[ -n "${KBOX_BIN:-}" ] && PATH="$(dirname "$KBOX_BIN"):$PATH"
export PATH
command -v kbox >/dev/null 2>&1 || fail "kbox isn't installed on this machine."

c=$OR_CONTAINER
[ -n "$c" ] || fail "No box given."
kbox ps -a --format '{{.Names}}' 2>/dev/null | grep -qx "$c" \
  || fail "There's no box called $c on this machine."
vol=$c

running() { kbox ps --format '{{.Names}}' 2>/dev/null | grep -qx "$c"; }

case "$OR_ACTION" in
  start)
    if running; then
      say "Already running."
    else
      say "Starting ${c}…"
      kbox start "$c" >/dev/null || fail "kbox start $c failed."
      say "Started."
    fi
    ;;
  stop)
    if running; then
      say "Stopping ${c}…"
      kbox stop "$c" >/dev/null || fail "kbox stop $c failed."
      say "Stopped."
    else
      say "Not running."
    fi
    ;;
  restart)
    say "Restarting ${c}…"
    kbox restart "$c" >/dev/null || fail "kbox restart $c failed."
    say "Restarted."
    ;;
  logs)
    say "==> kbox logs $c (last 200 lines)"
    kbox logs --tail 200 "$c" 2>&1
    ;;
  update)
    # Docker's in-place update downloads a new runner package into the volume.
    # kbox volumes can't be mounted into a second, stopped MicroVM here, so
    # don't pretend this works: remove + reinstall is the supported path.
    fail "Updating a kbox runner in place isn't supported yet. Remove it and install it again with --mode kbox (the registration token and runner name are unchanged)."
    ;;
  remove)
    if running; then
      say "Stopping ${c}…"
      kbox stop "$c" >/dev/null 2>&1
    fi
    if [ -n "$OR_TOKEN" ]; then
      # config.sh remove only needs the registration stored in the volume, so
      # a throwaway box of the official runner image can do it with the box
      # itself stopped. The token reaches it through stdin, never argv.
      say "Removing the runner from GitHub…"
      printf '%s' "$OR_TOKEN" | kbox run --rm -i \
        -e ACTIONS_RUNNER_PRINT_LOG_TO_STDOUT=0 -v "$vol:/home/runner" \
        --entrypoint bash "$OR_IMAGE" -- -c \
        'export ACTIONS_RUNNER_INPUT_TOKEN="$(cat)"; exec ./config.sh remove' \
        || fail "config.sh remove failed; the box was left stopped."
    else
      say "warning: no removal token, so the runner stays registered on GitHub."
    fi
    kbox rm -f "$c" >/dev/null || fail "kbox rm $c failed."
    say "Removed box $c"
    if [ "$OR_DELETE" = 1 ]; then
      kbox volume rm "$vol" >/dev/null && say "Deleted volume $vol"
    fi
    say "✓ Removed"
    ;;
  *)
    fail "Unknown action: $OR_ACTION"
    ;;
esac
