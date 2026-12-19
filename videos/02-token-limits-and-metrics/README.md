# Video 2: Control the spend

**Start from:** `./deploy.sh --stage 1`.
**Skip the portal work:** `./deploy.sh --stage 2` builds what this video builds.

## What you do in the video

1. Put a token limit on each product: Team Red 1,000 tokens a minute and 5,000 an hour, Team Blue 10,000 a minute and 100,000 an hour.
2. Hit the rate limit as Team Red and read the `429`. Team Blue is not touched.
3. Switch the counting on: Application Insights **With dimensions**, a logger, the API's diagnostic, `"metrics": true` on that diagnostic (one REST call: see below), and `llm-emit-token-metric` in the API policy.
4. Send the gateway logs to Log Analytics (a diagnostic setting).
5. Use up Team Red's hour and read the `403`. Everything Team Red sends from here on is counted, which is why this comes after step 3.
6. Ask KQL how many tokens and requests each team had, and how many requests ended in a `200`, a `429` or a `403`.

## Try it

Pick Team Red, choose the **Long answer** preset and press **Burst** (20 requests, 5 at a time).

| You see | Why |
|---|---|
| The first answers are `200`, then `429` with a `Retry-After` in seconds | The minute's tokens are used up. The bucket refills at the rate of the limit. |
| `Left` falls with every answer | The `x-remaining-tokens` header |
| Switch to Team Blue and send | `200`: each key has its own counter |
| Keep going as Team Red (a burst each time the bucket has refilled) until the hour's tokens are gone | `403`, with a `Retry-After` that is the time left until the end of the hour (UTC): about half an hour at half past. Click a row to see `x-remaining-quota-tokens` fall. |

Team Red's quota starts again on the next full hour (UTC). A fixed window ends on the hour, not an hour after your first call.

## The policies

- [`policies/product-token-limit.xml`](../../policies/product-token-limit.xml): the limit of a product. One counter per subscription key. It applies to the model API only, because a product can hold other APIs (the MCP server in video 4).
- [`policies/snippets/token-metric.xml`](../../policies/snippets/token-metric.xml): `llm-emit-token-metric` with four dimensions.

## The chargeback query

Application Insights, Logs:

```kusto
customMetrics
| where name == "Total Tokens"
| extend team = tostring(parse_json(customDimensions)["Subscription ID"])
| summarize tokens = sum(value), requests = sum(valueCount) by team, bin(timestamp, 1h)
| order by timestamp desc
```

`value` holds the tokens and `valueCount` the number of calls, so this table is the chargeback: tokens and requests per team and hour. In our test it matched the usage the live view had counted, to the token.

Gateway requests by team and status, in Log Analytics:

```kusto
ApiManagementGatewayLogs
| where TimeGenerated > ago(1h) and ApiId == "ai-models"
| summarize requests = count() by ApimSubscriptionId, ResponseCode
```

Metrics with dimensions need two switches, and the policy that emits them needs a logger:

1. Application Insights, **Usage and estimated costs**, **Custom metrics (Preview)**, **With dimensions**, OK.
2. The gateway, **Monitoring**, **Application Insights**, **Add**: the logger (two boxes are ticked by default, untick both). Then the API's **Settings** tab, **Diagnostic Logs**, **Enable**, the logger as destination (open the list and pick it), sampling 100, always log errors, **Support custom metrics**, Save: that makes the diagnostic `applicationinsights` on the API, with `"metrics": true`.

The box **Support custom metrics** is the property `metrics` of the diagnostic. If you prefer the command line, this sets it:

```bash
az rest --method patch --headers "If-Match=*" --body '{"properties": {"metrics": true}}' \
  --url "https://management.azure.com$APIM/apis/ai-models/diagnostics/applicationinsights?api-version=2024-05-01"
```

(`$APIM` is the resource id of your gateway.) `infra/modules/monitor.bicep` and `apim-gateway.bicep` set all of it. Metrics take a few minutes to show up: Microsoft says up to three minutes for a new metric or dimension, and the gateway logs a few minutes too. The diagnostic setting for the logs is under **Monitoring**, **Diagnostic settings** (category group `allLogs`, a Log Analytics workspace, a resource-specific table).

## Remember

- On the v2 tiers the limit is a token bucket and the counters are approximate between gateway nodes. The remaining-tokens header can jump.
- A budget alert tells you after the money is spent. A token limit stops the call before it is made.
