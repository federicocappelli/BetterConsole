#!/bin/zsh
# End-to-end check of BetterConsole's MCP server against the running app.
# Turn the server on in Settings ▸ AI Integration, copy the token, then:
#   PORT=47823 TOKEN=<token> scripts/mcp-smoke.sh
# Creates a filter, applies it to this Mac, streams for a few seconds, counts and saves the
# visible logs, then deletes the filter it made.
set -euo pipefail
PORT=${PORT:-47823}
: ${TOKEN:?Set TOKEN to the token from Settings}
URL="http://127.0.0.1:$PORT/mcp"
NAME="MCP smoke $$"
id=0

call() {  # call <method> <params-json>
  id=$((id + 1))
  curl -sS --fail-with-body -X POST "$URL" \
    -H "Authorization: Bearer $TOKEN" -H "Content-Type: application/json" \
    --data-binary "{\"jsonrpc\":\"2.0\",\"id\":$id,\"method\":\"$1\",\"params\":$2}"
}

tool() {  # tool <name> <arguments-json>: prints the tool's text, fails on isError
  local out
  out=$(call tools/call "{\"name\":\"$1\",\"arguments\":$2}")
  if print -r -- "$out" | grep -q '"isError":true'; then
    print -r -- "FAIL $1: $out" >&2
    exit 1
  fi
  print -r -- "$out" | python3 -c 'import json,sys; print(json.load(sys.stdin)["result"]["content"][0]["text"])'
}

echo "initialize: $(call initialize '{"protocolVersion":"2025-06-18","capabilities":{},"clientInfo":{"name":"smoke","version":"1"}}' | head -c 120)…"
echo "tools: $(call tools/list '{}' | python3 -c 'import json,sys; print(", ".join(t["name"] for t in json.load(sys.stdin)["result"]["tools"]))')"
echo "create_filter: $(tool create_filter "{\"name\":\"$NAME\",\"predicate\":\"messageType == error OR messageType == fault\"}")"
echo "apply_filter: $(tool apply_filter "{\"device\":\"local\",\"filter\":\"$NAME\"}" | head -c 200)…"
echo "start_stream: $(tool start_stream '{"device":"local"}')"
sleep ${SECONDS_TO_STREAM:-5}
echo "stop_stream: $(tool stop_stream '{"device":"local"}')"
echo "count_matches: $(tool count_matches '{"device":"local"}')"
saved=$(tool save_logs '{"device":"local"}')
echo "save_logs: $saved"
file=$(print -r -- "$saved" | python3 -c 'import json,sys; print(json.load(sys.stdin)["path"])')
echo "first lines of $file:"
head -4 "$file"
echo "delete_filter: $(tool delete_filter "{\"filter\":\"$NAME\"}")"
echo "OK"
