# Nextcloud AI Platform — Setup & Operations Guide

> Reflects the live deployment as of 2026-12-23.
> Nextcloud 35.0.4 (AIO), app_api 35.0.0, context_chat 5.6.0, assistant 4.3.0,
> integration_openai 6.0.1, Context Chat Backend 5.6.0-cuda, Ollama, Speaches (STT/TTS),
> NVIDIA Tesla P40 24 GiB.

---

## Overview

```
 Nextcloud AIO (VM 121–124)                        GPU VM 120 (aiplatform, 192.168.1.120)
 ┌──────────────────────────┐   AppAPI (LAN)      ┌──────────────────────────────────────┐
 │ app_api  manual_install  │ ──────────────────▶ │ CCB ncX  :1003x  (5.6.0-cuda, GPU)   │
 │ context_chat             │ ◀────────────────── │   NEXTCLOUD_URL=http://<domain>:11000│
 │ integration_openai       │   callbacks (LAN)   │   extra_hosts <domain> → NC VM IP    │
 │ assistant                │ ──────────────────▶ │ Ollama :11434 (gemma3:12b, qwen3:8b) │
 │                          │   /v1 (LAN)         │ Speaches :8000 (Whisper, Piper)      │
 └──────────────────────────┘                     └──────────────────────────────────────┘
```

All traffic between Nextcloud and the GPU VM stays inside the LAN. Nothing goes through
Nginx Proxy Manager or the public internet:

- Nextcloud → CCB: AppAPI daemon `manual_install` points to `192.168.1.120`.
- CCB → Nextcloud: `NEXTCLOUD_URL=http://<domain>:11000` (the AIO Apache port, plain HTTP).
  `extra_hosts` in compose resolves `<domain>` to the Nextcloud VM's LAN IP, so the
  Host header still matches `trusted_domains`.
- Nextcloud → Ollama: `integration_openai` service URL `http://192.168.1.120:11434/v1`.
- Nextcloud → Speaches: `integration_openai` service URL `http://192.168.1.120:8000/v1`.

| Instance | Domain | NC VM | CCB container | CCB host port |
|---|---|---|---|---|
| NC1 (DPSG) | cloud.dpsg-bruenninghausen.de | VM 121 / 192.168.1.121 | `nc_app_context_chat_backend_nc1` | 10034 |
| NC2 (Wueblu) | cloud.wueblu.com | VM 122 / 192.168.1.122 | `nc_app_context_chat_backend_nc2` | 10035 |
| NC3 (Test) | test.dpsg-bruenninghausen.de | VM 123 / 192.168.1.123 | `nc_app_context_chat_backend_nc3` | 10036 |
| NC4 (Vogt) | vogt-cloud.de | VM 124 / 192.168.1.124 | `nc_app_context_chat_backend_nc4` | 10037 |

Every CCB listens on port 10034 inside its container; only the host port differs.

---

## Phase 1 — GPU VM prerequisites

- **CPU type `host`** in Proxmox for VM 120. The CCB embedding server (llama.cpp) needs AVX2;
  the default `kvm64` CPU type does not expose it.
- **GPU passthrough** of the Tesla P40 and the NVIDIA Container Toolkit:

  ```bash
  ssh manager@192.168.1.120
  nvidia-smi
  docker run --rm --gpus all nvidia/cuda:12.2.2-runtime-ubuntu22.04 nvidia-smi
  ```

- **Compose project location:** `/home/manager` (project name `manager`), with
  `docker-compose.yml`, an optional `docker-compose.override.yml` and `env/nc{1..4}.env`.
  The file in this repo is the merged reference version.

---

## Phase 2 — Ollama

```bash
cd ~
docker compose up -d ollama
docker exec ollama ollama pull gemma3:12b   # text generation, Context Chat answers
docker exec ollama ollama pull qwen3:8b     # tool calling ("Chat mit Tools" / Context Agent)
curl http://localhost:11434/api/tags
```

`OLLAMA_CONTEXT_LENGTH=16384` is set in compose. Context Chat sends prompts of
~11–12k tokens; with Ollama's default context they would be truncated.

