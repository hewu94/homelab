#!/usr/bin/env bash
# ═══════════════════════════════════════════════════════════════════
# setup-nextcloud.sh — Register the Context Chat Backend on a Nextcloud AIO instance
# ═══════════════════════════════════════════════════════════════════
#
# Runs SETUP-GUIDE.md steps 4.1–4.3 on one Nextcloud AIO host.
#
# Usage (on the Nextcloud VM):
#   sudo bash setup-nextcloud.sh <instance_number>     # 1, 2, 3 or 4
#
# The APP_SECRET is asked for interactively. Show it on VM 120 with
#   grep '^APP_SECRET' ~/env/nc<instance>.env
# and paste only the value. It is never stored in this script.
#
# Prerequisites:
#   - The CCB container for this instance is running on VM 120 (docker compose up -d context-chat-ncX)
#   - integration_openai is configured afterwards in the web UI (SETUP-GUIDE.md, 4.4)

set -euo pipefail

GPU_VM_IP="192.168.1.120"

# Must match the domain in NEXTCLOUD_URL / extra_hosts for the instance
NC_DOMAINS=(
  ""  # placeholder for index 0
  "cloud.dpsg-bruenninghausen.de"
  "cloud.wueblu.com"
  "test.dpsg-bruenninghausen.de"
  "vogt-cloud.de"
)

# CCB host port mapping: NC1→10034, NC2→10035, NC3→10036, NC4→10037
NC_PORTS=(0 10034 10035 10036 10037)

CCB_VERSION="5.6.0"

OCC_CMD="docker exec -u 33 nextcloud-aio-nextcloud php occ"

if [[ $# -ne 1 ]] || [[ ! "$1" =~ ^[1-4]$ ]]; then
  echo "Usage: sudo bash setup-nextcloud.sh <instance_number>"
  echo "  instance_number: 1, 2, 3, or 4"
  exit 1
fi

INSTANCE=$1
DOMAIN="${NC_DOMAINS[$INSTANCE]}"
PORT="${NC_PORTS[$INSTANCE]}"

echo "═══════════════════════════════════════════════════════"
echo " Setting up NC Instance $INSTANCE"
echo " Domain: $DOMAIN"
echo " CCB:    http://$GPU_VM_IP:$PORT"
echo "═══════════════════════════════════════════════════════"

read -rsp "APP_SECRET for NC$INSTANCE: " SECRET; echo
if [[ ! "$SECRET" =~ ^[0-9a-f]{32,}$ ]]; then
  echo "ERROR: secret looks wrong (expected the hex value from env/nc$INSTANCE.env)."
  exit 1
fi

# ── Step 1: Enable required apps (also re-enables apps left disabled by an NC upgrade) ──
echo ""
echo "Step 1: Enabling required apps..."
$OCC_CMD app:enable app_api context_chat assistant integration_openai

# ── Step 2: Manual deploy daemon (keep it if it already exists) ──
echo ""
echo "Step 2: Checking AppAPI manual deploy daemon..."
if $OCC_CMD app_api:daemon:list | grep -q manual_install; then
  echo "  ✓ manual_install already registered"
else
  $OCC_CMD app_api:daemon:register \
    --net host \
    manual_install "Manual Install" manual-install \
    http "$GPU_VM_IP" "https://$DOMAIN"
  echo "  ✓ Daemon registered"
fi

# ── Step 3: Register Context Chat Backend ExApp ──
echo ""
echo "Step 3: Registering Context Chat Backend $CCB_VERSION on port $PORT..."
$OCC_CMD app_api:app:unregister context_chat_backend --force 2>/dev/null || true
$OCC_CMD app_api:app:register context_chat_backend manual_install --wait-finish --json-info \
  "{\"appid\":\"context_chat_backend\",\"name\":\"Context Chat Backend\",\"daemon_config_name\":\"manual_install\",\"version\":\"$CCB_VERSION\",\"secret\":\"$SECRET\",\"port\":$PORT}"
unset SECRET

# ── Step 4: Verify ──
echo ""
echo "Step 4: Verifying..."
$OCC_CMD app_api:app:list
sleep 30
$OCC_CMD context_chat:stats | head -12

echo ""
echo "═══════════════════════════════════════════════════════"
echo " Remaining manual step (web UI, SETUP-GUIDE.md 4.4):"
echo "   integration_openai → http://$GPU_VM_IP:11434/v1, publish gemma3:12b + qwen3:8b,"
echo "   set the task providers. Then wait a few minutes (provider cache) before testing."
echo "═══════════════════════════════════════════════════════"
