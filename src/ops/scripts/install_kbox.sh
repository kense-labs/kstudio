# KStudio: install GitHub Actions runners as kbox MicroVMs (macOS / Linux).
# KStudio prepends these variables:
#   OR_IMAGE           runner image, e.g. ghcr.io/actions/actions-runner:2.329.0
#   OR_IMAGE_FALLBACK  image to try when OR_IMAGE can't be pulled (may be empty)
#   OR_URL             https://github.com/<org> or https://github.com/<owner>/<repo>
#   OR_SCOPE           the org or owner/repo (stored as a box label)
#   OR_TOKEN           registration token (short-lived)
#   OR_NAMES           runner names, space separated
#   OR_LABELS          labels, comma separated (may be empty)
#   OR_GROUP           runner group (may be empty)
#   OR_STUB            tests only: 1 skips GitHub registration and writes a stand-in .runner
#
# Each runner gets a named volume mounted at /home/runner, a one-off box that
# registers it, and a long-running box `kstudio-<name>` that runs run.sh.
# kbox has no Docker daemon and no docker.sock; workflows using `container:`
# or `services:` cannot run on these runners. The token reaches config.sh only
# through stdin of a throwaway box: never argv, never `kbox inspect`.

set -u
say() { printf '%s\n' "$*"; }
fail() { printf 'error: %s\n' "$*" >&2; exit 1; }

# An `ssh "sh -s"` session doesn't get the interactive PATH: kbox installs
# itself into ~/.kbox/bin. KBOX_BIN wins when the operator put it elsewhere.
PATH="$PATH:/usr/local/bin:/opt/homebrew/bin:$HOME/.kbox/bin"
[ -n "${KBOX_BIN:-}" ] && PATH="$(dirname "$KBOX_BIN"):$PATH"
export PATH
command -v kbox >/dev/null 2>&1 || fail "kbox isn't installed on this machine (expected ~/.kbox/bin/kbox)."
kbox version >/dev/null 2>&1 </dev/null || fail "kbox is installed but can't run for $(id -un)."

for name in $OR_NAMES; do
  if kbox ps -a --format '{{.Names}}' 2>/dev/null | grep -qx "kstudio-$name"; then
    fail "A box called kstudio-$name already exists. Remove it first or pick another name."
  fi
done

# Shows the useful lines of `kbox pull` and reports whether the image is here.
pull() {
  kbox pull "$1" 2>&1 | while IFS= read -r line; do
    case "$line" in
      *"Pulling from"* | Digest:* | Status:* | *"Pull complete"* | *"Error"* | *"error"* | *"denied"* | *"not found"*) say "$line" ;;
    esac
  done
  kbox image-inspect "$1" >/dev/null 2>&1
}

image=$OR_IMAGE
if kbox image-inspect "$image" >/dev/null 2>&1; then
  say "Using $image (already on this machine)"
else
  say "Pulling $image (about 2 GB the first time)…"
  if ! pull "$image"; then
    if [ -n "$OR_IMAGE_FALLBACK" ] && [ "$OR_IMAGE_FALLBACK" != "$image" ]; then
      say "warning: couldn't pull $image; trying $OR_IMAGE_FALLBACK"
      image=$OR_IMAGE_FALLBACK
      pull "$image" || fail "Couldn't pull $image."
    else
      fail "Couldn't pull $image."
    fi
  fi
fi

for name in $OR_NAMES; do
  c="kstudio-$name"
  vol="kstudio-$name"
  say "Setting up $name (box $c, volume $vol)"
  kbox volume create -l "kstudio.runner=$name" "$vol" >/dev/null || fail "Couldn't create the volume $vol."

  if [ "$OR_STUB" = 1 ]; then
    # Tests only: write a .runner like config.sh would, without talking to GitHub.
    kbox run --rm -v "$vol:/home/runner" --entrypoint bash "$image" -- -c \
      'printf "{\"agentName\":\"%s\",\"gitHubUrl\":\"%s\"}" "$1" "$2" > /home/runner/.runner' \
      kstudio "$name" "$OR_URL" || fail "Couldn't prepare $vol."
    say "√ Runner successfully added ($name, stubbed)"
  else
    set -- --unattended --url "$OR_URL" --name "$name" --work _work --replace
    [ -n "$OR_LABELS" ] && set -- "$@" --labels "$OR_LABELS"
    [ -n "$OR_GROUP" ] && set -- "$@" --runnergroup "$OR_GROUP"
    # kbox separates its own flags from the box command with `--`.
    # The token travels on stdin into the throwaway box's environment.
    if ! printf '%s' "$OR_TOKEN" | kbox run --rm -i \
      -e ACTIONS_RUNNER_PRINT_LOG_TO_STDOUT=0 -v "$vol:/home/runner" \
      --entrypoint bash "$image" -- -c \
      'export ACTIONS_RUNNER_INPUT_TOKEN="$(cat)"; exec ./config.sh "$@"' kstudio "$@"; then
      kbox volume rm "$vol" >/dev/null 2>&1
      fail "config.sh failed for $name; nothing was left behind."
    fi
  fi

  set -- -d --name "$c" --hostname "$name" --restart unless-stopped \
    -l "kstudio.runner=$name" -l "kstudio.scope=$OR_SCOPE" -l "kstudio.volume=$vol" \
    -v "$vol:/home/runner" --entrypoint /home/runner/run.sh
  if [ "$OR_STUB" = 1 ]; then
    # Tests only: a process named like the runner's listener, so checks see it.
    set -- "$@" --entrypoint bash
    # shellcheck disable=SC2086
    kbox run "$@" "$image" -- -c 'trap "exit 0" TERM INT; (exec -a /home/runner/bin/Runner.Listener sleep infinity) & wait' \
      >/dev/null || fail "Couldn't start the $c box."
  else
    # shellcheck disable=SC2086
    kbox run "$@" "$image" >/dev/null || fail "Couldn't start the $c box."
  fi

  # A MicroVM takes longer than a container to boot; a box that exits right
  # away (bad credentials, missing libraries) would otherwise restart forever.
  sleep 10
  if ! kbox ps --format '{{.Names}}' 2>/dev/null | grep -qx "$c"; then
    say "The $c box isn't staying up. Its last output:"
    kbox logs --tail 20 "$c" 2>&1
    fail "$name didn't start. Remove it with: kbox rm -f $c && kbox volume rm $vol"
  fi
  say "✓ $name is installed"
done
