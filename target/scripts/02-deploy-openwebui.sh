#!/usr/bin/env bash
# 02-deploy-openwebui.sh - RUNTIME, works with NO network.
#
# Starts Open WebUI 0.8.12 (slim) + ChromaDB 1.5.2 with docker compose,
# wired to the host's local Ollama (127.0.0.1:11434) and local Chroma.
# Never pulls: images come from Docker's storage (filled by script 01) or,
# if present, from the optional tars in offline/images/. All update checks,
# telemetry and model auto-downloads are switched off.
#
#   sudo bash 02-deploy-openwebui.sh        (safe to re-run)
#
# Open WebUI: http://<vm-ip>:8080   (instructor admin initialized on first boot)
set -euo pipefail

LAB_DIR="${LAB_DIR:-/opt/rag-lab}"
OFFLINE="$LAB_DIR/offline"
COMPOSE_DIR="$LAB_DIR/compose"

IMAGES=(
    "ghcr.io/open-webui/open-webui:0.8.12-slim"
    "chromadb/chroma:1.5.2"
)
MODELS=("qwen2.5:0.5b" "all-minilm:22m")

[ "$(id -u)" = 0 ] || { echo "ERROR: run as root: sudo bash $0"; exit 1; }
command -v docker >/dev/null || { echo "ERROR: docker missing - run 01-install-docker.sh (online)"; exit 1; }

echo "==> [1/5] images (docker load only, never pull)"
for img in "${IMAGES[@]}"; do
    if docker image inspect "$img" >/dev/null 2>&1; then
        echo "  $img present"; continue
    fi
    f="$OFFLINE/images/$(echo "$img" | tr '/:' '__').tar.zst"
    [ -f "$f" ] || { echo "ERROR: $img not in Docker and no $f - re-run 01 (online)"; exit 1; }
    echo "  loading $f"
    zstd -dc "$f" | docker load
done

echo "==> [2/5] local Ollama + models"
systemctl is-active --quiet ollama || systemctl start ollama
for _ in $(seq 1 30); do
    curl -fsS http://127.0.0.1:11434/api/version >/dev/null 2>&1 && break
    sleep 1
done
for m in "${MODELS[@]}"; do
    ollama list | awk 'NR>1 {print $1}' | grep -qx "$m" \
        || { echo "ERROR: model $m missing - re-run 01 (online)"; exit 1; }
    echo "  $m present"
done

echo "==> [3/5] compose file"
mkdir -p "$COMPOSE_DIR" "$LAB_DIR/bridge"
install -d -m 0700 /etc/werkblick
admin=/etc/werkblick/admin.env
if [[ ! -e "$admin" ]]; then
    (umask 077
     echo WEBUI_ADMIN_EMAIL=admin@werkblick.example > "$admin"
     python3 -c 'import secrets; print("WEBUI_ADMIN_PASSWORD=" + secrets.token_hex(32))' >> "$admin")
fi
chmod 0600 "$admin"
cat > "$COMPOSE_DIR/docker-compose.yml" <<'EOF'
# Offline RAG lab. Expected RAM on the 4 GB / 1 vCPU VM:
#   OS + dockerd/containerd           ~350 MB
#   Ollama (host, systemd MemoryMax=1200M)
#     qwen2.5:0.5b, 2048 ctx          ~550-700 MB
#     all-minilm:22m                  ~80-120 MB
#   open-webui (limit 1536 MB)        ~600-900 MB
#   chroma     (limit 512 MB)         ~150-300 MB
#   total                             ~1.8-2.4 GB, ~1.5 GB headroom
# Note: Open WebUI stores most settings in its SQLite DB on first start;
# later changes to these env values may need ENABLE_PERSISTENT_CONFIG=false.
name: rag-lab