`OLLAMA_KEEP_ALIVE=30m` and `OLLAMA_MAX_LOADED_MODELS=1` are set as well. With the default
5-minute keep-alive Ollama reloaded the model from disk for almost every request (568 GB read
in a few days). One model at a time leaves VRAM for Speaches and the CCB embedding servers;
switching between `gemma3:12b` and `qwen3:8b` costs one reload.

### Model choice on the Tesla P40

The current Ollama build (llama.cpp runner) crashes on the P40 with models whose
**embedding length is above 4096**:

```
ggml_cuda_op_rms_norm_fused → CUDA error: too many resources requested for launch
```

This happens at model load regardless of context size, batch size or the number of GPU layers.
Check a model before using it:

```bash
curl -s http://localhost:11434/api/show -d '{"model":"<name>"}' | grep -o '"[a-z0-9]*\.embedding_length":[0-9]*'
```

| Model | Embedding length | Works on P40 | Notes |
|---|---|---|---|
| `gemma3:12b` | 3840 | yes | **Text model.** ~7.8 GiB VRAM at 16k context; capabilities: completion, vision (no tools) |
| `qwen3:8b` | 4096 | yes | **Tool-calling model.** ~7.0 GiB VRAM; capabilities: completion, tools, thinking |
| `mixtral:8x7b` | 4096 | yes | Works, but 26 GB, slower and worse German than gemma3:12b; removed |
| `mistral-nemo:12b` | 5120 | **no** | CUDA crash |
| `gemma3:27b` | 5376 | **no** | CUDA crash (CPU only) |
| `qwen3.8` | 5120 | **no** | CUDA crash |

Measured on the P40 with a full Context Chat prompt (~11.5k tokens): `gemma3:12b` processes
~500 tokens/s and generates ~20 tokens/s, so one Context Chat answer takes **25–30 s**
(35–45 s while the backends are indexing).

---

## Phase 3 — Context Chat Backend (per instance)

### 3.1 Env file

`env/ncX.env` (template, see `env/` in this repo):

```dotenv
APP_ID=context_chat_backend
APP_VERSION=5.6.0
APP_HOST=0.0.0.0
APP_PORT=10034
APP_SECRET=<openssl rand -hex 32>
APP_PERSISTENT_STORAGE=/nc_app_context_chat_backend_data
NEXTCLOUD_URL=http://<domain>:11000
NVIDIA_VISIBLE_DEVICES=all
NVIDIA_DRIVER_CAPABILITIES=compute
CUDA_VISIBLE_DEVICES=0
CC_DOWNLOAD_MODELS_FROM_HF=true
```

- `APP_VERSION` must match the `version` used at registration (5.6.0).
- Never commit the real `APP_SECRET`. Generate one per instance with `openssl rand -hex 32`.

### 3.2 Compose service

Image `ghcr.io/nextcloud-releases/context_chat_backend:5.6.0-cuda` (the `-cuda` tag runs the
embedding server on the GPU), plus the NVIDIA device reservation and `extra_hosts`:

```yaml
  context-chat-nc3:
    image: ghcr.io/nextcloud-releases/context_chat_backend:5.6.0-cuda
    container_name: nc_app_context_chat_backend_nc3
    restart: unless-stopped
    ports:
      - "10036:10034"
    env_file: ./env/nc3.env
    extra_hosts:
      - "test.dpsg-bruenninghausen.de:192.168.1.123"
    volumes:
      - ccb_nc3_data:/nc_app_context_chat_backend_data
    deploy:
      resources:
        reservations:
          devices:
            - driver: nvidia
              count: all
              capabilities: [gpu]
```

```bash
docker compose up -d context-chat-nc3
docker logs -f nc_app_context_chat_backend_nc3
```

Until the app is registered in Nextcloud, the log shows
`App is disabled, request processing thread will sleep` — that is expected.

### 3.3 Chunk size (do this before the first indexing)

The embedding model reads at most 512 tokens per chunk. The default `embedding_chunk_size: 2000`
(characters) often exceeds that, so the tail of a chunk is ignored. Use 1000:

