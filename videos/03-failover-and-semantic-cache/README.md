# Video 3: Stay up: failover and semantic caching

**Start from:** `./deploy.sh --stage 2 --with-secondary --with-cache` (the Sweden Central model, the embeddings model and Redis, no pool and no cache policy yet).
**Skip the portal work:** `./deploy.sh --stage 3` builds what this video builds.

## What you do in the video

1. Give the gateway's identity the **Foundry User** role on the Sweden Central model (the wizard gave it on the East US one in video 1).
2. Give the backend the wizard made (`ai-models-ai-endpoint`) a **circuit breaker** rule, and create a second backend for Sweden Central (`swc-ai-endpoint`) with the same rule: one `429` trips it for 30 seconds and it follows the model's `Retry-After`.
3. Put both in a **pool**: East US priority 1, Sweden Central priority 2.
4. Change the API policy to retry on the pool, with a timeout.
5. Run the failover test.
6. Look at the Redis the script made, and what its options mean. Then put it in as the external cache, add the embeddings backend, and add the semantic cache policy.
7. Ask the same question twice, and then in other words.

## The values, if you follow in the portal

| Where | What you enter |
|---|---|
| Backends, `ai-models-ai-endpoint`, Circuit breaker settings | Rule name `trip-on-429`; failure count `1`; failure interval 1 minute; status code range `429` to `429`; trip duration 30 seconds; check the `Retry-After` header: **True (Accept)** |
| Backends, Create new backend | Name `swc-ai-endpoint`; hosting type **Custom URL**; runtime URL `https://<the Sweden Central resource>.services.ai.azure.com/`; the same circuit breaker rule; credentials: **Managed Identity**, system assigned, resource ID `https://cognitiveservices.azure.com/` |
| Backends, **Create new pool** (load-balanced pools) | Name `pool-chat`; both backends; **Customize weight and priority**: East US priority 1, Sweden Central priority 2, weight 1 each |
| API policy | [`backend-pool.xml`](../../policies/snippets/backend-pool.xml): retry (429 or a server error, count 2, `first-fast-retry`) around `set-backend-service` `pool-chat` and `forward-request` with `timeout="20"`. The inbound `set-backend-service` line goes, and so does `<base />` in the backend section |
| External cache | **Deployment + infrastructure**, External cache, Add: the Redis of the script, Use from **Default**. The portal fills in the connection string, but for Azure Managed Redis it writes the port as `undefined`: change it to `10000` (`<host>:10000,password=<access key>,ssl=True,abortConnect=False`). With `undefined` the cache never connects and every request is a MISS |
| Backends, Create new backend | Name `backend-embeddings`; **Custom URL** `https://<the East US resource>.openai.azure.com/openai/deployments/embeddings/embeddings`; no credentials (the policy signs in with the gateway's identity) |
| API policy | [`cache-lookup.xml`](../../policies/snippets/cache-lookup.xml) in the inbound section and [`cache-store.xml`](../../policies/snippets/cache-store.xml) in the outbound section |

## Redis, the options that matter

The script creates it with `infra/modules/redis.bicep`. A semantic cache needs the **RediSearch** module (it can only be added when the cache is created), the **Enterprise** clustering policy (RediSearch works only with it, and it cannot be changed later) and the **NoEviction** eviction policy (the only one RediSearch supports: when the memory is full, a new write fails, so every cached answer has a lifetime). API Management connects with an **access key**: it cannot use Microsoft Entra to reach Azure Managed Redis, and a new cache starts with access keys off.

## Try the failover

Pick **Team Blue** and press **Failover run** (130 requests, 8 a second). The colour strip: blue is East US, purple is Sweden Central, red is `503`.

| You see | Why |
|---|---|
| East US answers first (about 57 requests) | It is the priority 1 member |
| Sweden Central takes over, and no request fails | East US answered `429`, its breaker tripped, the retry went to the next member |
| At the end `503` with a `Retry-After`, and no body | Both models are at their capacity and both breakers are open |
| Half a minute later East US answers again | The trip lasted 30 seconds |

Do the failover **before** the cache is on. A cached answer never reaches a model, so it hides the failover. Wait about two and a half minutes between runs: each deployment refills at about 50 requests a minute and the breakers need 30 seconds to close (and once the cache is on, the repeated questions would be hits).

## Try the cache

Choose **Cache: capital of France**, send it, send it again, then send **the same question, reworded**.

| You see | Why |
|---|---|
| The first call takes two to three seconds and the **Cache** column says `MISS` | The model answered |
| The second call takes about half as long and says `HIT`, and the strip turns cyan | The answer came from Redis. The gateway adds the `x-cache` header: see the policy below |
| The reworded question is a `HIT` as well | Its embedding is close enough: `score-threshold="0.15"` (lower is stricter) |
| `Tokens` shows 0 and `Left` does not fall on a hit | A hit does not reach the model, is not counted by the token limit and has no token metric |
| The same question as the other team is a `MISS` | One cache per team and per operation: `vary-by` the subscription and the operation |

## The policies

- [`policies/snippets/backend-pool.xml`](../../policies/snippets/backend-pool.xml): the pool, `retry` and the `forward-request` timeout. A model that hangs is worse than one that fails: after 20 seconds the gateway gives up and retries.
- [`policies/snippets/cache-lookup.xml`](../../policies/snippets/cache-lookup.xml) and [`cache-store.xml`](../../policies/snippets/cache-store.xml): the semantic cache. One cache per team **and per operation** (`vary-by` the subscription and the operation). A `set-variable` after the lookup runs only on a miss, and `cache-store` turns it into the `x-cache: HIT` or `MISS` header, because a cached answer otherwise looks exactly like a fresh one (it even keeps the region header of the first answer).
- The breaker, the backends and the pool as Bicep: `infra/modules/apim-gateway.bicep`.

## Remember

- **The cache key is the meaning of the prompt plus `vary-by`, nothing else.** Anything that changes the answer must be in `vary-by`. We found this by accident: a Responses API call and a chat completion with the same sentence shared one entry, and a chat client was handed a Responses-shaped body. The model name and parameters such as `max_completion_tokens` are not in the key either.

- A cached answer can be stale or wrong. Keep the threshold strict and the lifetime short for anything that changes.
- The cache costs an embeddings call on every request and a little Redis time.
