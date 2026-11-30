#!/usr/bin/env bash
# Start the route C LiteLLM proxy (serves google-cloud/gemini-3.8-flash
# backed by the AI Studio key in local.env). Run from anywhere; it
# locates its own folder. First run downloads the litellm package via
# uv -- allow a few minutes. Leave it running in its own terminal /
# Codespace tab while kit check or eval runs.
set -euo pipefail
DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

if [ ! -f "$DIR/local.env" ]; then
  echo "local.env not found in $DIR" >&2
  echo "Copy local.env.example to local.env and fill it in first (see RUNBOOK.md section 3)." >&2
  exit 1
fi

set -a
# shellcheck disable=SC1091
. "$DIR/local.env"
set +a

if [ "${GEMINI_API_KEY:-}" = "" ] || [ "${GEMINI_API_KEY:-}" = "MISSING_SEE_RUNBOOK_SECTION_2" ]; then
  echo "GEMINI_API_KEY is not set in local.env -- the proxy would start but every model call would fail." >&2
  echo "Roman: paste your Google AI Studio key into local.env (RUNBOOK.md section 2)." >&2
  exit 1
fi
if [ "${LITELLM_MASTER_KEY:-}" = "" ] || [ "${LITELLM_MASTER_KEY:-}" = "REPLACE_ME" ]; then
  echo "LITELLM_MASTER_KEY / MODEL_PROXY_KEY not set in local.env. Generate one with: openssl rand -hex 24" >&2
  exit 1
fi

# Plain http on localhost is required: the serve container reaches the
# proxy as host.docker.internal, where TLS rarely verifies
# (PREP-NOTES section 6, point 4).
exec uvx --with 'litellm[proxy]' litellm --config "$DIR/litellm_config.yaml" --host 0.0.0.0 --port 4000
