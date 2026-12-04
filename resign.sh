#!/bin/bash
# Re-signs FactoryBar on the iPhone and the watch before the free Apple ID's 7 days run out: rebuilds with fresh
# provisioning profiles and installs on both. The 7 days run from the profile's creation, not the install, and Xcode
# reuses a cached profile while it is valid, so the cached ones go aside before the build. Meant to run often (a
# Shortcuts automation, daily or more): it does nothing while the installed build has 3 days or more left, nor while
# either device is out of reach — it tries next time. With under a day left it warns. --now re-signs at once.
#
# Devices: RESIGN_IPHONE / RESIGN_WATCH (UDIDs), else the first physical iPhone and Apple Watch Xcode knows.
set -uo pipefail

export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
export PATH=/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin

HERE="$(cd "$(dirname "$0")" && pwd)"
STATE="$HOME/Library/Application Support/FactoryBar"
LOG="$HOME/Library/Logs/FactoryBar-resign.log"
APP="$HERE/build/Build/Products/Debug-iphoneos/FactoryBar.app"
PROFILES="$HOME/Library/Developer/Xcode/UserData/Provisioning Profiles"
# The app's bundle ids start with BUNDLE_PREFIX: Local.xcconfig's, else Signing.xcconfig's default.
PREFIX=$(sed -n 's/^[[:space:]]*BUNDLE_PREFIX[[:space:]]*=[[:space:]]*\([^[:space:]]*\).*/\1/p' \
    "$HERE/Local.xcconfig" "$HERE/Signing.xcconfig" 2>/dev/null | head -n 1)
PREFIX=${PREFIX:-dev.darkfactory}
DUE_DAYS=3
WARN_DAYS=1
mkdir -p "$STATE" "$(dirname "$LOG")"

log() { echo "$(date '+%F %T') $*" >> "$LOG"; }
notify() {
    log "$1"
    echo "$1"
    osascript -e "display notification \"$1\" with title \"FactoryBar\"" >/dev/null 2>&1 || true
}

# One run at a time: an automation may fire while a build is still going.
LOCK="$STATE/resign.lock"
mkdir "$LOCK" 2>/dev/null || { echo "Already running"; exit 0; }
trap 'rmdir "$LOCK"' EXIT

expires() {  # epoch seconds when a profile file ends; 0 when unreadable
    local at
    at=$(security cms -D -i "$1" 2>/dev/null | plutil -extract ExpirationDate raw - 2>/dev/null) || { echo 0; return; }
    date -j -u -f '%Y-%m-%dT%H:%M:%SZ' "$at" +%s 2>/dev/null || echo 0
}
built_expiry() {  # the earliest end among the last build's apps and extensions; 0 without a build
    local p at least=0
    for p in "$APP/embedded.mobileprovision" "$APP"/PlugIns/*/embedded.mobileprovision \
             "$APP/Watch/FactoryBar.app/embedded.mobileprovision" \
             "$APP"/Watch/FactoryBar.app/PlugIns/*/embedded.mobileprovision; do
        at=$(expires "$p")
        (( least == 0 || at < least )) && least=$at
    done
    echo "$least"
}

now=$(date +%s)
was=$(built_expiry)
if (( was == 0 )); then
    left=0
    what="no build here yet"
else
    left=$(( (was - now) / 86400 ))
    what="$left days left"
fi
if [[ "${1:-}" != "--now" ]] && (( left >= DUE_DAYS )); then
    echo "Signed for $left more days; nothing to do"
    exit 0
fi

