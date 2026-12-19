# Video 1: Put a gateway in front of your AI models

**Start from:** `./deploy.sh --stage 0` (monitoring, the East US model; the model's keys are still on).
**Skip the portal work:** `./deploy.sh --stage 1` builds what this video builds.

## What you do in the video

1. Create an API Management instance, **Basic v2**, in East US, with a system-assigned managed identity.
2. Create two products, **Team Red** and **Team Blue**.
3. Import the model deployment with the **Microsoft Foundry** wizard: base path `ai`, client compatibility **Azure OpenAI v1**, both products ticked.
4. Read what the wizard built: the API, the one-line policy, the backend and the role it gave the gateway.
5. Add the line the wizard does not write, so the caller's key is not passed on to the model.
6. Create a key (a subscription) for each product.
7. Call the model through the gateway as each team with the live view.
8. Switch the model's own keys off (the Foundry resource, Properties, **Allow API key based authentication**: Disabled), so the gateway is the only way in.

## Try it

```bash
python3 client/app.py          # http://localhost:8000, Team Red and Team Blue, press Send
```

| You do | You see |
|---|---|
| Send as Team Red | `200`, `East US`, the tokens used |
| Call with no key, or a wrong key | `401` |
| Call the model directly with its old key, after the keys are off | `403`: "Key based authentication is disabled for this resource." (a made-up key gets `401`) |

## What the wizard builds

- **The API** at `https://<gateway>/ai/openai/v1/chat/completions` (the base path you typed, then the route of the mode you chose). Its key header is `api-key`. The lab keeps the three operations the videos use; the wizard imports 61.
- **The backend** `ai-models-ai-endpoint`: the model's address (`https://<resource>.services.ai.azure.com/`) and the gateway's **managed identity** as the credential. That is where the keyless sign-in lives. See `infra/modules/apim-gateway.bicep`.
- **The policy** [`policies/api-policy.xml`](../../policies/api-policy.xml): one line from the wizard, `set-backend-service`, pointing at that backend ([`snippets/backend-single.xml`](../../policies/snippets/backend-single.xml)), and one line of your own.
- **The role**: the wizard gives the gateway's identity the **Foundry User** role on the model resource (the wizard's text and older docs call it "Azure AI User"). `infra/modules/roles.bicep` shows the assignment. Nothing else is needed: a gateway with only this role called the model successfully.

## The line the wizard does not write

```xml
<set-header name="api-key" exists-action="delete" />
```

Without it, the team's gateway key travels on to the model: API Management forwards the key header to the backend unless you remove it.

## Calling the gateway from code

The wizard offers three client compatibility modes. Pick the one that matches your client:

| Mode | URL | Client |
|---|---|---|
| Azure OpenAI | `…/ai/openai/deployments/{deployment}/chat/completions?api-version=…` | `AzureOpenAI(azure_endpoint="<gateway>/ai", api_key=KEY, api_version=…)` |
| Azure AI | `…/ai/models/chat/completions?api-version=…` | any HTTP client; the model is in the body |
| Azure OpenAI v1 (this series) | `…/ai/openai/v1/chat/completions` | `OpenAI(base_url="<gateway>/ai/openai/v1", default_headers={"api-key": KEY})` |

`OpenAI(api_key=KEY)` on its own gets a `401`: that client sends `Authorization: Bearer`, and the gateway reads the `api-key` header.

`client/sdk-demo.py` calls the gateway the three ways and prints what each one gets (`pip install openai`, then `python3 client/sdk-demo.py red`):

```
OpenAI(api_key=KEY)                        401  AuthenticationError
OpenAI(default_headers={"api-key": KEY})   200  'Fresh bread warms the soul.'
AzureOpenAI(azure_endpoint=<gateway>/ai)   404  NotFoundError
```

## Remember

- The all-access key that API Management creates is for the test console. Give clients a product key.
- A policy on a product does not apply to a key whose scope is one API or all APIs, and the **new subscription** panel defaults to **All APIs**. Choose **Product** when you add the key (video 2 puts the limits on the products).
- The wizard runs its steps in your browser (identity, role, backend, then the API). Keep the tab open until it says it finished.
- Taking a role away does not cut the gateway off at once: calls kept working for more than 13 minutes in our test.
