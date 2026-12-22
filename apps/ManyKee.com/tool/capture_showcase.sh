#!/usr/bin/env bash
# Capture the ManyKee.com showcase screenshots into site/assets/shots/.
#
# usage: capture_showcase.sh [--only desktop|web|phone]...
#
#   desktop  desktop-*.png and desktop-2-*.png from the native Linux build at
#            1152x720, scale 2, run under xvfb-run (capture_showcase_desktop.sh).
#   web      web-*.png from the web build in Chrome at 1152x720, scale 2.
#   phone    phone-*.png and phone-2-*.png from the web build in Chrome at
#            390x844, scale 2, with a touch viewport.
#
# Every platform is captured unless --only names some. Each shot is written in
# light and dark. Run tool/showcase.py site afterwards to update index.html.
#
# Before running
#   - The web dist: tool/build_web.sh (also gives the seeder its wasm module).
#   - For desktop: the native build, from apps/ManyKee:
#       flutter build linux --release
#     and xvfb-run, xdotool and ImageMagick (import, convert).
#   - For web and phone: Google Chrome, python3, and the playwright Node
#     package; point NODE_PATH at a node_modules directory that has it.
#
# Environment
#   SHOWCASE_DISPLAY  X display number for xvfb-run (default 99).
#   SHOWCASE_PORT     port for the local static server (default 8080).
#
# The example vault is rebuilt on every run by tool/make_showcase_vault.mjs
# with invented content. Nothing is fetched from off the machine: the app is
# served from 127.0.0.1 and the native app opens a local file.
set -euo pipefail

site_app_dir=$(cd "$(dirname "$0")/.." && pwd)
repo_root=$(cd "$site_app_dir/../.." && pwd)
dist=$site_app_dir/build/dist
shots=$site_app_dir/site/assets/shots
work=$site_app_dir/build/showcase
vault=$work/Personal.kdbx
password=showcase-demo-passphrase
binary=$repo_root/apps/ManyKee/build/linux/x64/release/bundle/manykee
display=${SHOWCASE_DISPLAY:-99}
port=${SHOWCASE_PORT:-8080}

usage() {
  echo "usage: capture_showcase.sh [--only desktop|web|phone]..." >&2
  exit 2
}

only=()
while [[ $# -gt 0 ]]; do
  case $1 in
    --only)
      [[ $# -ge 2 ]] || usage
      case $2 in desktop|web|phone) only+=("$2") ;; *) usage ;; esac
      shift 2
      ;;
    -h|--help) usage ;;
    *) usage ;;
  esac
done
[[ ${#only[@]} -gt 0 ]] || only=(desktop web phone)
wants() { [[ " ${only[*]} " == *" $1 "* ]]; }

if [[ ! -f "$dist/web/index.html" ]]; then
  echo "no built app in $dist; run tool/build_web.sh first" >&2
  exit 1
fi
if wants desktop && [[ ! -x "$binary" ]]; then
  echo "no native build at $binary; run 'flutter build linux --release' in apps/ManyKee" >&2
  exit 1
fi

mkdir -p "$shots" "$work"
node "$site_app_dir/tool/make_showcase_vault.mjs" "$dist/web/pkg" "$work" "$password"

if wants desktop; then
  xvfb-run -n "$display" -s "-screen 0 2304x1440x24" \
    "$site_app_dir/tool/capture_showcase_desktop.sh" "$binary" "$vault" "$shots" "$password"
fi

browser_targets=()
wants web && browser_targets+=(web)
wants phone && browser_targets+=(phone)
if [[ ${#browser_targets[@]} -gt 0 ]]; then
  python3 -m http.server "$port" --bind 127.0.0.1 --directory "$dist" >/dev/null 2>&1 &
  server=$!
  trap 'kill "$server" 2>/dev/null || true' EXIT
  for _ in $(seq 1 50); do
    curl -fsS -o /dev/null "http://127.0.0.1:$port/web/" 2>/dev/null && break
    sleep 0.1
  done
  node "$site_app_dir/tool/capture_showcase_browser.js" \
    "http://127.0.0.1:$port" "$vault" "$shots" "$password" "${browser_targets[@]}"
fi

echo "shots in $shots; now run: python3 $site_app_dir/tool/showcase.py $site_app_dir/site"
