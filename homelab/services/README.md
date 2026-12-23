# Services

Overview of all services running in the home lab.

## Networking & Infrastructure

| Service | Host | IP | Default Port | Purpose |
|---------|------|----|-------------|---------|
| Nginx Proxy Manager | CT 200 | 192.168.1.200 | 80/443, 81 (admin) | Reverse proxy & SSL termination |
| AdGuard Home | CT 204 | 192.168.1.204 | 53 (DNS), 3000 (web) | DNS ad blocking |
| WireGuard | VM 101 | 192.168.1.101 | 51820/udp | VPN access |

## Reverse Proxy Routes (Nginx Proxy Manager)

| Domain | Backend | Scheme | Service |
|--------|---------|--------|---------|
| cloud.wueblu.com, cloud.wueblu.de | 192.168.1.122 (VM 122) | http | Nextcloud (Wueblu) |
| plex.wueblu.com, plex.wueblu.de | 192.168.1.203 (CT 203) | http | Plex |
| pve.wueblu.com, pve.wueblu.de | 192.168.1.199 (pve) | https | Proxmox Web UI |
| cloud.dpsg-bruenninghausen.de | 192.168.1.121 (VM 121) | http | Nextcloud (DPSG) |
| survey.dpsg-bruenninghausen.de | 192.168.1.211 (CT 211) | http | LimeSurvey |
| events.dpsg-bruenninghausen.de | 192.168.1.210 (CT 210) | http | Pretix |
| sab.wueblu.com, sab.wueblu.de | 192.168.1.206 (CT 206) | http | SABnzbd |
| vogt-cloud.de | 192.168.1.124 (VM 124) | http | Nextcloud (Vogt) |
| cctv.wueblu.com, cctv.wueblu.de | 192.168.1.103 (VM 103) | https | CCTV |
| survey.vogt-cloud.de | 192.168.1.213 (CT 213) | http | LimeSurvey (Vogt) |
| test.dpsg-bruenninghausen.de | 192.168.1.123:8780 (VM 123) | http | Nextcloud (test) |
| ai.wueblu.com | 192.168.1.202 | http | *Stale — not in use* |
| home.wueblu.com | 192.168.1.208 | http | *Stale — not in use* |

### Domains

- **wueblu.com** / **wueblu.de** — personal services
- **dpsg-bruenninghausen.de** — DPSG organization
- **vogt-cloud.de** — Vogt cloud services

## Home Automation

| Service | Host | IP | Default Port | Purpose |
|---------|------|----|-------------|---------|
| Home Assistant | VM 104 | 192.168.1.20 | 8123 | Home automation hub |
| OpenCCU | VM 105 | 192.168.1.21 | 80 | HomeMatic CCU (smart home devices) |

## Media & Downloads

| Service | Host | IP | Default Port | Purpose |
|---------|------|----|-------------|---------|
| Mediastack | VM 110 | 192.168.1.110 | — | Consolidated media VM (Docker) |

**Mediastack** consolidates former separate containers (Plex CT 203, data CT 201, SABnzbd CT 206) into a single Docker-based VM. Services include:

- **Plex** — Media server (plex.wueblu.com)
- **SABnzbd** — Usenet downloader (sab.wueblu.com)
- **Data services** — from CT 201
- NFS mount from SERVER-OMV `/export/mediastack`

> **Migration status:** Legacy containers (CT 201, CT 203, CT 206) are still running. TODO: document migration plan and decommission timeline.

## Cloud & Collaboration

| Service | Host | IP | Default Port | Purpose |
|---------|------|----|-------------|--------|
| Nextcloud (DPSG) | VM 121 | 192.168.1.121 | 443 | File sync & collaboration (DPSG) |
| Nextcloud (Wueblu) | VM 122 | 192.168.1.122 | 443 | File sync & collaboration (Wueblu) |
| Nextcloud (Test) | VM 123 | 192.168.1.123 | 8780 | Test instance for DPSG (test.dpsg-bruenninghausen.de) |
| Nextcloud (Vogt) | VM 124 | 192.168.1.124 | 443 | File sync & collaboration (Vogt) |