device() {  # the first physical device of a type (iPhone, appleWatch) in Xcode's list
    local json
    json=$(mktemp)
    xcrun devicectl list devices --json-output "$json" >/dev/null 2>&1
    /usr/bin/python3 -I -c '
import json, sys
for d in json.load(open(sys.argv[1]))["result"]["devices"]:
    hw = d["hardwareProperties"]
    if hw.get("reality") == "physical" and hw.get("deviceType") == sys.argv[2]:
        print(hw["udid"]); break
' "$json" "$1"
    rm -f "$json"
}
# Reachable = a live connection: listing the device's apps really connects to it. Neither `devicectl device info
# details` nor `xcodebuild -showdestinations` does; both report a watch from the cached pairing ("available
# (paired)") while xcodebuild then times out on it.
reachable() { xcrun devicectl device info apps --device "$1" >/dev/null 2>&1; }

cd "$HERE" || exit 1
if ! xcodegen generate --quiet >> "$LOG" 2>&1; then
    notify "Re-signing failed: xcodegen; details in ~/Library/Logs/FactoryBar-resign.log"
    exit 1
fi
IPHONE="${RESIGN_IPHONE:-$(device iPhone)}"
WATCH="${RESIGN_WATCH:-$(device appleWatch)}"
missing=()
[[ -n "$IPHONE" ]] && reachable "$IPHONE" || missing+=("iPhone")
[[ -n "$WATCH" ]] && reachable "$WATCH" || missing+=("watch")
if (( ${#missing[@]} )); then
    who="${missing[*]}"
    if (( was != 0 && left < WARN_DAYS )); then  # no build yet: no deadline to warn about
        notify "The signature ends within a day and the ${who// / and } is out of reach: connect it to the Mac."
    else
        log "Due, but the ${who// / and } is out of reach; next time"
        echo "Out of reach: $who"
    fi
    exit 0
fi

log "Re-signing ($what)"
# Xcode makes new profiles only when it finds none: move ours aside (kept, not deleted).
aside="$STATE/old-profiles/$(date +%F-%H%M)"
mkdir -p "$aside"
for p in "$PROFILES"/*; do
    [[ -f "$p" ]] || continue
    security cms -D -i "$p" 2>/dev/null | plutil -extract Entitlements.application-identifier raw - 2>/dev/null |
        grep -qF ".$PREFIX.FactoryBarIOS" && mv "$p" "$aside/"
done
# The watch scheme first, for the watch itself: only that puts the watch in the watch app's and the complication's
# profiles; the iPhone build then reuses them.
if ! { xcodebuild -project FactoryBar.xcodeproj -scheme FactoryBarWatch -configuration Debug \
           -destination "id=$WATCH" -derivedDataPath build/watch -allowProvisioningUpdates \
           -allowProvisioningDeviceRegistration build &&
       xcodebuild -project FactoryBar.xcodeproj -scheme FactoryBarIOS -configuration Debug \
           -destination "id=$IPHONE" -derivedDataPath build -allowProvisioningUpdates build; } >> "$LOG" 2>&1; then
    # Back as they were: the installed build keeps running, and the next try starts from the same place.
    for p in "$aside"/*; do [[ -f "$p" ]] && mv -n "$p" "$PROFILES/"; done
    notify "Re-signing failed at the build; the old profiles are back; details in ~/Library/Logs/FactoryBar-resign.log"
    exit 1
fi

fresh=$(( ($(built_expiry) - now) / 86400 ))
if (( fresh < 6 )); then
    notify "The new build's profile ends in $fresh days, not 7; see ~/Library/Logs/FactoryBar-resign.log"
    exit 1
fi

# The watch can drop the first connection while it wakes up: one more try.
install() { xcrun devicectl device install app --device "$1" "$2" >> "$LOG" 2>&1 ||
            { sleep 20; xcrun devicectl device install app --device "$1" "$2" >> "$LOG" 2>&1; }; }
if ! install "$IPHONE" "$APP"; then
    notify "Re-signing failed installing on the iPhone; next time"
    exit 1
fi
if ! install "$WATCH" "$APP/Watch/FactoryBar.app"; then
    notify "Re-signed on the iPhone, but the watch install failed; next time"
    exit 1
fi

notify "FactoryBar re-signed on the iPhone and the watch until $(date -r "$(built_expiry)" '+%-d %b %H:%M')"