```bash
C=nc_app_context_chat_backend_nc3
F=/nc_app_context_chat_backend_data/config.yaml
docker exec $C sed -i 's/^embedding_chunk_size: .*/embedding_chunk_size: 1000/' $F
docker exec $C grep '^embedding_chunk_size' $F
docker restart $C
```

`config.yaml` is created in the volume on first start from the image's `config.gpu.yaml`.
If you change the chunk size after indexing, run `context_chat:wipe --force --reindex` (Phase 5).

> If a volume was first created by a non-CUDA image, it contains a CPU config. Remove the volume
> before switching to the `-cuda` image (`docker compose rm -sf <service>` and `docker volume rm manager_ccb_ncX_data`).

---

## Phase 4 — Nextcloud (on each NC VM)

```bash
OCC="docker exec -u 33 nextcloud-aio-nextcloud php occ"
```

### 4.1 Apps

```bash
$OCC app:enable app_api context_chat assistant integration_openai
$OCC app:list | grep -E 'app_api|context_chat|assistant|integration_openai'
```

After a Nextcloud major upgrade, AIO may leave apps disabled
(`app_api: 35.0.0 (installed 33.0.0)`, and `There are no commands defined in the "app_api" namespace`).
`app:enable` upgrades and re-enables them.

> **⚠️ AIO disables AppAPI on every container start** unless *HaRP* or the *Docker Socket Proxy*
> is enabled in the AIO interface (`Containers/nextcloud/entrypoint.sh`: with neither enabled and
> `REMOVE_DISABLED_APPS=yes`, it runs `occ app:disable app_api`). The nightly AIO backup/update
> restarts the containers, so Context Chat stops working overnight.
>
> **Fix:** enable **HaRP** in the AIO interface (`https://<NC VM IP>:8080` → Optional containers).
> AIO then keeps AppAPI enabled. The HaRP container and its `harp_aio` daemon are not used by
> Context Chat; the backend keeps running through `manual_install`.
> Alternative: start the AIO mastercontainer with `NEXTCLOUD_KEEP_DISABLED_APPS=true`.

### 4.2 Deploy daemon

```bash
$OCC app_api:daemon:list | grep -q manual_install || \
  $OCC app_api:daemon:register --net host manual_install "Manual Install" manual-install http 192.168.1.120 https://<domain>
```

### 4.3 Register the backend

Show the secret on VM 120 (`grep '^APP_SECRET' ~/env/ncX.env`) and paste it at the prompt —
don't put it in shell history or chat:

```bash
read -rsp 'APP_SECRET: ' S; echo
```

```bash
PORT=10036   # 10034 NC1, 10035 NC2, 10036 NC3, 10037 NC4
$OCC app_api:app:unregister context_chat_backend --force
$OCC app_api:app:register context_chat_backend manual_install --wait-finish --json-info \
  "{\"appid\":\"context_chat_backend\",\"name\":\"Context Chat Backend\",\"daemon_config_name\":\"manual_install\",\"version\":\"5.6.0\",\"secret\":\"$S\",\"port\":$PORT}"
unset S
$OCC app_api:app:list            # context_chat_backend ... 5.6.0 [enabled]
$OCC context_chat:stats | head   # Context Chat Backend reachable: Yes
```

`setup-nextcloud.sh` does 4.1–4.3 in one go.

### 4.4 integration_openai → Ollama

**Administration settings → Assistant → OpenAI and LocalAI integration**:

