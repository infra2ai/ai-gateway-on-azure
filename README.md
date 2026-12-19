# AI Gateway on Azure: lab and demo code

The code behind the **AI Gateway on Azure** series on the Infra2AI channel. Four videos, one lab. You put Azure API Management in front of an Azure AI Foundry model and add one control per video: keyless access, token limits, failover and caching, content safety and tools.

In the videos we only work on the gateway. Everything around it comes from the scripts in this folder, so you can build the same lab and follow along.

## The lab, video by video

| Video | What you add to the gateway | `--stage` |
|---|---|---|
| 1 | The model behind API Management: an API for it, keyless access with a managed identity, one product and key per team | 1 |
| 2 | Token limits (429 per minute, 403 per hour), token metrics per team, a chargeback query | 2 |
| 3 | A second region, a backend pool with circuit breaker and timeout, a semantic cache | 3 |
| 4 | Content safety, an MCP server, and where each control belongs | 4 |

A stage is the lab as it stands at the **end** of that video. To start at video N, deploy stage N-1, and for videos 3 and 4 add the parts that video uses but does not build on camera (see the notes in `videos/`). Stage 0 is what the videos do not build on camera: monitoring and the model, and no gateway yet.

## What you need

- An Azure subscription where you can create resources and role assignments (Owner on the resource group is enough). These resource providers must be registered: `Microsoft.ApiManagement`, `Microsoft.CognitiveServices`, `Microsoft.Cache`, `Microsoft.Insights` and `Microsoft.OperationalInsights`. Owner on the subscription registers them for you the first time.
- [Azure CLI](https://learn.microsoft.com/cli/azure/install-azure-cli) signed in with `az login` (tested with 2.76) and Bicep (`az bicep install`, tested with 0.48).
- Python 3.9 or newer for the live view. It uses the standard library only, so there is nothing to install.
- Model quota in your subscription: `gpt-5.4-nano` (Global Standard) 100 units, 50 for each of the two regions, and `text-embedding-3-small` 50 units. One unit is 1,000 tokens per minute. The usage list reports Global Standard usage for the whole subscription (the same total for every region), so a second lab in the same subscription needs another 100. See what you have left:

  ```bash
  az cognitiveservices usage list -l eastus --query "[?contains(name.value,'gpt-5.4-nano') || contains(name.value,'text-embedding-3-small')].{name:name.value, used:currentValue, limit:limit}" -o table
  ```

## Quick start

```bash
az login
./deploy.sh                      # the whole lab, stage 4: about 10 minutes, Redis is the slow part. PowerShell: ./deploy.ps1
python3 client/app.py            # the live view: http://localhost:8000
```

```bash
./deploy.sh --stage 0            # the starting point of video 1
./deploy.sh --stage 1            # the starting point of video 2
./deploy.sh --stage 2 --with-secondary --with-cache    # the starting point of video 3
./deploy.sh --stage 3 --with-safety --with-orders      # the starting point of video 4
./deploy.sh --help               # all options
```

`deploy.sh` also writes `client/config.json` with the gateway address and the two team keys. The file is in `.gitignore`: do not commit it.

## The live view

A small page that sends requests through the gateway so you can see what each control does.

- **Send as** Team Red or Team Blue. Each team has its own key, its own token limit and its own counters.
- **Prompt** presets for the demos: a short answer, a cache pair (same question, reworded), a long answer, and two guardrail prompts. A `{topic}` in a prompt becomes a different subject every time, so a cache cannot answer for the model.
- **Burst** sends many requests at once: this is how you hit a token limit.
- **Failover run** sends 130 different questions at 8 a second. Use Team Blue, whose limit is large enough. The colour strip shows East US in blue, Sweden Central in purple and cache hits in cyan; 429, 403 and 5xx have their own colours. The cache keeps answers for two minutes, so wait before you run it twice.
- The **Cache** column says `HIT` or `MISS` from stage 3 on: the gateway adds an `x-cache` header, because a cached answer looks exactly like a fresh one otherwise.
- **MCP server** lists the tools of the Orders MCP server and calls them with your team key.

If you prefer a command line: `./scripts/ask.sh red "Reply with five words."` (PowerShell: `./scripts/ask.ps1 red "..."`) prints the status line, the headers and the answer.

## What is in this folder

```
infra/          Bicep: main.bicep builds the stage you ask for, modules/ holds the pieces
policies/       The policy XML the videos show: api-policy.xml and snippets/ (the lines you add each video),
                product-token-limit.xml (the per-team limit), mock-operation.xml (the demo Orders API)
client/         The live view (app.py, index.html) and sdk-demo.py, the OpenAI Python client called three ways (video 1)
scripts/        ask.sh and ask.ps1: one request through the gateway, with headers
                repair.sh and repair.ps1: save the embeddings backend again (see "A 500 right after deploying")
videos/         Notes for each video: what to open, what to run, what to expect
deploy.sh|.ps1  Build the lab        cleanup.sh|.ps1  Delete it, and purge the names it used
```

## Cost

The lab costs about **$5 a day** while it runs, nearly all of it API Management (Basic v2, about $0.21 an hour in East US). The Redis cache adds about $0.016 an hour. Content Safety (S0, $0.375 per 1,000 text records) and the model tokens add cents for the whole series. These are East US list prices from October 2026: check the pricing pages for yours.

When you are done, delete it:

```bash
./cleanup.sh                     # PowerShell: ./cleanup.ps1
```

It deletes the resource group and then purges the soft-deleted API Management and Foundry resources. Azure keeps a deleted resource for 48 hours and will not let you reuse its name until it is purged.

## Good to know

- **Keys.** The gateway signs in to the model with its managed identity (set on the backend, with the **Foundry User** role on the model), and the model's own keys are switched off (`disableLocalAuth`). The only way in is through the gateway, with a team key sent in the `api-key` header. The live view and the helper scripts call `/ai/openai/v1/chat/completions`, the URL the Foundry wizard makes with base path `ai` and the Azure OpenAI v1 mode.
- **Token limits and caching.** The limit sits on each team's product and counts calls to the model API only, so the MCP server is not throttled by it. An answer served from the cache does not use tokens, does not count against the limit and does not appear in the token metrics.
- **Content Safety tier.** The lab uses S0. The free tier (F0) allows about 5 calls a second and the gateway makes two calls for each request, so it blocks harmless traffic once you send more than a couple of requests a second.
- **Every request is a MISS.** If you connected Redis in the portal, look at the port in the connection string: for Azure Managed Redis the portal fills in `undefined`, and the cache never connects (the policy does not fail, it only never hits). The string must be `<name>.<region>.redis.azure.net:10000,password=<access key>,ssl=True,abortConnect=False`. Edit the cache under **External cache** and fix the port. The scripts write the right string.
- **A 500 right after deploying.** Once, a freshly deployed gateway answered 500 to every model call, and Application Insights showed `Backend with id 'backend-embeddings' could not be found` although the backend existed: the running gateway had not picked it up. Saving the backend again fixed it. `deploy.sh` asks the gateway one question at the end and does this for you if it sees a 500; to do it yourself run `./scripts/repair.sh` (PowerShell: `./scripts/repair.ps1`). It only changes the backend's description.
- **Model retirement.** `gpt-5.4-nano` retires on 21 September 2027. Change `chatModel` and `chatModelVersion` in `infra/main.bicep` if you build the lab later.
