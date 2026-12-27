#!/usr/bin/env bash
set -euo pipefail
# Only committed product sources and the project definition. No .env, tests or build products.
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
docker exec -i "$container" python3 - < scripts/security/mobsf.py