- Service URL: `http://192.168.1.120:11434/v1`, service name `Ollama`, no API key
- Text models to publish: `gemma3:12b`, `qwen3:8b`
- Disable image generation, transcription and text-to-speech for this service (Ollama can't do them)

**Administration settings → Assistant → Task providers:**

| Task types | Provider |
|---|---|
| Text erstellen, Chat, Zusammenfassen, Übersetzen, Überschrift, Themen, Umformulieren, Verbessern, Kontext schreiben, Emoji, Ton ändern, Korrekturlesen, Absätze neu formatieren, Bilder analysieren, Texterkennung | `gemma3:12b (Ollama)` |
| Chat mit Tools, Chatte mit Tools, die Anhänge verwenden | `qwen3:8b (Ollama)` |
| Context Chat, Context Chat search | Context Chat |
| Audio transkribieren, Untertitel erzeugen | `deepdml/faster-whisper-large-v3-turbo-ct2 (speaches)` |
| Sprache erstellen | `speaches-ai/piper-de_DE-thorsten-medium (speaches)` |
| Audio übersetzen | Assistent |

Context Chat generates its answers through the **Text erstellen** (`core:text2text`) provider,
so that one must point to a working model.

> **Provider cache:** Nextcloud caches the provider selection for several minutes (observed 5–8 min).
> Tests right after a change may still use the old provider. Wait before concluding anything.

NC4 (Vogt) additionally keeps an OpenAI service (s1) without API key; it is still the provider for image
generation, tool chat, image analysis and OCR there (those tasks fail until a key is added). The
Ollama service is s2 and only provides text generation; audio runs on Speaches (see Speech below).

---

## Phase 5 — Indexing

Background jobs do the indexing; AIO runs `cron.php` every 5 minutes, no extra crontab is needed.

```bash
$OCC context_chat:stats                      # progress, queue sizes, backend reachability
$OCC context_chat:reindex                    # schedule a re-index of all providers
$OCC context_chat:wipe --force --reindex     # delete the vector DB and queues, then re-index
$OCC context_chat:search <user> "<query>"    # check retrieval without the LLM
```

There is no `context_chat:scan` in 5.x.

The first indexing of a large instance takes hours (NC2: ~43k files, NC4: ~11k files).
Answers are slower during that time because the embedding servers share the GPU with Ollama.
To pause one instance: `docker stop nc_app_context_chat_backend_ncX`; the queue in Nextcloud is kept.

**Retrieval quality tips**

- Skeleton files (`Nextcloud Manual.pdf`, sample `.odt`/`.ods`) add noise; delete them in admin/test accounts.
- Conflicting documents produce conflicting answers — the model picks whichever chunk ranks higher.

---

## Phase 6 — Verify

```bash
bash verify.sh          # on VM 120
```

In Nextcloud: Assistant → **Kontext-Chat → Context Chat**, ask a question about an indexed document.
The answer lists the source files underneath.

API smoke test (logged-in browser console on the NC instance):

```js
fetch('/ocs/v2.php/taskprocessing/schedule?format=json', {method: 'POST',
  headers: {'OCS-APIRequest': 'true', requesttoken: OC.requestToken, 'Content-Type': 'application/json'},
  body: JSON.stringify({type: 'core:text2text', appId: 'smoke', input: {input: 'Sag nur: Hallo'}})})
```

---

## Speech — Speaches (speech-to-text, text-to-speech)

The Assistant's **Audio übersetzen** (`core:audio2audio:translate`) chains three providers:
speech-to-text → **Übersetzen** (gemma3:12b) → text-to-speech. Without STT/TTS providers Nextcloud
logs on every request:

```
Failed to get a provider for the speech-to-text task type
Failed to set up TaskProcessing provider OCA\Assistant\TaskProcessing\AudioToAudioTranslateProvider
```

(The message says speech-to-text, but that code path actually looks up the **text-to-speech** provider.)
Ollama can do neither, so a shared [Speaches](https://github.com/speaches-ai/speaches) container on
VM 120 serves both via the OpenAI API.

### On VM 120

Service `speaches` in compose (image `latest-cuda-12.6.3`, port 8000, `WHISPER__COMPUTE_TYPE=int8`
because the P40 has no fast FP16). Download the models once:

```bash
docker compose up -d speaches
curl -X POST http://localhost:8000/v1/models/deepdml/faster-whisper-large-v3-turbo-ct2
curl -X POST http://localhost:8000/v1/models/speaches-ai/piper-de_DE-thorsten-medium
curl -s http://localhost:8000/v1/audio/speech -H 'Content-Type: application/json' \
  -d '{"model":"speaches-ai/piper-de_DE-thorsten-medium","voice":"default","input":"Hallo, das ist ein Test.","response_format":"wav"}' -o /tmp/t.wav
curl -s http://localhost:8000/v1/audio/transcriptions -F file=@/tmp/t.wav \
  -F model=deepdml/faster-whisper-large-v3-turbo-ct2      # → {"text":"Hallo, das ist ein Test."}
```

Whisper large-v3-turbo (int8) needs ~1.5 GiB VRAM, Piper very little; both unload after 5 minutes
idle (`STT_MODEL_TTL`/`TTS_MODEL_TTL`). Piper ignores the `voice` parameter, the voice is the model.
Other German voices: `piper-de_DE-thorsten-high`, `-kerstin-low`, `-ramona-low`. Piper voices are
single-language: an English translation is read with German pronunciation.

### In each Nextcloud

**Administration settings → Assistant → OpenAI and LocalAI integration → Connect a service**:

- Service URL `http://192.168.1.120:8000/v1`, service name `speaches`, no API key
- Disable text generation and image generation for this service
- *Refresh model list*, then transcription model `deepdml/faster-whisper-large-v3-turbo-ct2`,
  speech model `speaches-ai/piper-de_DE-thorsten-medium`

The settings form saves each field separately and a save can overwrite a checkbox changed a moment
earlier — reload the page and check that the service shows only *Audio-Transkription, Text zu Sprache*.

Then set the task providers (table in 4.4). Notes:

- **Audio übersetzen → Assistent** needs the **Assistant app** enabled. integration_openai's own
  audio-translate provider runs all three steps on a single service, so it cannot combine Speaches
  with Ollama.
- The Ollama service must not publish transcription/TTS models (Ollama can't do audio; NC1 had a
  leftover `gemma3:27b` there).
- After changing providers the task-processing worker keeps the old provider for a few minutes;
  the first tasks can fail or wait ~2 min.

AIO runs a dedicated `occ taskprocessing:worker`, so tasks normally start within a second. Measured:
TTS 1–2 s, transcription of a short sentence ~5 s, audio translation de → en 13–24 s.

---

## Home Assistant (optional)

Home Assistant's Ollama integration needs a model with tool support: use `qwen3:8b`
(URL `http://192.168.1.120:11434`).

---

## Common Issues

| Symptom | Cause / Fix |
|---|---|
| `There are no commands defined in the "app_api" namespace` | App disabled after NC upgrade → `occ app:enable app_api context_chat` |
| Context Chat stops every night, `Context Chat Backend reachable: No`, log shows `failed to create instance of background job: OCA\AppAPI\…` | AIO disabled AppAPI on container restart → enable HaRP in the AIO interface (see 4.1), then `occ app:enable app_api` |
| `Context Chat Backend reachable: No` | Wrong secret/port at registration, container down, or `NEXTCLOUD_URL` not reachable from the container. Re-register (4.3). |
| Text tasks fail with `model '<x>' not found` | Provider points to a model that is no longer in Ollama → change provider (4.4), wait for the cache |
| Tool chat fails | Provider model has no `tools` capability (e.g. `gemma3:12b`) → use `qwen3:8b` |
| Ollama crashes with `too many resources requested for launch` | Model embedding length > 4096 on the P40, see model table |
| CCB embedding server fails on start | CPU without AVX2 → VM CPU type `host` |
| Answers ignore obvious content | Chunk size too large (3.3) or noisy documents; check with `context_chat:search` |
| Context Chat `No documents retrieved` | The asking user has nothing indexed yet; check `context_chat:stats` |
| `Failed to get a provider for the speech-to-text task type` / `Failed to set up … AudioToAudioTranslateProvider` | No STT or TTS provider → Speaches (see Speech) |
| Audio übersetzen only offers `<model> (Ollama)` or fails | Assistant app disabled → enable it, then provider **Assistent** |
| Nextcloud 502 after enabling full-text search in AIO, container `unhealthy`, `occ fulltextsearch:index` running | AIO runs the first full-text index in the entrypoint before php-fpm starts (hours on 100k files). Skip: `touch $NEXTCLOUD_DATA_DIR/fts-index.done` in the container, kill the index process, index later with `docker exec -d -u www-data nextcloud-aio-nextcloud php occ fulltextsearch:index` |

## Security

- `APP_SECRET`s live only in `~/env/ncX.env` on VM 120 — never in this repo.
- Rotate a secret: new value in the env file → `docker compose up -d context-chat-ncX` → re-register (4.3).
