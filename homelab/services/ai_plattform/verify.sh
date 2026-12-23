#!/usr/bin/env bash
# ═══════════════════════════════════════════════════════════════════
# verify.sh — Health check for the Nextcloud AI Platform (GPU VM)
# ═══════════════════════════════════════════════════════════════════
#
# Run on the GPU VM after docker-compose up to verify all services.
# Usage: bash verify.sh [GPU_VM_IP]
#   GPU_VM_IP defaults to localhost

set -uo pipefail

HOST="${1:-localhost}"
PASS=0
FAIL=0
WARN=0

check() {
  local name="$1"
  local url="$2"
  local expect="${3:-200}"

  local code
  code=$(curl -s -o /dev/null -w "%{http_code}" --max-time 10 "$url" 2>/dev/null) || code="000"

  if [[ "$code" == "$expect" ]]; then
    echo "  ✓ $name — HTTP $code"
    ((PASS++))
  else
    echo "  ✗ $name — HTTP $code (expected $expect)"
    ((FAIL++))
  fi
}

echo "═══════════════════════════════════════════════════════"
echo " Nextcloud AI Platform — Health Check"
echo " Target: $HOST"
echo "═══════════════════════════════════════════════════════"

# ── Docker containers ──
echo ""
echo "1. Docker Containers"
echo "─────────────────────"

EXPECTED_CONTAINERS=("ollama" "openwebui" "speaches" "nc_app_context_chat_backend_nc1" "nc_app_context_chat_backend_nc2" "nc_app_context_chat_backend_nc3" "nc_app_context_chat_backend_nc4")

for c in "${EXPECTED_CONTAINERS[@]}"; do
  STATUS=$(docker inspect --format='{{.State.Status}}' "$c" 2>/dev/null) || STATUS="not found"
  if [[ "$STATUS" == "running" ]]; then
    echo "  ✓ $c — running"
    ((PASS++))
  else
    echo "  ✗ $c — $STATUS"
    ((FAIL++))
  fi
done

# ── Ollama ──
echo ""
echo "2. Ollama LLM"
echo "─────────────────────"
check "Ollama API" "http://$HOST:11434/api/tags"

TAGS=$(curl -s "http://$HOST:11434/api/tags" 2>/dev/null)
EXPECTED_MODELS=("gemma3:12b" "qwen3:8b")
for m in "${EXPECTED_MODELS[@]}"; do
  if grep -q "\"name\":\"$m\"" <<< "$TAGS"; then
    echo "  ✓ Model $m"
    ((PASS++))
  else
    echo "  ⚠ Model $m missing — run: docker exec ollama ollama pull $m"
    ((WARN++))
  fi
done

# ── Open WebUI ──
echo ""
echo "3. Open WebUI"
echo "─────────────────────"
check "Open WebUI" "http://$HOST:8081/"

# ── Context Chat Backends ──
echo ""
echo "4. Context Chat Backends"
echo "─────────────────────"

for i in 1 2 3 4; do
  PORT=$((10033 + i))
  check "CCB NC$i (:$PORT)" "http://$HOST:$PORT/enabled"
done

# ── Speaches (STT/TTS) ──
echo ""
echo "5. Speaches (speech-to-text / text-to-speech)"
echo "─────────────────────"
check "Speaches API (:8000)" "http://$HOST:8000/v1/models"
for MODEL in deepdml/faster-whisper-large-v3-turbo-ct2 speaches-ai/piper-de_DE-thorsten-medium; do
  if curl -s --max-time 10 "http://$HOST:8000/v1/models" 2>/dev/null | grep -q "\"$MODEL\""; then
    echo "  ✓ Model $MODEL — downloaded"
    ((PASS++))
  else
    echo "  ✗ Model $MODEL — missing (curl -X POST http://$HOST:8000/v1/models/$MODEL)"
    ((FAIL++))
  fi
done

# ── GPU ──
echo ""
echo "6. GPU Status"
echo "─────────────────────"
if command -v nvidia-smi &>/dev/null; then
  GPU_NAME=$(nvidia-smi --query-gpu=name --format=csv,noheader 2>/dev/null | head -1)
  GPU_MEM=$(nvidia-smi --query-gpu=memory.used,memory.total --format=csv,noheader 2>/dev/null | head -1)
  echo "  ✓ GPU: $GPU_NAME"
  echo "    VRAM: $GPU_MEM"
  ((PASS++))
else
  echo "  ⚠ nvidia-smi not found (run this on the GPU VM)"
  ((WARN++))
fi

# ── Network ports ──
echo ""
echo "7. Port Accessibility (from GPU VM)"
echo "─────────────────────"

for PORT in 11434 8081 8000 10034 10035 10036 10037; do
  if ss -tln 2>/dev/null | grep -q ":$PORT " || netstat -tln 2>/dev/null | grep -q ":$PORT "; then
    echo "  ✓ Port $PORT — listening"
    ((PASS++))
  else
    echo "  ✗ Port $PORT — not listening"
    ((FAIL++))
  fi
done

# ── Summary ──
echo ""
echo "═══════════════════════════════════════════════════════"
echo " Results: $PASS passed, $FAIL failed, $WARN warnings"
echo "═══════════════════════════════════════════════════════"

if [[ $FAIL -gt 0 ]]; then
  echo ""
  echo " Next steps for failures:"
  echo "   • Check logs: docker logs <container_name>"
  echo "   • Verify GPU: docker run --rm --gpus all nvidia/cuda:12.2.2-runtime-ubuntu22.04 nvidia-smi"
  echo "   • CCB first start takes 2-5 min to download embedding models"
  exit 1
fi

if [[ $WARN -gt 0 ]]; then
  echo ""
  echo " Warnings present — check items marked with ⚠"
fi

exit 0