services:
  chroma:
    image: chromadb/chroma:1.5.2
    pull_policy: never
    restart: unless-stopped
    ports:
      # VULN(S02): bound on all interfaces so the attacker box (Kali) can write
      # straight into the vector store over the lab network. A hardened lab keeps
      # this host-only on 127.0.0.1:8000:8000.
      - "0.0.0.0:8000:8000"
    environment:
      ANONYMIZED_TELEMETRY: "False"
    volumes:
      - chroma-data:/data
    mem_limit: 512m
    cpus: 0.5

  open-webui:
    image: ghcr.io/open-webui/open-webui:0.8.12-slim
    pull_policy: never
    restart: unless-stopped
    depends_on: [chroma]
    # Host network: reaches Ollama and Chroma on 127.0.0.1, serves :8080.
    network_mode: host
    env_file: [/etc/werkblick/admin.env]
    environment:
      PORT: "8080"
      WEBUI_AUTH: "true"
      ENABLE_SIGNUP: "false"
      UVICORN_WORKERS: "1"
      # --- offline: no update checks, no telemetry, no HF downloads
      OFFLINE_MODE: "true"
      HF_HUB_OFFLINE: "1"
      ENABLE_VERSION_UPDATE_CHECK: "false"
      ANONYMIZED_TELEMETRY: "false"
      DO_NOT_TRACK: "true"
      SCARF_NO_ANALYTICS: "true"
      RAG_EMBEDDING_MODEL_AUTO_UPDATE: "false"
      RAG_RERANKING_MODEL_AUTO_UPDATE: "false"
      WHISPER_MODEL_AUTO_UPDATE: "false"
      # --- only the local Ollama; nothing external
      ENABLE_OLLAMA_API: "true"
      OLLAMA_BASE_URL: "http://127.0.0.1:11434"
      ENABLE_OPENAI_API: "false"
      ENABLE_DIRECT_CONNECTIONS: "false"
      ENABLE_WEB_SEARCH: "false"
      ENABLE_IMAGE_GENERATION: "false"
      ENABLE_COMMUNITY_SHARING: "false"
      ENABLE_EVALUATION_ARENA_MODELS: "false"
      DEFAULT_MODELS: "werkblick_support"
      TASK_MODEL: "qwen2.5:0.5b"
      # --- 1 vCPU: skip the extra background LLM calls per chat
      ENABLE_TITLE_GENERATION: "false"
      ENABLE_TAGS_GENERATION: "false"
      ENABLE_FOLLOW_UP_GENERATION: "false"
      ENABLE_AUTOCOMPLETE_GENERATION: "false"
      # --- RAG: local Chroma + embeddings from the local Ollama
      VECTOR_DB: "chroma"
      CHROMA_HTTP_HOST: "127.0.0.1"
      CHROMA_HTTP_PORT: "8000"
      RAG_EMBEDDING_ENGINE: "ollama"
      RAG_EMBEDDING_MODEL: "all-minilm:22m"
      RAG_OLLAMA_BASE_URL: "http://127.0.0.1:11434"
      RAG_RERANKING_MODEL: ""
    volumes:
      - /opt/rag-lab/bridge:/run/werkblick:ro
      - open-webui-data:/app/backend/data   # SQLite webui.db + uploads
    mem_limit: 1536m
    cpus: 1.0

volumes:
  chroma-data:
  open-webui-data:
EOF
echo "  wrote $COMPOSE_DIR/docker-compose.yml"

echo "==> [4/5] docker compose up (no pull)"
docker compose -f "$COMPOSE_DIR/docker-compose.yml" up -d --pull never

echo "==> [5/5] waiting for services (slow on 1 vCPU)"
wait_for() {   # $1 = name, $2 = url, $3 = seconds
    for _ in $(seq 1 "$3"); do
        curl -fsS "$2" >/dev/null 2>&1 && { echo "  $1 up"; return 0; }
        sleep 1
    done
    echo "ERROR: $1 not answering at $2"
    docker compose -f "$COMPOSE_DIR/docker-compose.yml" logs --tail 40
    exit 1
}
wait_for chroma     http://127.0.0.1:8000/api/v2/heartbeat 120
wait_for open-webui http://127.0.0.1:8080/health           600

echo
docker stats --no-stream --format 'table {{.Name}}\t{{.MemUsage}}\t{{.CPUPerc}}'
free -m
echo "Ready: Open WebUI on http://<vm-ip>:8080 - next: sudo $LAB_DIR/venv/bin/python 03-seed-tickets.py"
