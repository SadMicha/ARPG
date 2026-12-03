#!/usr/bin/env bash
# Builds a place with Rojo and publishes it to Roblox through the Open Cloud Place Publishing API.
#
#   UNIVERSE_ID=123 PLACE_ID=456 bash scripts/publish.sh            # the one-place Dev build (default.project.json)
#   UNIVERSE_ID=123 PLACE_ID=789 bash scripts/publish.sh hub        # hub.project.json (likewise prologue / run)
#   ... VERSION_TYPE=Saved bash scripts/publish.sh                  # save a version without publishing it live
#
# The API key needs the "universe-places" API with Write access for this experience.
# - Cloud sessions: add it as a network secret for host apis.roblox.com with header x-api-key; the proxy
#   inserts it, so the dummy value below is replaced.
# - Your own machine: export ROBLOX_API_KEY=... before running.
# The API can only update places that already exist (create them in Studio or the Creator Dashboard).
set -euo pipefail
cd "$(dirname "$0")/.."

project="${1:-default}"
: "${UNIVERSE_ID:?set UNIVERSE_ID (Creator Dashboard > experience > copy Universe ID)}"
: "${PLACE_ID:?set PLACE_ID (the place to publish into)}"
version_type="${VERSION_TYPE:-Published}"

mkdir -p build
out="build/$project.rbxl"
rojo build "$project.project.json" --output "$out"
echo "Built $out ($(du -h "$out" | cut -f1))"

url="https://apis.roblox.com/universes/v1/$UNIVERSE_ID/places/$PLACE_ID/versions?versionType=$version_type"
response="$(curl -sS -w '\n%{http_code}' -X POST "$url" \
	-H "x-api-key: ${ROBLOX_API_KEY:-set-by-network-secret}" \
	-H "Content-Type: application/octet-stream" \
	--data-binary @"$out")"
code="$(printf '%s' "$response" | tail -n1)"
body="$(printf '%s' "$response" | sed '$d')"

if [[ "$code" == "200" ]]; then
	echo "Published $project to place $PLACE_ID: $body"
else
	echo "Publish failed (HTTP $code): $body" >&2
	exit 1
fi
