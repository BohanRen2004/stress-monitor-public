#!/bin/bash
# Runs xcodebuild without putting its full log in the public Actions log.
# Signing output names the certificate owner, so on failure only the error
# lines are shown, with names removed.
#
#   scripts/quiet_xcodebuild.sh <xcodebuild arguments>
set -uo pipefail
log=$(mktemp)
trap 'rm -f "$log"' EXIT

if xcodebuild "$@" > "$log" 2>&1; then
  grep -E '^\*\* .* \*\*$' "$log" || true
  exit 0
else
  status=$?
fi
# The export keeps the reasons Apple gave in a separate folder of logs.
details=$(grep -oE '/[^ "]*\.xcdistributionlogs' "$log" | head -1)
if [ -n "$details" ]; then
  grep -rhE '"(code|title|detail)"|statusCode|resultString|userString|resultCode' "$details" | cut -c1-400 | tail -60 >> "$log"
fi
grep -iE 'error|failed|no profiles|not found|"(code|title|detail)"|statusCode|resultString|userString|resultCode' "$log" \
  | sed -E \
      -e 's/(Apple|iPhone|iOS) (Distribution|Development|Developer): [^("]*/\1 \2: [name] /g' \
      -e 's/([Tt]eam) "[^"]*"/\1 "[name]"/g' \
      -e "s/([Tt]eam) '[^']*'/\\1 '[name]'/g" \
      -e 's/([Nn]ame"? *[=:] *)"?[^";,]+"?/\1[name]/g' \
      -e 's/[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,}/[email]/g' \
  | awk '!seen[$0]++' | tail -60
echo "xcodebuild failed with exit code $status"
exit "$status"
