#!/usr/bin/env bash
# Delete the lab and purge the soft-deleted names, so you can build it again.
# Usage: ./cleanup.sh [resource-group]      (default rg-aigw-lab)
set -euo pipefail
cd "$(dirname "$0")"
GROUP="${1:-rg-aigw-lab}"

az account show > /dev/null 2>&1 || { echo "Sign in first: az login"; exit 1; }
az group exists -n "$GROUP" | grep -q true || { echo "$GROUP does not exist. Nothing to do."; exit 0; }

# Write down what needs a purge before the group is gone.
APIMS=$(az apim list -g "$GROUP" --query "[].[name,location]" -o tsv || true)
ACCOUNTS=$(az cognitiveservices account list -g "$GROUP" --query "[].[name,location]" -o tsv || true)
GATEWAYS=$(az apim list -g "$GROUP" --query "[].gatewayUrl" -o tsv || true)

echo "Deleting $GROUP (a few minutes) ..."
az group delete -n "$GROUP" --yes
# Seen once: the resources were gone but an empty group stayed behind. Deleting it again is instant.
if az group exists -n "$GROUP" | grep -q true; then az group delete -n "$GROUP" --yes; fi

# Deleted API Management instances and Foundry / Content Safety resources are kept for 48 hours. Purge them now.
while IFS=$'\t' read -r name location; do
  [[ -n "${name:-}" ]] && { echo "Purging API Management $name"; az apim deletedservice purge --service-name "$name" --location "$location" || true; }
done <<< "$APIMS"
while IFS=$'\t' read -r name location; do
  [[ -n "${name:-}" ]] && { echo "Purging $name"; az cognitiveservices account purge -g "$GROUP" -n "$name" -l "$location" || true; }
done <<< "$ACCOUNTS"

# client/config.json belongs to one lab: remove it only if it points at the gateway that was just deleted.
if [[ -f client/config.json ]]; then
  CURRENT=$(python3 -c "import json; print(json.load(open('client/config.json')).get('gateway', ''))" 2>/dev/null || true)
  if [[ -n "$CURRENT" ]] && grep -qxF "$CURRENT" <<< "$GATEWAYS"; then rm -f client/config.json; fi
fi
echo "Done."
