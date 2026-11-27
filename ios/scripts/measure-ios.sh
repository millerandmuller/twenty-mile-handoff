#!/bin/zsh
# Measures the on-device model on a connected iPhone without tapping: builds the Debug app, installs it,
# starts it with -measure <runs> (debug-only runner in AlertWriter.swift) and saves the raw outputs in the
# format web/scripts/score-outputs.ts reads. The iPhone must be unlocked; the cable works in airplane mode.
#
#   ios/scripts/measure-ios.sh <out.json> [runs=5] [label=ios] [template.txt] [scenarios.json]
#
# Without a template or scenario file the app's bundled shared/ files are used (the product path).
# MEASURE_UPDATES=only|also measures each curated update after its scenario's alert (on the device).
# MEASURE_MODE=cloud measures the cloud model alone (Debug runner, same options as the hybrid call).
# It needs an App Check debug token registered in the Firebase console, saved in the gitignored file
# ios/appcheck-debug-token.local (one line). The token is passed to the app and never printed;
# the device log is written to a temporary file and deleted after the outputs are taken from it.
#
# Score with: (cd web && npx vite-node scripts/score-outputs.ts <out.json>)
set -euo pipefail
OUT=${1:?output file}
RUNS=${2:-5}
LABEL=${3:-ios}
TEMPLATE=${4:-}
SCENARIOS=${5:-}
HERE=${0:A:h}
BUNDLE=com.millerandmuller.twentymilehandoff
DEVICE=${DEVICE:-$(xcrun devicectl list devices 2>/dev/null | awk '/physical/ {for (i = 1; i <= NF; i++) if ($i ~ /^[0-9A-F]{8}-[0-9A-F]{16}$/) print $i}' | head -1)}
[[ -n "$DEVICE" ]] || { echo "No connected iPhone found (xcrun devicectl list devices)." >&2; exit 1; }

if [[ -z "${SKIP_BUILD:-}" ]]; then
  PROJECT=(-project "$HERE/../TwentyMileHandoff.xcodeproj" -scheme TwentyMileHandoff -configuration Debug -destination "id=$DEVICE")
  xcodebuild $PROJECT -allowProvisioningUpdates build | grep -E "error:|BUILD" || true
  PRODUCTS=$(xcodebuild $PROJECT -showBuildSettings 2>/dev/null | awk -F' = ' '/ BUILT_PRODUCTS_DIR = / {print $2; exit}')
  xcrun devicectl device install app --device "$DEVICE" "$PRODUCTS/Twenty Mile Handoff.app" | tail -1
fi

ENV="{\"MEASURE_LABEL\":\"$LABEL\""
[[ -n "$SCENARIOS" ]] && ENV="$ENV,\"MEASURE_SCENARIOS_B64\":\"$(base64 < "$SCENARIOS" | tr -d '\n')\""
[[ -n "$TEMPLATE" ]] && ENV="$ENV,\"MEASURE_TEMPLATE_B64\":\"$(base64 < "$TEMPLATE" | tr -d '\n')\""
[[ -n "${MEASURE_UPDATES:-}" ]] && ENV="$ENV,\"MEASURE_UPDATES\":\"$MEASURE_UPDATES\""
[[ -n "${MEASURE_UPDATE_INPUT:-}" ]] && ENV="$ENV,\"MEASURE_UPDATE_INPUT\":\"$MEASURE_UPDATE_INPUT\""
if [[ "${MEASURE_MODE:-}" == "cloud" ]]; then
  TOKEN_FILE="$HERE/../appcheck-debug-token.local"
  [[ -s "$TOKEN_FILE" ]] || { echo "Cloud mode needs ios/appcheck-debug-token.local (see the header)." >&2; exit 1; }
  ENV="$ENV,\"MEASURE_MODE\":\"cloud\",\"MEASURE_PAUSE_MS\":\"${MEASURE_PAUSE_MS:-4500}\",\"AppCheckDebugToken\":\"$(tr -d ' \n\r' < "$TOKEN_FILE")\""
fi
ENV="$ENV}"
LOG=$(mktemp -t measure-ios)
trap 'rm -f "$LOG"' EXIT
xcrun devicectl device process launch --console --terminate-existing --device "$DEVICE" \
  --environment-variables "$ENV" "$BUNDLE" -- -measure "$RUNS" > "$LOG" 2>&1 || true
# Log lines may carry App Check debug tokens: show only lines without them, and never the raw log.
safe() { grep -v -i -E "debug token|appcheck:debugtokens|[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}" "$LOG"; }
[[ -n "${SAFE_LOG:-}" ]] && safe > "$SAFE_LOG"
safe | grep -E "MEASURE (START|ERROR|DONE)" || { echo "The runner did not start. Is the iPhone unlocked?" >&2; safe | tail -5 >&2; exit 1; }
python3 - "$LOG" "$OUT" <<'PY'
import json, sys
runs = {}
for line in open(sys.argv[1], errors="replace"):
    at = line.find("MEASURE ROW ")
    if at < 0:
        continue
    row = json.loads(line[at + 12:])
    runs.setdefault(row.pop("key"), []).append(row)
json.dump(runs, open(sys.argv[2], "w"), indent=1)
print({k: len(v) for k, v in runs.items()})
PY
