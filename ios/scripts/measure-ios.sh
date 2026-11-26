#!/bin/zsh
# Measures the on-device model on a connected iPhone without tapping: builds the Debug app, installs it,
# starts it with -measure <runs> (debug-only runner in AlertWriter.swift) and saves the raw outputs in the
# format web/scripts/score-outputs.ts reads. The iPhone must be unlocked; the cable works in airplane mode.
#
#   ios/scripts/measure-ios.sh <out.json> [runs=5] [label=ios] [template.txt] [scenarios.json]
#
# Without a template or scenario file the app's bundled shared/ files are used (the product path).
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
ENV="$ENV}"
LOG="$OUT.log"
xcrun devicectl device process launch --console --terminate-existing --device "$DEVICE" \
  --environment-variables "$ENV" "$BUNDLE" -- -measure "$RUNS" > "$LOG" 2>&1 || true
grep -E "MEASURE (START|ERROR|DONE)" "$LOG" || { echo "The runner did not start. Is the iPhone unlocked?" >&2; tail -5 "$LOG" >&2; exit 1; }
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
