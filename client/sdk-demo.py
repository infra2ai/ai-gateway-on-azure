"""Calls the gateway from the OpenAI Python SDK, three ways, and prints what each one gets.

    pip install openai
    python3 sdk-demo.py            # as Team Red (the first team in config.json)
    python3 sdk-demo.py blue       # as Team Blue

The gateway's model API (Microsoft Foundry wizard, client compatibility "Azure OpenAI v1") reads the team's key from the
api-key header, and its route is /ai/openai/v1/chat/completions. Which client works depends on that:

  1. OpenAI(api_key=KEY)                  the SDK sends "Authorization: Bearer KEY", the gateway looks for api-key: 401
  2. OpenAI(default_headers={"api-key"})  the key in the header the gateway reads: works
  3. AzureOpenAI(azure_endpoint=...)      builds /openai/deployments/<name>/chat/completions, a route the v1 mode does not have: 404
"""
import json
import os
import sys

import openai
from openai import AzureOpenAI, OpenAI

here = os.path.dirname(os.path.abspath(__file__))
with open(os.path.join(here, "config.json"), encoding="utf-8") as f:
    config = json.load(f)

team = (sys.argv[1] if len(sys.argv) > 1 else "red").lower()
key = config["teams"][team]["key"]
gateway = config["gateway"].rstrip("/")
base = gateway + config["chatPath"].split("/chat/completions")[0]      # https://<gateway>/ai/openai/v1
model = config.get("model", "chat")
messages = [{"role": "user", "content": "Reply with exactly five words about bread."}]


def attempt(label, make_client):
    try:
        client = make_client()
        reply = client.chat.completions.create(model=model, messages=messages, max_completion_tokens=60)
        text = (reply.choices[0].message.content or "").strip().replace("\n", " ")
        if len(text) > 40:
            text = text[:39] + "…"
        print(f"{label:<42} 200  {text!r}")
    except openai.APIStatusError as e:
        print(f"{label:<42} {e.status_code}  {type(e).__name__}")
    except openai.APIConnectionError as e:
        print(f"{label:<42} no answer: {e}")


print(f"gateway {gateway}, team {team}")
attempt("OpenAI(api_key=KEY)", lambda: OpenAI(base_url=base, api_key=key, max_retries=0))
attempt('OpenAI(default_headers={"api-key": KEY})',
        lambda: OpenAI(base_url=base, api_key="not-used", default_headers={"api-key": key}, max_retries=0))
attempt("AzureOpenAI(azure_endpoint=<gateway>/ai)",
        lambda: AzureOpenAI(azure_endpoint=gateway + "/ai", api_key=key, api_version="2025-03-01-preview", max_retries=0))
