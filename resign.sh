#!/bin/bash
# Re-signs FactoryBar on the iPhone and the watch before the free Apple ID's 7 days run out: rebuilds with fresh
# provisioning profiles and installs on both. The 7 days run from the profile's creation, not the install, and Xcode
# reuses a cached profile while it is valid, so the cached ones go aside before the build. Meant to run often (a
# Shortcuts automation, daily or more). Each device is counted apart: one whose build has 3 days or more left is left
# alone, and one out of reach is tried next time without holding up the other (the iPhone is re-signed while the watch
# is off; the watch gets its build once it answers). With under a day left on a device out of reach it warns.
# --now re-signs at once whatever is reachable.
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
# Each device keeps its own clock: the end of the signature of the build last installed on it, in $STATE/signed-<udid>.
# A device without that file (the first run of this version) is taken to carry the last build: seeded before any build.
installed_end() { cat "$STATE/signed-$1" 2>/dev/null || echo 0; }
installed() { echo "$2" > "$STATE/signed-$1"; }
days() { echo $(( ($1 - now) / 86400 )); }
# The watch app's profile must list the watch, or the app will not open there ("not available").
lists_watch() {
    security cms -D -i "$APP/Watch/FactoryBar.app/embedded.mobileprovision" 2>/dev/null |
        plutil -extract ProvisionedDevices xml1 -o - - 2>/dev/null | grep -qF "<string>$1</string>"
}

now=$(date +%s)
cd "$HERE" || exit 1
IPHONE="${RESIGN_IPHONE:-$(device iPhone)}"
WATCH="${RESIGN_WATCH:-$(device appleWatch)}"
force=0; [[ "${1:-}" == "--now" ]] && force=1
for id in "$IPHONE" "$WATCH"; do
    [[ -n "$id" && ! -s "$STATE/signed-$id" ]] && installed "$id" "$(built_expiry)"
done

# Which devices are due, and which of them answer now. A device Xcode has never seen is left out.
due=(); late=(); here=()
for kind in iPhone watch; do
    [[ $kind == iPhone ]] && id=$IPHONE || id=$WATCH
    [[ -n "$id" ]] || { log "No $kind known to Xcode; skipped"; continue; }
    end=$(installed_end "$id")
    left=$(( end == 0 ? -1 : $(days "$end") ))
    (( force || left < DUE_DAYS )) || continue
    if reachable "$id"; then
        due+=("$kind"); here+=("$id")
    else
        late+=("$kind")
        (( end != 0 && left < WARN_DAYS )) &&
            notify "The $kind's FactoryBar signature ends within a day and the $kind is out of reach: connect it."
    fi
done
if (( ${#due[@]} == 0 )); then
    if (( ${#late[@]} )); then
        log "Due, but out of reach: ${late[*]}; next time"
        echo "Out of reach: ${late[*]}"
    else
        echo "Signed for $DUE_DAYS days or more on each device; nothing to do"
    fi
    exit 0
fi

# A fresh build (from a run that reached only one device) is installed as it is; otherwise build anew.
watch_here=0; [[ " ${due[*]} " == *" watch "* ]] && watch_here=1
build_left=$(days "$(built_expiry)")
rebuild=1
if (( ! force && build_left >= DUE_DAYS )) && { (( ! watch_here )) || lists_watch "$WATCH"; }; then
    rebuild=0
fi

if (( rebuild )); then
    if ! xcodegen generate --quiet >> "$LOG" 2>&1; then
        notify "Re-signing failed: xcodegen; details in ~/Library/Logs/FactoryBar-resign.log"
        exit 1
    fi
    log "Re-signing for ${due[*]}"
    # Xcode makes new profiles only when it finds none: move ours aside (kept, not deleted).
    aside="$STATE/old-profiles/$(date +%F-%H%M)"
    mkdir -p "$aside"
    for p in "$PROFILES"/*; do
        [[ -f "$p" ]] || continue
        security cms -D -i "$p" 2>/dev/null | plutil -extract Entitlements.application-identifier raw - 2>/dev/null |
            grep -qF ".$PREFIX.FactoryBarIOS" && mv "$p" "$aside/"
    done
    # With the watch at hand, its scheme first, for the watch itself: only that puts the watch in the watch app's and
    # the complication's profiles; the iPhone build then reuses them. Without it, the iPhone build alone; the watch
    # gets a build of its own once it answers. An iPhone out of reach is built for generically.
    iphone_dest="generic/platform=iOS"
    [[ " ${due[*]} " == *" iPhone "* ]] && iphone_dest="id=$IPHONE"
    if ! { { (( ! watch_here )) ||
             xcodebuild -project FactoryBar.xcodeproj -scheme FactoryBarWatch -configuration Debug \
                 -destination "id=$WATCH" -derivedDataPath build/watch -allowProvisioningUpdates \
                 -allowProvisioningDeviceRegistration build; } &&
           xcodebuild -project FactoryBar.xcodeproj -scheme FactoryBarIOS -configuration Debug \
               -destination "$iphone_dest" -derivedDataPath build -allowProvisioningUpdates build; } >> "$LOG" 2>&1; then
        # Back as they were: the installed build keeps running, and the next try starts from the same place.
        for p in "$aside"/*; do [[ -f "$p" ]] && mv -n "$p" "$PROFILES/"; done
        notify "Re-signing failed at the build; the old profiles are back; details in ~/Library/Logs/FactoryBar-resign.log"
        exit 1
    fi
    build_left=$(days "$(built_expiry)")
    if (( build_left < 6 )); then
        notify "The new build's profile ends in $build_left days, not 7; see ~/Library/Logs/FactoryBar-resign.log"
        exit 1
    fi
else
    log "Installing the build from earlier ($build_left days left) on ${due[*]}"
fi

# The watch can drop the first connection while it wakes up: one more try.
install() { xcrun devicectl device install app --device "$1" "$2" >> "$LOG" 2>&1 ||
            { sleep 20; xcrun devicectl device install app --device "$1" "$2" >> "$LOG" 2>&1; }; }
end=$(built_expiry)
until_=$(date -r "$end" '+%-d %b %H:%M')
done_=(); failed=()
for kind in "${due[@]}"; do
    if [[ $kind == iPhone ]]; then id=$IPHONE; bundle=$APP; else id=$WATCH; bundle="$APP/Watch/FactoryBar.app"; fi
    if install "$id" "$bundle"; then installed "$id" "$end"; done_+=("$kind"); else failed+=("$kind"); fi
done

msg=""
(( ${#done_[@]} )) && msg="FactoryBar re-signed on the ${done_[*]// / and } until $until_."
(( ${#failed[@]} )) && msg="$msg Install failed on the ${failed[*]// / and }; next time."
(( ${#late[@]} )) && msg="$msg The ${late[*]// / and } was out of reach; next time."
notify "${msg# }"
(( ${#failed[@]} == 0 ))
