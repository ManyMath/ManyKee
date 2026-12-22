#!/usr/bin/env bash
# Capture the desktop screenshots for the ManyKee.com showcase from the native
# Linux build. tool/capture_showcase.sh runs this inside xvfb-run with a
# 2304x1440 screen; it is not meant to be run on a real display. The app runs
# with GDK_SCALE=2, so the window is 1152x720 logical pixels drawn at scale 2
# and the shots are 2304x1440.
#
# usage: capture_showcase_desktop.sh <manykee-binary> <vault.kdbx> <out-dir> <master-password>
#
# Shots, light and dark, written to <out-dir>:
#   desktop-*.png    the Home Router entry in the Personal group, with its
#                    custom fields.
#   desktop-2-*.png  the Tax Portal entry in the Banking group, with its
#                    expiry date and attachments.
#
# Nothing is edited, so the vault is never saved.
#
# The app runs with HOME and XDG_DATA_HOME in apps/ManyKee.com/build/showcase,
# where its settings are seeded with the theme and with the vault as a recent
# file. It is driven with xdotool at fixed points of the 1152x720 logical
# window (doubled for the screen), so a layout change in the app may need the
# points below updated. Every step waits
# for the screen to stop changing before the next one.
set -euo pipefail

if [[ $# -ne 4 ]]; then
  echo "usage: capture_showcase_desktop.sh <manykee-binary> <vault.kdbx> <out-dir> <master-password>" >&2
  exit 2
fi
binary=$1
vault=$(realpath "$2")
out_dir=$3
password=$4
if [[ -z "${DISPLAY:-}" ]]; then
  echo "no DISPLAY; run this through tool/capture_showcase.sh" >&2
  exit 2
fi
for tool in xdotool import convert python3; do
  command -v "$tool" >/dev/null || { echo "$tool is required" >&2; exit 2; }
done

site_app_dir=$(cd "$(dirname "$0")/.." && pwd)
profile=$site_app_dir/build/showcase/desktop-profile
mkdir -p "$out_dir" "$profile/home"

frame() { import -window root png:- | md5sum | cut -d' ' -f1; }

# Wait until two frames 0.4 s apart are identical. A blinking text cursor can
# keep that from happening, so give up quietly after a few seconds.
settle() {
  local previous current
  previous=$(frame)
  for _ in $(seq 1 15); do
    sleep 0.4
    current=$(frame)
    [[ "$current" == "$previous" ]] && return 0
    previous=$current
  done
}

# Wait until the screen differs from frame $1.
changed_from() {
  for _ in $(seq 1 100); do
    [[ "$(frame)" != "$1" ]] && return 0
    sleep 0.3
  done
  echo "the screen did not change" >&2
  return 1
}

scale=2
# Click logical point x y.
click() { xdotool mousemove $(($1 * scale)) $(($2 * scale)) click 1; sleep 0.3; settle; }
# Type text into the focused field and let the app take every key before
# anything else happens.
typ() { xdotool type --delay 40 "$1"; sleep 0.5; settle; }
# Bottom right of the details pane, where nothing reacts to hover.
rest_pointer() { xdotool mousemove $((1145 * scale)) $((715 * scale)); settle; }

capture() {
  local theme=$1 wid unlock_screen prefs
  # shared_preferences on Linux keeps its keys with a "flutter." prefix.
  prefs=$(python3 -c '
import json, os, sys
vault, theme = sys.argv[1:]
recent = [{"path": vault, "label": os.path.basename(vault),
           "lastOpened": "2026-12-01T09:00:00.000"}]
print(json.dumps({
    "flutter.manykee.recentDatabases": json.dumps(recent),
    "flutter.manykee.settings.themeMode": theme,
    "flutter.manykee.settings.autoLockMinutes": 0,
    "flutter.manykee.settings.lockOnBackground": False,
}))' "$vault" "$theme")
  for dir in com.manykee.manykee manykee; do
    mkdir -p "$profile/data/$dir"
    printf '%s\n' "$prefs" > "$profile/data/$dir/shared_preferences.json"
  done

  GDK_SCALE=$scale HOME=$profile/home XDG_DATA_HOME=$profile/data "$binary" >"$profile/app.log" 2>&1 &
  app=$!
  wid=$(xdotool search --sync --onlyvisible --pid "$app" | head -1)
  xdotool windowmove "$wid" 0 0 windowsize "$wid" $((1152 * scale)) $((720 * scale))
  # Wait for Flutter's first real frame, then for it to finish drawing.
  for _ in $(seq 1 100); do
    [[ $(import -window root png:- | convert png:- -format '%k' info:) -gt 50 ]] && break
    sleep 0.3
  done
  settle

  # Unlock page: the recent vault, then the master password.
  click 575 310
  click 575 562
  typ "$password"
  unlock_screen=$(frame)
  xdotool key Return
  changed_from "$unlock_screen"
  settle

  # Personal is selected on unlock; open Home Router.
  click 430 507
  rest_pointer
  import -window root "$out_dir/desktop-$theme.png"
  echo "captured $out_dir/desktop-$theme.png"

  # Banking, then Tax Portal, which has notes, an expiry date and two
  # attachments.
  click 69 314
  click 430 383
  rest_pointer
  import -window root "$out_dir/desktop-2-$theme.png"
  echo "captured $out_dir/desktop-2-$theme.png"
  kill "$app"
  wait "$app" 2>/dev/null || true
  app=
}

app=
trap '[[ -n "$app" ]] && kill "$app" 2>/dev/null; true' EXIT

capture light
capture dark
