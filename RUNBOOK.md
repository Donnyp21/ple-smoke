# RUNBOOK — PLE smoke test, route C (prepared, NOT yet fired)

Prepared 2026-11-29 on the prep VM from `google-research/ple` @ `5cf736f`.
Companion docs: `../PLAN.md`, `../PREP-NOTES.md` (§6 = route definitions).
Goal (PLAN.md step 2): run the plan-verify sample through
`uv run python -m kit check` with every stage passing, proving the
toolchain before we write any harness code.

## 0. Where this can run — read first

**Not on the prep VM.** Docker feasibility was tested there on
2026-11-29 and the verdict is **impossible**: the VM's agent sandbox
runs as root inside a user namespace (uid_map `0 131072 65536`) with a
trimmed capability set (no CAP_NET_ADMIN), and `setns(2)` is blocked at
the sandbox level — proven by direct probe (`nsenter` into a netns
created inside a fresh userns still returns EPERM). Consequences, all
reproduced: rootful dockerd dies on iptables/NAT setup; with
`--bridge=none --iptables=false` the daemon starts and image pulls
work, but every container create fails (runc: `join container mntns:
setns: operation not permitted`; crun under the daemon fails the same
way via libnetwork); rootlesskit cannot even write its nested uid_map
(`newuidmap: write to uid_map failed: Operation not permitted`).

Fire this runbook in the **GitHub Codespace** (Donnyp21, 4-core /
16 GB / 64 GB, per PLAN.md §2) or on any normal Docker host. Copy the
whole `smoke/` folder and a clone of `google-research/ple` there.

## 1. What route C is

Local model access without a GCP project: a LiteLLM proxy
(`litellm_config.yaml`) serves the sponsored gateway name
`google-cloud/gemini-3.8-flash`, backed by Roman's Google AI Studio
key. `docs/models.md` explicitly permits any LiteLLM/OpenAI-compatible
proxy that serves those names (PREP-NOTES §6).

The entry under test is `plan-verify-smoke/` — a copy of
`sample_submissions/plan-verify` with **exactly one line changed**
(proven with `diff -r` against the pristine sample):

```diff
-model_api: google-cloud/claude-opus-5-5
+model_api: google-cloud/gemini-3.8-flash
```

No harness code was touched: plan-verify's `serve.py` reads
`MODEL_NAME` from the environment and adapts itself (Gemini gets
reasoning effort `high`, no Claude cache marks). The copy is its own
git repo with a single commit recording this diff, because `kit check`
requires the entry to be a fully committed repo of its own.

**Fidelity caveat:** AI Studio has no `gemini-3.8-flash` id, so the
proxy backs the name with `gemini/gemini-3.5-flash-lite` (the
original stand-in, `gemini-2.5-flash`, is retired for new users).
A green smoke test proves the *toolchain* (build → listen → smoke →
MCP), not the sponsored model's score. Retry the real
`gemini-3.8-flash` backing later — it returned 503s during the
2026-11-29 smoke test.

## 2. The one missing piece: `GEMINI_API_KEY`

Everything is prepared up to Roman's **Google AI Studio API key**
(the key family his Hermes stack uses). It is deliberately **not**
stored on the prep VM (checked 2026-11-29: `GEMINI_API_KEY` /
`GOOGLE_API_KEY` unset, no gcloud/AI Studio config present), and it
must never be committed anywhere.

Roman, on the machine that will run the smoke test:

1. Get the key from your Google AI Studio / Hermes setup.
2. In `smoke/`, copy `local.env.example` to `local.env`.
3. Set `GEMINI_API_KEY=` to the key, and set `MODEL_PROXY_KEY=` and
   `LITELLM_MASTER_KEY=` to the same fresh random value
   (`openssl rand -hex 24`). Keep the `MODEL_PROXY_URL=` line from
   the example as-is (`MODEL_PROXY_URL=http://localhost:4000`) — it
   must stay in `local.env`; the first `kit check` failed only
   because it was missing.

`start_proxy.sh` refuses to start while the key is still the
placeholder, so a forgotten key fails loudly at proxy start, not
halfway through `kit check`.

`HF_TOKEN` is **not** needed for this smoke test (kit's smoke/MCP
tasks are internal). It becomes necessary only for the first
`eval/run.py` baseline (§5) — that is Roman's separate Hugging Face
step (PREP-NOTES §7).

## 3. Setup on the Docker host (Codespace)

