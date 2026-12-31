#!/usr/bin/env bash
# Sends N requests at the same time and prints how long each one took.
# Usage: ./scripts/load-test.sh [number of requests]   (default: 32)
#
# Needs this running in another terminal:
#   kubectl port-forward svc/vllm 8001:8000
set -euo pipefail

REQUESTS="${1:-32}"
URL="${URL:-http://localhost:8001}"

# max_tokens + ignore_eos force every answer to exactly 200 tokens,
# so every request is the same size and the runs can be compared.
BODY='{"model":"Qwen/Qwen2.5-1.5B-Instruct","messages":[{"role":"user","content":"Explain Docker"}],"max_tokens":200,"ignore_eos":true}'

time seq "$REQUESTS" | xargs -P "$REQUESTS" -I{} \
  curl -sS -f -o /dev/null -w "request {}: %{time_total}s\n" \
  "$URL/v1/chat/completions" \
  -H "Content-Type: application/json" \
  -d "$BODY"
