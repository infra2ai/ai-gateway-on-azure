#!/usr/bin/env bash
# Ask the model through the gateway as one team. Shows the status line and the headers next to the answer.
#   ./scripts/ask.sh red "Reply with exactly five words about bread."
#   ./scripts/ask.sh blue "What is the capital of France?" 200        (the last number is max tokens, default 120)
set -euo pipefail
cd "$(dirname "$0")/.."
USAGE='Usage: ask.sh red|blue "your question" [max tokens]'
TEAM="${1:?$USAGE}"; PROMPT="${2:?$USAGE}"; MAX="${3:-120}"
[[ -f client/config.json ]] || { echo "No client/config.json yet: run ./deploy.sh --config-only"; exit 1; }

GATEWAY=$(python3 -c "import json; print(json.load(open('client/config.json'))['gateway'])")
KEY=$(python3 -c "import json,sys; print(json.load(open('client/config.json'))['teams'][sys.argv[1]]['key'])" "$TEAM")
BODY=$(python3 -c "import json,sys; print(json.dumps({'model': 'chat', 'messages': [{'role': 'user', 'content': sys.argv[1]}], 'max_completion_tokens': int(sys.argv[2])}))" "$PROMPT" "$MAX")

curl -sS -i "$GATEWAY/ai/openai/v1/chat/completions" -H "api-key: $KEY" -H "Content-Type: application/json" -d "$BODY"
echo