From a fresh Codespace (4-core) with this folder copied in next to a
PLE clone — adjust paths if your layout differs:

```bash
# 1. PLE repo + tools (skip if the clone is already here)
git clone https://github.com/google-research/ple
cd ple
curl -LsSf https://astral.sh/uv/install.sh | sh        # if uv is missing
uv tool install harbor==0.20.0 --with websockets

# 2. Entry + env in place (smoke/ sits next to ple/)
cp ../smoke/local.env.example ../smoke/local.env      # then edit per section 2
# plan-verify-smoke/ is already a committed git repo -- nothing to init.

# 3. Start the route C proxy (own terminal/tab; leave it running)
../smoke/start_proxy.sh

# 4. Prove the proxy answers AND the AI Studio backing works
curl -s http://localhost:4000/v1/models -H "Authorization: Bearer $MODEL_PROXY_KEY"
curl -s http://localhost:4000/v1/chat/completions \
  -H "Authorization: Bearer $MODEL_PROXY_KEY" -H 'Content-Type: application/json' \
  -d '{"model":"google-cloud/gemini-3.8-flash","messages":[{"role":"user","content":"say ok"}],"max_tokens":16}'
# Expect a short completion. A 401 = proxy key mismatch; a provider
# error = GEMINI_API_KEY wrong or out of quota.
```

(`MODEL_PROXY_KEY` above = the value you put in `local.env`.)

## 4. The smoke test — first firing command

With the proxy verified (§3 step 4) and Docker up, from the **PLE
repo root**:

```bash
uv run python -m kit check ../smoke/plan-verify-smoke --env-file ../smoke/local.env
```

That single command is the smoke test. Success criteria (PREP-NOTES
§4/§6): stages `submission.yaml → model → files → build → model →
listen → smoke → mcp` all pass. The final `artifacts` stage will
legitimately complain — no dev run exists yet, so there are no
artifacts to validate; that is expected and is **not** a smoke-test
failure. `ready to submit` cannot print until artifacts exist; judge
this run by the stages. Logs land in `~/.cache/plebench/plan-verify/`
if a stage needs a closer look. Before trusting a green result for
the real entry later, do one `--rebuild` pass (evaluation always
builds from scratch; the check caches).

Quick failure map: `model` stage fails → proxy/key (§3 step 4 tells
you which); `build` fails → read `build.log`; `listen` times out →
serve image didn't open the WebSocket in 120 s (`serve.log`);
`mcp` only *warns* if the harness skips MCP tools — a warning is
acceptable, a fail is not.

## 5. After a green smoke test: first one-task baseline

Needs Roman's HF step done first (PREP-NOTES §7) and `HF_TOKEN`
added to `local.env`. Still on the Docker host, proxy running:

```bash
uv run python eval/run.py ../smoke/plan-verify-smoke --tasks wind-diaphragm-shear --env-file ../smoke/local.env
```

`wind-diaphragm-shear` is a deterministic `checks` task (PLAN.md
step 3) — no judge involved. First run downloads the task from the
gated dataset into `~/.cache/plebench/tasks/`. Record score, tokens,
wall-time (PLAN.md Week 1). Add `fire-test-validation-memo`
(rubric, file-based) and one world task such as
`permission-to-operate-memo` (exercises MCP) for the full baseline
trio+1 from PREP-NOTES §5. On the Codespace's 4 cores, runs are
serial — the full-set slot is 6 CPU / 16.25 GB (PREP-NOTES §4).

## 6. What is in this folder

| File | Purpose |
|---|---|
| `plan-verify-smoke/` | The entry under test: pristine plan-verify copy, one-line `model_api` swap, own git repo (1 commit). |
| `litellm_config.yaml` | Route C proxy config: serves `google-cloud/gemini-3.8-flash` (+ bare-id spelling + `-judge` aliases) from `GEMINI_API_KEY`. |
| `local.env.example` | Env template → copy to `local.env`, fill in per §2. `local.env` stays out of every repo. |
| `start_proxy.sh` | Validates `local.env`, then starts LiteLLM on `0.0.0.0:4000` via `uvx`. |
| `RUNBOOK.md` | This file. |

State at preparation time: proxy never started, `kit check` never
run, no eval/task executed, no Codespace created, Kaggle and
Hugging Face untouched. Blockers remaining, in order: (1) a Docker
host — Codespace per PLAN.md; (2) `GEMINI_API_KEY` in `local.env` —
Roman's hand (§2).
