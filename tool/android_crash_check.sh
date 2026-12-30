#!/usr/bin/env bash
# Crashes the debug app on the connected emulator in three ways and checks the
# report the next start finds. Run by .github/workflows/ci.yml.
set -euo pipefail
export PATH="$ANDROID_HOME/platform-tools:$PATH"
app=de.streborn.app
file=files/crash/pending.txt

start() { adb shell am start -W -n "$app/.MainActivity" > /dev/null; sleep 6; }
report() { adb shell run-as "$app" cat "$file" 2>/dev/null || true; }
gone() { for _ in $(seq 40); do adb shell pidof "$app" > /dev/null || return 0; sleep 1; done; return 1; }
want() { grep -qE "$1" <<< "$text" || { echo "::error::$kind: no line like $1"; exit 1; }; }

# Without its dialogs Android closes an app that hangs by itself, the way
# "Close app" does.
adb shell settings put global hide_error_dialogs 1
adb install -r build/app/outputs/flutter-apk/app-debug.apk
start
[ -z "$(report)" ] || { echo "::error::a report without a crash"; exit 1; }

for kind in kotlin native hung; do
  case $kind in
    kotlin) adb shell am crash "$app" ;;
    native)
      # The debug app sends itself the signal, see MainActivity.
      adb shell am force-stop "$app"
      adb shell am start -W -n "$app/.MainActivity" --ez testSegv true > /dev/null || true
      sleep 4
      ;;
    hung)
      # The debug app sleeps on its main thread; a key press then finds it so.
      adb shell am force-stop "$app"
      adb shell am start -W -n "$app/.MainActivity" --ez testHang true > /dev/null || true
      sleep 4
      for _ in 1 2 3; do adb shell input keyevent KEYCODE_TAB & sleep 3; done
      ;;
  esac
  gone
  sleep 3
  start
  text=$(report)
  echo "== $kind"
  echo "$text"
  want '^app: [0-9.]+ \([0-9]+\)$'
  want '^stack:$'
  case $kind in
    kotlin) want 'CrashedByAdbException|RemoteServiceException'; adb exec-out screencap -p > crash-notice.png ;;
    native) want '^signal: SIGSEGV'; want '^lib[a-z]+\.so \+0x'; want '^lib[a-z]+\.so [0-9a-f]{16,}$' ;;
    hung) want '^not responding: '; want 'MainActivity' ;;
  esac
  adb shell run-as "$app" rm "$file"
done
