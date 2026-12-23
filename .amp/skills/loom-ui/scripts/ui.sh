#!/usr/bin/env bash
# Reloads and inspects the web app the orb already runs. See ../SKILL.md.
set -euo pipefail

usage() {
  cat <<'USAGE'
ui.sh reload
    Hot reloads the open page, keeping its state, and exits 1 if the edit
    didn't compile or load. Restarts the service when only that can help,
    which closes the page.
ui.sh open [--width 390] [--height 860] [--text 1] [--light]
    Opens the offline preview's inbox from scratch, at a text size.
ui.sh shot FILE.png
    Saves a 2x screenshot, and exits 1 after listing the errors the page
    logged since the last open, reload or shot.
USAGE
}
die() {
  echo "ui.sh: $*" >&2
  exit 1
}

browser() { agent-browser --session loom "$@"; }
pid_file=/tmp/loom-web.pid

# The app's port, from the command line of the flutter run that wrote the pid
# file. Fails while the service builds: the file is missing or a dead run's.
port() {
  [[ -s $pid_file ]] || return 1
  tr '\0' '\n' 2>/dev/null <"/proc/$(<$pid_file)/cmdline" |
    grep -A1 -x -e --web-port | tail -1 | grep .
}

wait_for_service() {
  port >/dev/null 2>&1 && return
  echo "Waiting for the web service to build: 40 s, or 2 min after a Rust change"
  for _ in {1..180}; do
    sleep 1
    port >/dev/null 2>&1 && return
  done
  die "the web service isn't up. Run: amp orb service logs web"
}

# The service's output since $1, a time in seconds.
service_log() { sudo -n journalctl -u amp-svc-web --since "@$1" -o cat; }

restart_service() {
  echo "Restarting the web service, about 40 s: $1"
  browser close >/dev/null 2>&1 || true
  amp orb service restart web >/dev/null
  wait_for_service
  echo "Restarted with the current code. The page is closed; run: ui.sh open"
}

reload() {
  local since log
  wait_for_service
  browser console --clear >/dev/null 2>&1 || true
  since=$(date +%s.%N)
  kill -USR1 "$(cat $pid_file)"
  # flutter run prints this line with a duration once it is done, whether or
  # not it worked.
  for _ in {1..240}; do
    log=$(service_log "$since")
    grep -Eq '^Performing hot [a-z]+\.\.\. +[0-9]' <<<"$log" && break
    sleep .25
  done
  sleep .3
  log=$(service_log "$since")
  case "$log" in
    *"Could not find summary for library"*)
      restart_service "an earlier compile error broke hot reload" ;;
    *": Error: "*)
      grep -A3 ': Error: ' <<<"$log" >&2
      die "it doesn't compile, so the page runs the old code. Fix it and reload again" ;;
    *"Reloaded application"*)
      echo "The page runs the current code" ;;
    *"No client connected"*)
      echo "Compiled, but no page is open. Run: ui.sh open" ;;
    *"timed out - received"*)
      die "a page of the app didn't answer, perhaps one open in another browser. Run: ui.sh open" ;;
    *)
      echo "$log" >&2
      die "the reload didn't finish" ;;
  esac
}

open_preview() {
  local width=390 height=860 text=1 night=true url
  while (($#)); do
    case "$1" in
      --width) width=$2 && shift ;;
      --height) height=$2 && shift ;;
      --text) text=$2 && shift ;;
      --light) night=false ;;
      *) die "unknown option $1" ;;
    esac
    shift
  done
  wait_for_service
  url="http://localhost:$(port)"
  # A page left behind stays registered with flutter run, which then waits for
  # it on every reload and times out.
  browser close >/dev/null 2>&1 || true
  # A page from the same origin that doesn't start the app, to set the theme.
  # Opening fails while the closed session is still shutting down.
  for _ in {1..6}; do
    browser open "$url/manifest.json" >/dev/null 2>&1 && break
    sleep .5
  done
  [[ $(browser get url) == "$url"/* ]] || die "the browser didn't open $url"
  browser set viewport "$width" "$height" 2 >/dev/null
  browser eval "localStorage.setItem('flutter.preferences.night', '$night')" >/dev/null
  browser console --clear >/dev/null
  browser open "$url" >/dev/null
  # Flutter draws to a canvas; its accessibility tree gives the page elements
  # to find and click.
  browser wait flt-semantics-placeholder >/dev/null
  browser eval "document.querySelector('flt-semantics-placeholder').click()" >/dev/null
  browser wait --text "Explore offline preview" >/dev/null
  browser find text "Explore offline preview" click >/dev/null
  browser mouse move 0 0 >/dev/null
  # Flutter reads the browser's font size as the device's text size.
  browser eval "document.documentElement.style.fontSize = 'calc(16px * $text)'" >/dev/null
  sleep 3
  echo "Opened the offline preview, ${width}x$height at ${text}x text"
}

shot() {
  local file=${1-} errors
  [[ -n $file ]] || die "shot needs a file name"
  [[ $(browser get url) == http://localhost:* ]] || die "no page is open. Run: ui.sh open"
  browser screenshot "$(realpath -m "$file")" >/dev/null
  echo "Saved $file"
  errors=$(browser console | grep -F '[error]' | sort | uniq -c | head -40 || true)
  browser console --clear >/dev/null
  [[ -z $errors ]] || {
    echo "The page logged errors:"
    echo "$errors"
    exit 1
  }
}

command=${1-}
shift || true
case "$command" in
  reload) reload ;;
  open) open_preview "$@" ;;
  shot) shot "$@" ;;
  -h | --help) usage ;;
  *) usage >&2 && exit 2 ;;
esac