## Business & Events

| Service | Host | IP | Default Port | Purpose |
|---------|------|----|-------------|---------|
| Pretix | CT 210 | 192.168.1.210 | 443 | Event ticketing |
| LimeSurvey | CT 211 | 192.168.1.211 | 443 | Online surveys |
| Dolibarr (DPSG) | CT 212 | — | 80 | ERP/CRM (stopped) |
| LimeSurvey (Vogt) | CT 213 | — | 443 | Online surveys (stopped) |

## AI & Compute

| Service | Host | IP | Default Port | Purpose |
|---------|------|----|-------------|---------|
| AI Platform | VM 120 | 192.168.1.120 | — | Nextcloud AI backend (NVIDIA Tesla P40 24 GiB passthrough) |

> **Status:** In production for all 4 Nextcloud instances (as of 2026-12-23). Setup and operations: [ai_plattform/SETUP-GUIDE.md](ai_plattform/SETUP-GUIDE.md).

**Docker services on VM 120** (compose project in `/home/manager`):

| Service | Port | Shared/Isolated | Purpose |
|---------|------|----------------|---------|
| Ollama | 11434 | Shared ×1 | LLM backend (`gemma3:12b` text, `qwen3:8b` tool calling) |
| Open WebUI | 8081 | Shared ×1 | Chat UI for Ollama |
| Speaches | 8000 | Shared ×1 | Speech-to-text (Whisper large-v3-turbo) and text-to-speech (Piper, German) for the Assistant |
| Context Chat Backend 5.6.0-cuda (NC1–4) | 10034–10037 | Isolated ×4 | Per-instance document Q&A, own embedding server on the GPU |

**Consumers:** All 4 Nextcloud instances (DPSG, Wueblu, Test, Vogt) via `integration_openai` + AppAPI (`manual_install` daemon). All traffic between Nextcloud and VM 120 stays in the LAN.

**VRAM budget (24 GiB Tesla P40):**
- `gemma3:12b` at 16k context: ~7.8 GiB
- `qwen3:8b` at 16k context: ~7.0 GiB
- 4× CCB embedding servers (`multilingual-e5-large-instruct`): small, loaded on demand
- Speaches: Whisper ~1.5 GiB + Piper, unloaded after 5 minutes idle
- Ollama keeps one model loaded for 30 minutes (`OLLAMA_MAX_LOADED_MODELS=1`, `OLLAMA_KEEP_ALIVE=30m`)

> **P40 limit:** with the current Ollama build, models with an embedding length above 4096 crash on the P40 (`CUDA error: too many resources requested for launch`). See [ai_plattform/SETUP-GUIDE.md](ai_plattform/SETUP-GUIDE.md#model-choice-on-the-tesla-p40).

## Surveillance

| Service | Host | IP | Default Port | Purpose |
|---------|------|----|-------------|---------|
| CCTV | VM 103 | 192.168.1.103 | — | Camera surveillance |

## Gaming

| Service | Host | IP | Default Port | Purpose |
|---------|------|----|-------------|---------|
| Minecraft (DPSG) | CT 214 | 192.168.1.214 | 25565 | Minecraft server |
| Minecraft | CT 207 | — | 25565 | Minecraft server (stopped) |

## Other

| Service | Host | IP | Purpose |
|---------|------|----|---------|
| Data | CT 201 | 192.168.1.201 | Data services (TBD) |

## NFS Shares (SERVER-OMV → LAN)

| Export | Source | Allowed Clients | Purpose |
|--------|--------|----------------|---------|
| /export/media | SERVER-OMV | 192.168.0.0/23 | Media files for Plex |
| /export/mediastack | SERVER-OMV | 192.168.1.110 | Media management (Mediastack VM) |
| /export/test | SERVER-OMV | 192.168.0.0/23 | Test share |

## Service Access

Most services are likely accessed through Nginx Proxy Manager (CT 200) with domain names. Run the following on CT 200 to document proxy hosts:

```bash
# List NPM proxy hosts
cat /data/nginx/proxy_host/*.conf 2>/dev/null
# Or check the NPM API/database
```
