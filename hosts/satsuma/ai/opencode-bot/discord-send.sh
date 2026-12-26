#!/usr/bin/env bash
# Post stdin to Discord through the bridge's discord_send MCP tool, for
# scheduled scripts that deliver without a model.
#   some-script | discord-send <channel-or-user-id> [thread-id]
# Empty input posts nothing, so a quiet script stays quiet.
set -euo pipefail

channel=${1:?usage: discord-send <channel-or-user-id> [thread-id]}
thread=${2:-}
text=$(cat)
[ -n "${text//[[:space:]]/}" ] || exit 0

: "${DISCORD_MCP_TOKEN:?DISCORD_MCP_TOKEN is not set}"
url=${DISCORD_MCP_URL:-http://127.0.0.1:4111/mcp}

args=$(jq -n --arg c "$channel" --arg t "$thread" --arg x "$text" \
  '{channel: $c, text: $x} + (if $t == "" then {} else {thread: $t} end)')
body=$(jq -n --argjson a "$args" \
  '{jsonrpc: "2.0", id: 1, method: "tools/call", params: {name: "discord_send", arguments: $a}}')

res=$(curl -fsS -m 60 -H "Authorization: Bearer $DISCORD_MCP_TOKEN" \
  -H 'content-type: application/json' -H 'accept: application/json, text/event-stream' \
  --data-binary "$body" "$url")

if [ "$(jq -r '.result.isError // false' <<<"$res")" = true ] || jq -e '.error' <<<"$res" >/dev/null; then
  echo "discord-send failed: $(jq -c '.error // .result.content' <<<"$res")" >&2
  exit 1
fi
jq -r '.result.content[0].text' <<<"$res"
