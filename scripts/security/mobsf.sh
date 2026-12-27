#!/usr/bin/env bash
set -euo pipefail
# Only committed product sources and the project definition. No .env, tests or build products.
save=0
if [[ $# -gt 0 ]]; then
  [[ $# == 1 && "$1" == "--local-scorecard" && -z "${CI:-}" ]] || exit 2
  save=1
fi
tmp=$(mktemp -d)
container=""
cleanup() {
  if [[ -n "$container" ]]; then docker rm -f "$container" >/dev/null || true; fi
  rm -rf "$tmp"
}
trap cleanup EXIT
git archive --format=zip -o "$tmp/CareLoop.zip" HEAD:ios \
  CareLoop Shared PlannerWidgets CareLoop.xcodeproj/project.pbxproj \
  ':!**/Assets.xcassets' ':!**/*.storekit' ':!**/UITestScenario.swift' ':!**/DemoLaunchSession.swift'
image=opensecurity/mobile-security-framework-mobsf:v4.7.1
docker pull "$image" >/dev/null
export MOBSF_API_KEY
MOBSF_API_KEY=$(openssl rand -hex 32)
container=$(docker run -d --network none -e MOBSF_API_KEY -e MOBSF_API_ONLY=1 \
  -e MOBSF_DOMAIN_MALWARE_SCAN=0 -e MOBSF_ASYNC_ANALYSIS=0 "$image")
unset MOBSF_API_KEY
chmod 644 "$tmp/CareLoop.zip"
docker cp "$tmp/CareLoop.zip" "$container:/tmp/CareLoop.zip"
docker exec -e SAVE_LOCAL_SCORECARD="$save" -i "$container" python3 - < scripts/security/mobsf.py
if [[ "$save" == 1 ]]; then
  report=$(mktemp "$HOME/CareLoop-scorecard.XXXXXXXX")
  docker exec "$container" cat /tmp/scorecard.json >"$report"
  echo "Private scorecard saved to $report"
fi
