#!/usr/bin/env bash
# Build the AI Gateway lab in your Azure subscription.
#
#   ./deploy.sh                    everything the four videos use (stage 4)
#   ./deploy.sh --stage 0          what the videos do not build on camera: the start of video 1
#   ./deploy.sh --stage 2          the lab as it stands at the end of video 2: the start of video 3
#
# Options
#   --group NAME      resource group (default rg-aigw-lab)
#   --location NAME   region of the gateway, the monitoring and the primary model (default eastus)
#   --email ADDRESS   shown in gateway notifications (default: your Azure sign-in)
#   --with-secondary  bring the second region in early (video 3)
#   --with-cache      bring Redis and the embeddings model in early (video 3)
#   --with-safety     bring Content Safety in early (video 4)
#   --with-orders     bring the mock Orders API in early (video 4 turns it into an MCP server)
#   --lock-models     switch the models' own keys off even below stage 1
#   --metrics         keep token metrics with dimensions even below stage 2
#                     (the last two top up a lab you built by hand without undoing what videos 1 and 2 switched on)
#   --config-only     only write client/config.json for a lab that already exists
#
# Cost while it runs: about $5 a day, nearly all of it API Management Basic v2. Run ./cleanup.sh when you are done.
set -euo pipefail
cd "$(dirname "$0")"

STAGE=4; GROUP=rg-aigw-lab; LOCATION=eastus; EMAIL=""; CONFIG_ONLY=0; EXTRA=()
while [[ $# -gt 0 ]]; do
  case "$1" in
    --stage) STAGE="$2"; shift 2 ;;
    --group) GROUP="$2"; shift 2 ;;
    --location) LOCATION="$2"; shift 2 ;;
    --email) EMAIL="$2"; shift 2 ;;
    --with-secondary) EXTRA+=("withSecondary=true"); shift ;;
    --with-cache) EXTRA+=("withRedis=true" "withEmbeddings=true"); shift ;;
    --with-safety) EXTRA+=("withContentSafety=true"); shift ;;
    --with-orders) EXTRA+=("withOrdersApi=true"); shift ;;
    --lock-models) EXTRA+=("lockModelKeys=true"); shift ;;
    --metrics) EXTRA+=("metricsWithDimensions=true"); shift ;;
    --config-only) CONFIG_ONLY=1; shift ;;
    -h|--help) awk 'NR > 1 && /^#/ { print; next } NR > 1 { exit }' "$0"; exit 0 ;;
    *) echo "Unknown option: $1"; exit 1 ;;
  esac
done

az account show > /dev/null 2>&1 || { echo "Sign in first: az login"; exit 1; }
SUB=$(az account show --query id -o tsv)
if [[ -z "$EMAIL" ]]; then
  EMAIL=$(az account show --query user.name -o tsv)
  [[ "$EMAIL" == *@* ]] || EMAIL="lab@example.com"
fi

if [[ $CONFIG_ONLY -eq 0 ]]; then
  echo "Deploying stage $STAGE to $GROUP in $LOCATION ..."
  az group create -n "$GROUP" -l "$LOCATION" -o none
  az deployment group create -g "$GROUP" -n "aigw-stage$STAGE" -f infra/main.bicep \
    -p stage="$STAGE" location="$LOCATION" publisherEmail="$EMAIL" ${EXTRA[@]+"${EXTRA[@]}"} -o none
fi

APIM=$(az resource list -g "$GROUP" --resource-type Microsoft.ApiManagement/service --query "[0].name" -o tsv)
if [[ $STAGE -eq 0 && $CONFIG_ONLY -eq 0 ]] || [[ -z "$APIM" ]]; then
  echo "Stage $STAGE builds no gateway: you create it in video 1. Nothing to configure for the live view."
  exit 0
fi

secret() {
  az rest -m post -u "https://management.azure.com/subscriptions/$SUB/resourceGroups/$GROUP/providers/Microsoft.ApiManagement/service/$APIM/subscriptions/$1/listSecrets?api-version=2024-05-01" --query primaryKey -o tsv
}
GATEWAY=$(az apim show -g "$GROUP" -n "$APIM" --query gatewayUrl -o tsv)
RED_KEY=$(secret team-red-key)
BLUE_KEY=$(secret team-blue-key)
cat > client/config.json <<JSON
{
  "gateway": "$GATEWAY",
  "model": "chat",
  "chatPath": "/ai/openai/v1/chat/completions",
  "mcpPath": "/orders-mcp/mcp",
  "teams": {
    "red": { "key": "$RED_KEY" },
    "blue": { "key": "$BLUE_KEY" }
  }
}
JSON

# One question through the gateway. Right after a deployment a 401 or 403 can be role assignments still spreading,
# so it tries three times. A 500 can mean the running gateway has not picked up a backend yet: see scripts/repair.sh.
ask_once() {
  curl -s -o /dev/null -w "%{http_code}" -m 90 "$GATEWAY/ai/openai/v1/chat/completions" -H "api-key: $BLUE_KEY" -H "Content-Type: application/json" \
    -d '{"model":"chat","messages":[{"role":"user","content":"Reply with one word."}],"max_completion_tokens":20}' || true
}
echo "Checking that the gateway answers ..."
CODE=""
for attempt in 1 2 3; do
  CODE=$(ask_once)
  [[ "$CODE" == "200" ]] && break
  [[ $attempt -lt 3 ]] && sleep 20
done
if [[ "$CODE" == "500" ]]; then
  echo "HTTP 500. If the gateway has not picked up a backend yet, saving it again fixes that ..."
  ./scripts/repair.sh "$GROUP" || true
  for attempt in 1 2 3; do
    sleep 20
    CODE=$(ask_once)
    [[ "$CODE" == "200" ]] && break
  done
fi
if [[ "$CODE" == "200" ]]; then
  echo "The gateway answers (HTTP 200)."
else
  echo "WARNING: the gateway answered HTTP $CODE. The lab is deployed, but a call through it does not work yet."
  echo "Wait a few minutes, then try ./scripts/ask.sh blue \"hello\". If it still fails, see \"A 500 right after deploying\" in the README."
fi
echo
echo "Ready. Gateway: $GATEWAY"
echo "Live view:      python3 client/app.py   then open http://localhost:8000"
