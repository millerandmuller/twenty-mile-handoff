#!/bin/zsh
# Stores the registered App Check debug token on the connected iPhone, so the Debug build reaches the cloud
# when it is started normally from the home screen. Repeat after the app was deleted and reinstalled
# (a reinstall over the existing app keeps it).
#
#   ios/scripts/store-appcheck-token.sh
#
# Reads the token from the gitignored file ios/appcheck-debug-token.local (one line, registered in the Firebase
# console for the iOS app). The token goes to the app as an environment variable for one start; the app stores
# it and exits (DebugTokenStore in TwentyMileHandoffApp.swift, Debug builds only). Nothing prints the token:
# the device log goes to a temporary file, only the result line is shown, and the file is deleted.
# Requires the Debug build to be installed (ios/scripts/measure-ios.sh builds and installs it) and the iPhone unlocked.
set -euo pipefail
HERE=${0:A:h}
BUNDLE=com.millerandmuller.twentymilehandoff
TOKEN_FILE="$HERE/../appcheck-debug-token.local"
[[ -s "$TOKEN_FILE" ]] || { echo "Missing ios/appcheck-debug-token.local (one line, the registered token)." >&2; exit 1; }
DEVICE=${DEVICE:-$(xcrun devicectl list devices 2>/dev/null | awk '/physical/ {for (i = 1; i <= NF; i++) if ($i ~ /^[0-9A-F]{8}-[0-9A-F]{16}$/) print $i}' | head -1)}
[[ -n "$DEVICE" ]] || { echo "No connected iPhone found (xcrun devicectl list devices)." >&2; exit 1; }

LOG=$(mktemp -t store-token)
trap 'rm -f "$LOG"' EXIT
ENV="{\"STORE_APPCHECK_DEBUG_TOKEN\":\"$(tr -d ' \n\r' < "$TOKEN_FILE")\"}"
xcrun devicectl device process launch --console --terminate-existing --device "$DEVICE" \
  --environment-variables "$ENV" "$BUNDLE" -- -storeAppCheckDebugToken > "$LOG" 2>&1 || true
unset ENV
grep -q -E "BSErrorCodeDescription = Locked" "$LOG" && { echo "The iPhone is locked. Unlock it and run this again." >&2; exit 1; }
grep -o -E "APPCHECK TOKEN (STORED|NOT STORED|MISSING)" "$LOG" | head -1 | grep . \
  || { echo "The app did not report back. Is the Debug build installed and the iPhone unlocked?" >&2; exit 1; }
