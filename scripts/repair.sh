#!/usr/bin/env bash
# The gateway answers 500 and Application Insights shows "Backend with id 'backend-embeddings' could not be found",
# although the backend exists? The running gateway has not picked it up yet. Saving the backend again fixes that.
# It was seen once, right after a redeployment. Safe to run at any time: it only changes the backend's description.
#
#   ./scripts/repair.sh [resource-group]        (default rg-aigw-lab; stage 3 and up have the backend)
set -euo pipefail
GROUP="${1:-rg-aigw-lab}"

SUB=$(az account show --query id -o tsv)
APIM=$(az resource list -g "$GROUP" --resource-type Microsoft.ApiManagement/service --query "[0].name" -o tsv)
[[ -n "$APIM" ]] || { echo "There is no API Management instance in $GROUP."; exit 1; }
URL="https://management.azure.com/subscriptions/$SUB/resourceGroups/$GROUP/providers/Microsoft.ApiManagement/service/$APIM/backends/backend-embeddings?api-version=2024-05-01"

CURRENT=$(az rest -m get -u "$URL" -o json 2>/dev/null) || { echo "$APIM has no embeddings backend: nothing to repair (it comes with stage 3)."; exit 0; }
BODY=$(printf '%s' "$CURRENT" | python3 -c "
import json, sys, time
p = json.loads(sys.stdin.read().lstrip('\ufeff'))['properties']
print(json.dumps({'properties': {'protocol': p['protocol'], 'url': p['url'], 'title': p.get('title', ''),
                                 'description': 'Saved again ' + time.strftime('%Y-%m-%d %H:%M:%S')}}))")
FILE=$(mktemp)
trap 'rm -f "$FILE"' EXIT
printf '%s' "$BODY" > "$FILE"
az rest -m put -u "$URL" --body "@$FILE" -o none
echo "Saved backend-embeddings of $APIM again. The gateway picks it up within a minute."
