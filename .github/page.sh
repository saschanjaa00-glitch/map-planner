#!/usr/bin/env bash
# Sends the text in portal/ and the pictures in pictures/, in the order of their names, to the mod's page.
set -euo pipefail
fail() { echo "::error::$1"; exit 1; }
why() { jq -r '"\(.error): \(.message)"' <<< "$1" 2>/dev/null || echo "$1"; }
[ -n "${KEY:-}" ] || fail "The secret FACTORIO_API_KEY is missing."
ask() { curl -sS -H "Authorization: Bearer $KEY" "$@"; }

answer=$(ask -F "mod=$MOD_NAME" -F "summary=<portal/summary.txt" -F "description=<portal/description.md" "$PORTAL/api/v2/mods/edit_details")
[ "$(jq -r '.success // false' <<< "$answer")" = true ] || fail "The text was not updated: $(why "$answer")"
ids=()
# Only names with two digits: 2-lines.jpg and the like are copies for older links from the forum.
for picture in pictures/[0-9][0-9]-*.jpg; do
  answer=$(ask -F "mod=$MOD_NAME" "$PORTAL/api/v2/mods/images/add")
  url=$(jq -r '.upload_url // empty' <<< "$answer")
  [ -n "$url" ] || fail "The pictures were not updated: $(why "$answer")"
  answer=$(curl -sS -F "image=@$picture" "$url")
  id=$(jq -r '.id // empty' <<< "$answer")
  # A picture that is already there keeps its id, which is the SHA1 of the file.
  [ -n "$id" ] || id=$(sha1sum "$picture" | cut -d' ' -f1)
  ids+=("$id")
done
answer=$(ask -F "mod=$MOD_NAME" -F "images=$(IFS=,; echo "${ids[*]}")" "$PORTAL/api/v2/mods/images/edit")
[ "$(jq -r '.success // false' <<< "$answer")" = true ] || fail "The pictures were not put in order: $(why "$answer")"
echo "Updated the text and ${#ids[@]} pictures."
