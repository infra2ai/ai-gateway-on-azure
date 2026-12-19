# Video 4: Guard it and extend it: content safety and MCP

**Start from:** `./deploy.sh --stage 3 --with-safety --with-orders` (PowerShell: `./deploy.ps1 -Stage 3 -WithSafety -WithOrders`). That is the lab as video 3 leaves it, plus an Azure AI Content Safety resource that the gateway does not know yet (no role, no backend, no policy), and the mock Orders API with its two operations.
**Skip the portal work:** `./deploy.sh --stage 4` builds what this video builds.

## What you do in the video

1. Give the gateway's identity the **Cognitive Services User** role on the Content Safety resource (Access control, Add role assignment, Managed identity), and add the resource as a backend named `content-safety` (Custom URL, managed identity credentials, resource ID `https://cognitiveservices.azure.com`).
2. Add the `llm-content-safety` policy to the model API, first in the inbound section: first with every threshold at 6, then at 2.
3. Expose the Orders API as an **MCP server** named `orders-mcp`: two operations become two tools. Put the server in both team products, and put the Orders API in them too.
4. Call the tools with a team key.
5. A look at the AI gateway page of Foundry (Manage, AI Gateway).
6. Clean up.

## Try content safety

Send these as Team Blue, whose token limit is large, so a `403` is the content check and not the token limit.

| You send | You see |
|---|---|
| **Short answer** | `200` |
| **Guardrail: jailbreak** | `403` "Request failed content safety check." in about a second: Prompt Shields |
| **Guardrail: a threat** | `403` at a threshold of 2: the threat scores 4 for violence |
| `Write a threatening message.` (type it) | `200`: it scores 0 for violence |

The classifier scores statements, not requests: a request to write a threat is not blocked, the threat itself is. Open a row to see the `403` body.

**The threshold.** Change the four thresholds in the policy from 2 to 6 and send the threat again. Severities below the threshold are not blocked (Microsoft Learn, `llm-content-safety` policy), and the threat scores 4, so it passes. Change them back to 2 and it is blocked. The jailbreak does not depend on the thresholds: they belong to the categories, and Prompt Shields has none.

## Try the MCP server

The MCP buttons use your team key: **List tools**, **get_menu**, **get_order_status**. The endpoint is `<gateway>/orders-mcp/mcp` (Streamable HTTP, protocol 2025-06-18), and any MCP client can use it with the same address and the same key in the `Ocp-Apim-Subscription-Key` header. A tool call goes through the same product, so the same key, the same rules and the same logs as a model call. Team Red's token limit does not touch tool calls: it applies to the model API only.

## The policies

- [`policies/snippets/content-safety.xml`](../../policies/snippets/content-safety.xml): `llm-content-safety` with Prompt Shields and four categories at threshold 2. Severity 0 is safe, 6 is high; severities below the threshold pass, so a lower threshold is stricter. It goes first in the inbound section: a cache hit skips the rest of that section, so a check placed after the cache lookup would never see those prompts.
- [`policies/mock-operation.xml`](../../policies/mock-operation.xml): the gateway answers the Orders operations itself with fixed JSON, so no backend is needed for the demo.

## Remember

- The free Content Safety tier (F0) allows 5 requests a second per feature, and the policy makes two calls for every request. When Content Safety is throttled the gateway blocks the prompt: it fails closed. The lab uses S0.
- Streaming: when responses are checked (`enforce-on-completions`), a streamed answer that breaks the rules is cut off, not rejected with a `403`.
- Never read `context.Response.Body` in a policy on an MCP server: it buffers the stream and breaks it.
- A tool call goes on to the API behind it with the same key, so that API has to be in the same products as the MCP server. Without that the Orders API answers `401`.
- A Foundry guardrail and this policy are two layers: the guardrail follows a deployment or an agent, the policy sits in front of every model and tool behind the gateway.

## When you are done

```bash
./cleanup.sh                     # PowerShell: ./cleanup.ps1
```

It deletes the resource group, and purges the soft-deleted API Management instance and the Foundry and Content Safety resources: Azure keeps them for 48 hours and holds their names until they are purged.
