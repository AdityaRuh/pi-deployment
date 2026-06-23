#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
TERRAFORM_DIR="$ROOT_DIR/terraform/gcp"
TFVARS_FILE="${TFVARS_FILE:-terraform.tfvars}"
REMOTE_DIR="${REMOTE_DIR:-~/pi-skeleton}"
SSH_MODE="${SSH_MODE:-iap}"
REPO_URL="${REPO_URL:-https://github.com/ruh-ai/pi-skeleton.git}"
REPO_REF="${REPO_REF:-dev}"
FRONTEND_HOST_PORT="${FRONTEND_HOST_PORT:-3000}"
BACKEND_HOST_PORT="${BACKEND_HOST_PORT:-8000}"
POSTGRES_HOST_PORT="${POSTGRES_HOST_PORT:-55432}"
GITHUB_PAT="${GITHUB_PAT:-${GITHUB_TOKEN:-}}"
GITHUB_PAT_B64=""
CLOUDFLARE_TUNNEL_TOKEN="${CLOUDFLARE_TUNNEL_TOKEN:-${CF_TUNNEL_TOKEN:-}}"
CLOUDFLARE_TUNNEL_TOKEN_B64=""
CLOUDFLARE_HOSTNAME="${CLOUDFLARE_HOSTNAME:-}"
CLOUDFLARE_API_TOKEN="${CLOUDFLARE_API_TOKEN:-${CF_API_TOKEN:-}}"
CLOUDFLARE_ACCOUNT_ID="${CLOUDFLARE_ACCOUNT_ID:-${CF_ACCOUNT_ID:-}}"
CLOUDFLARE_ZONE_ID="${CLOUDFLARE_ZONE_ID:-${CF_ZONE_ID:-}}"
CLOUDFLARE_ZONE_NAME="${CLOUDFLARE_ZONE_NAME:-${CF_ZONE_NAME:-${CLOUDFLARE_DOMAIN:-}}}"
CLOUDFLARE_TUNNEL_NAME="${CLOUDFLARE_TUNNEL_NAME:-pi-skeleton-dashboard}"

export PATH="/opt/homebrew/bin:/usr/local/bin:$PATH"

shell_quote() {
  printf "%q" "$1"
}

cloudflare_api() {
  local method="$1"
  local path="$2"
  local data="${3:-}"
  local url="https://api.cloudflare.com/client/v4${path}"

  if [[ -n "$data" ]]; then
    curl -sS -X "$method" "$url" \
      -H "Authorization: Bearer $CLOUDFLARE_API_TOKEN" \
      -H "Content-Type: application/json" \
      --data "$data"
  else
    curl -sS -X "$method" "$url" \
      -H "Authorization: Bearer $CLOUDFLARE_API_TOKEN" \
      -H "Content-Type: application/json"
  fi
}

cloudflare_expect_success() {
  local response="$1"
  local action="$2"
  local success
  success="$(printf '%s' "$response" | jq -r '.success')"

  if [[ "$success" != "true" ]]; then
    echo "[cloudflare] $action failed." >&2
    printf '%s\n' "$response" | jq >&2
    exit 1
  fi
}

ensure_jq_for_cloudflare_api() {
  if [[ -z "$CLOUDFLARE_API_TOKEN" ]]; then
    return 0
  fi

  if ! command -v jq >/dev/null 2>&1; then
    echo "[cloudflare] jq is required for Cloudflare API automation." >&2
    echo "[cloudflare] Install it locally with: brew install jq" >&2
    exit 1
  fi
}

infer_cloudflare_zone_name() {
  if [[ -n "$CLOUDFLARE_ZONE_NAME" || -z "$CLOUDFLARE_HOSTNAME" ]]; then
    return 0
  fi

  local host_without_first_label
  host_without_first_label="${CLOUDFLARE_HOSTNAME#*.}"
  if [[ "$host_without_first_label" != "$CLOUDFLARE_HOSTNAME" ]]; then
    CLOUDFLARE_ZONE_NAME="$host_without_first_label"
  fi
}

ensure_cloudflare_tunnel_from_api() {
  if [[ -n "$CLOUDFLARE_TUNNEL_TOKEN" ]]; then
    return 0
  fi

  if [[ -z "$CLOUDFLARE_API_TOKEN" && -z "$CLOUDFLARE_ACCOUNT_ID" && -z "$CLOUDFLARE_HOSTNAME" ]]; then
    return 0
  fi

  if [[ -z "$CLOUDFLARE_API_TOKEN" || -z "$CLOUDFLARE_ACCOUNT_ID" || -z "$CLOUDFLARE_HOSTNAME" ]]; then
    echo "[cloudflare] To auto-create a tunnel, set CF_API_TOKEN, CLOUDFLARE_ACCOUNT_ID, and CLOUDFLARE_HOSTNAME." >&2
    exit 1
  fi

  ensure_jq_for_cloudflare_api
  infer_cloudflare_zone_name

  echo "[cloudflare] Cloudflare API token: configured"
  echo "[cloudflare] Account ID: $CLOUDFLARE_ACCOUNT_ID"
  echo "[cloudflare] Tunnel name: $CLOUDFLARE_TUNNEL_NAME"
  echo "[cloudflare] Public hostname: https://$CLOUDFLARE_HOSTNAME"

  local verify_response
  verify_response="$(cloudflare_api GET "/user/tokens/verify")"
  cloudflare_expect_success "$verify_response" "Cloudflare API token verification"

  if [[ -z "$CLOUDFLARE_ZONE_ID" ]]; then
    if [[ -z "$CLOUDFLARE_ZONE_NAME" ]]; then
      echo "[cloudflare] Missing CLOUDFLARE_ZONE_ID or CLOUDFLARE_ZONE_NAME." >&2
      exit 1
    fi

    echo "[cloudflare] Looking up zone ID for $CLOUDFLARE_ZONE_NAME ..."
    local zone_response
    zone_response="$(cloudflare_api GET "/zones?name=${CLOUDFLARE_ZONE_NAME}")"
    cloudflare_expect_success "$zone_response" "Cloudflare zone lookup"
    CLOUDFLARE_ZONE_ID="$(
      printf '%s' "$zone_response" |
        jq -r '.result[0].id // empty'
    )"
    if [[ -z "$CLOUDFLARE_ZONE_ID" ]]; then
      echo "[cloudflare] Could not find Cloudflare zone: $CLOUDFLARE_ZONE_NAME" >&2
      exit 1
    fi
  fi
  echo "[cloudflare] Zone ID resolved."

  local tunnel_id
  local tunnel_lookup_response
  tunnel_lookup_response="$(cloudflare_api GET "/accounts/${CLOUDFLARE_ACCOUNT_ID}/cfd_tunnel?name=${CLOUDFLARE_TUNNEL_NAME}&is_deleted=false")"
  cloudflare_expect_success "$tunnel_lookup_response" "Cloudflare tunnel lookup"
  tunnel_id="$(
    printf '%s' "$tunnel_lookup_response" |
      jq -r --arg name "$CLOUDFLARE_TUNNEL_NAME" '.result[]? | select(.name == $name and (.deleted_at == null or .deleted_at == "")) | .id' |
      head -n 1
  )"

  if [[ -z "$tunnel_id" ]]; then
    echo "[cloudflare] Creating Cloudflare Tunnel..."
    local create_response
    create_response="$(
      cloudflare_api POST "/accounts/${CLOUDFLARE_ACCOUNT_ID}/cfd_tunnel" \
        "{\"name\":\"${CLOUDFLARE_TUNNEL_NAME}\",\"config_src\":\"cloudflare\"}"
    )"
    cloudflare_expect_success "$create_response" "Cloudflare tunnel creation"
    tunnel_id="$(printf '%s' "$create_response" | jq -r '.result.id // empty')"
    CLOUDFLARE_TUNNEL_TOKEN="$(printf '%s' "$create_response" | jq -r '.result.token // empty')"
  else
    echo "[cloudflare] Existing tunnel found."
  fi

  if [[ -z "$tunnel_id" ]]; then
    echo "[cloudflare] Could not create or find tunnel." >&2
    exit 1
  fi

  if [[ -z "$CLOUDFLARE_TUNNEL_TOKEN" ]]; then
    echo "[cloudflare] Fetching tunnel connector token..."
    local token_response
    token_response="$(cloudflare_api GET "/accounts/${CLOUDFLARE_ACCOUNT_ID}/cfd_tunnel/${tunnel_id}/token")"
    cloudflare_expect_success "$token_response" "Cloudflare tunnel token fetch"
    CLOUDFLARE_TUNNEL_TOKEN="$(
      printf '%s' "$token_response" |
        jq -r '.result // empty'
    )"
  fi

  if [[ -z "$CLOUDFLARE_TUNNEL_TOKEN" ]]; then
    echo "[cloudflare] Could not fetch tunnel connector token." >&2
    exit 1
  fi

  echo "[cloudflare] Updating tunnel ingress route..."
  local config_response
  config_response="$(
    cloudflare_api PUT "/accounts/${CLOUDFLARE_ACCOUNT_ID}/cfd_tunnel/${tunnel_id}/configurations" \
      "{\"config\":{\"ingress\":[{\"hostname\":\"${CLOUDFLARE_HOSTNAME}\",\"service\":\"http://localhost:${FRONTEND_HOST_PORT}\"},{\"service\":\"http_status:404\"}]}}"
  )"
  cloudflare_expect_success "$config_response" "Cloudflare tunnel route update"

  local dns_record_id
  local dns_lookup_response
  dns_lookup_response="$(cloudflare_api GET "/zones/${CLOUDFLARE_ZONE_ID}/dns_records?type=CNAME&name=${CLOUDFLARE_HOSTNAME}")"
  cloudflare_expect_success "$dns_lookup_response" "Cloudflare DNS lookup"
  dns_record_id="$(
    printf '%s' "$dns_lookup_response" |
      jq -r '.result[0].id // empty'
  )"

  local dns_payload
  dns_payload="{\"type\":\"CNAME\",\"name\":\"${CLOUDFLARE_HOSTNAME}\",\"content\":\"${tunnel_id}.cfargotunnel.com\",\"proxied\":true,\"ttl\":1}"

  if [[ -n "$dns_record_id" ]]; then
    echo "[cloudflare] Updating existing DNS CNAME."
    local dns_update_response
    dns_update_response="$(cloudflare_api PUT "/zones/${CLOUDFLARE_ZONE_ID}/dns_records/${dns_record_id}" "$dns_payload")"
    cloudflare_expect_success "$dns_update_response" "Cloudflare DNS update"
  else
    echo "[cloudflare] Creating DNS CNAME."
    local dns_create_response
    dns_create_response="$(cloudflare_api POST "/zones/${CLOUDFLARE_ZONE_ID}/dns_records" "$dns_payload")"
    cloudflare_expect_success "$dns_create_response" "Cloudflare DNS create"
  fi

  CLOUDFLARE_TUNNEL_TOKEN_B64="$(printf '%s' "$CLOUDFLARE_TUNNEL_TOKEN" | base64 | tr -d '\n')"
  echo "[cloudflare] Tunnel route ready: https://${CLOUDFLARE_HOSTNAME} -> http://localhost:${FRONTEND_HOST_PORT}"
}

if [[ -n "$GITHUB_PAT" ]]; then
  GITHUB_PAT_B64="$(printf '%s' "$GITHUB_PAT" | base64 | tr -d '\n')"
fi

ensure_cloudflare_tunnel_from_api

if [[ -n "$CLOUDFLARE_TUNNEL_TOKEN" ]]; then
  CLOUDFLARE_TUNNEL_TOKEN_B64="$(printf '%s' "$CLOUDFLARE_TUNNEL_TOKEN" | base64 | tr -d '\n')"
fi

tfvar_value() {
  local key="$1"
  awk -F= -v key="$key" '
    $1 ~ "^[[:space:]]*" key "[[:space:]]*$" {
      value=$2
      sub(/^[[:space:]]*/, "", value)
      sub(/[[:space:]]*$/, "", value)
      gsub(/^"|"$/, "", value)
      print value
    }
  ' "$TERRAFORM_DIR/$TFVARS_FILE"
}

PROJECT_ID="$(tfvar_value project_id)"
ZONE="$(tfvar_value zone)"
INSTANCE_NAME="$(
  terraform -chdir="$TERRAFORM_DIR" output -raw instance_name 2>/dev/null || true
)"

if [[ -z "$PROJECT_ID" || -z "$ZONE" ]]; then
  echo "[remote] Missing project_id or zone in $TERRAFORM_DIR/$TFVARS_FILE" >&2
  exit 1
fi

if [[ -z "$INSTANCE_NAME" ]]; then
  INSTANCE_NAME="${INSTANCE_NAME:-pi-skeleton-dashboard}"
fi

if ! command -v gcloud >/dev/null 2>&1; then
  echo "[remote] gcloud is required to deploy on the VM." >&2
  exit 1
fi

echo "[remote] Target VM: $INSTANCE_NAME"
echo "[remote] Project: $PROJECT_ID"
echo "[remote] Zone: $ZONE"
echo "[remote] SSH mode: $SSH_MODE"
echo "[remote] Repo: $REPO_URL"
echo "[remote] Ref: $REPO_REF"
echo "[remote] Frontend host port: $FRONTEND_HOST_PORT"
echo "[remote] Backend host port: $BACKEND_HOST_PORT"
echo "[remote] Postgres host port: $POSTGRES_HOST_PORT"
if [[ -n "$GITHUB_PAT" ]]; then
  echo "[remote] GitHub token: configured"
else
  echo "[remote] GitHub token: not configured"
fi
if [[ -n "$CLOUDFLARE_TUNNEL_TOKEN" ]]; then
  echo "[remote] Cloudflare tunnel token: configured"
else
  echo "[remote] Cloudflare tunnel token: not configured; skipping Cloudflare Tunnel setup"
fi
if [[ -n "$CLOUDFLARE_HOSTNAME" ]]; then
  echo "[remote] Cloudflare public hostname: https://$CLOUDFLARE_HOSTNAME"
fi

SSH_ARGS=(
  --project "$PROJECT_ID"
  --zone "$ZONE"
  --quiet
)

if [[ "$SSH_MODE" == "iap" ]]; then
  SSH_ARGS+=(--tunnel-through-iap)
fi

echo "[remote] Waiting for SSH to become ready..."
for _ in $(seq 1 30); do
  if gcloud compute ssh "$INSTANCE_NAME" \
    "${SSH_ARGS[@]}" \
    --ssh-flag="-o ConnectTimeout=8" \
    --ssh-flag="-o BatchMode=yes" \
    --command "echo ready" >/dev/null 2>&1; then
    echo "[remote] SSH is ready."
    break
  fi
  printf "."
  sleep 5
done
echo

if ! gcloud compute ssh "$INSTANCE_NAME" \
  "${SSH_ARGS[@]}" \
  --ssh-flag="-o ConnectTimeout=8" \
  --ssh-flag="-o BatchMode=yes" \
  --command "echo ready" >/dev/null 2>&1; then
  echo "[remote] Could not connect to VM over SSH." >&2
  echo "[remote] Current SSH mode: $SSH_MODE." >&2
  echo "[remote] If public SSH is blocked, keep SSH_MODE=iap and ask for IAP tunnel + OS Login access." >&2
  echo "[remote] Test command: gcloud compute ssh $INSTANCE_NAME --project $PROJECT_ID --zone $ZONE --tunnel-through-iap --troubleshoot" >&2
  exit 1
fi

echo "[remote] Cloning/updating repo on VM, installing Docker if needed, then starting stack..."
REMOTE_COMMAND="REMOTE_DIR=$(shell_quote "$REMOTE_DIR") PROJECT_ID=$(shell_quote "$PROJECT_ID") REPO_URL=$(shell_quote "$REPO_URL") REPO_REF=$(shell_quote "$REPO_REF") FRONTEND_HOST_PORT=$(shell_quote "$FRONTEND_HOST_PORT") BACKEND_HOST_PORT=$(shell_quote "$BACKEND_HOST_PORT") POSTGRES_HOST_PORT=$(shell_quote "$POSTGRES_HOST_PORT") GITHUB_PAT_B64=$(shell_quote "$GITHUB_PAT_B64") CLOUDFLARE_TUNNEL_TOKEN_B64=$(shell_quote "$CLOUDFLARE_TUNNEL_TOKEN_B64") CLOUDFLARE_HOSTNAME=$(shell_quote "$CLOUDFLARE_HOSTNAME") bash -s"

gcloud compute ssh "$INSTANCE_NAME" \
  "${SSH_ARGS[@]}" \
  --command "$REMOTE_COMMAND" <<'REMOTE_SCRIPT'
set -euo pipefail

echo "[remote] Running on $(hostname)"

wait_for_apt() {
  echo "[remote] Waiting for apt/dpkg lock if another install is running..."
  for _ in $(seq 1 120); do
    if sudo fuser /var/lib/dpkg/lock-frontend >/dev/null 2>&1 ||
      sudo fuser /var/lib/dpkg/lock >/dev/null 2>&1 ||
      sudo fuser /var/lib/apt/lists/lock >/dev/null 2>&1 ||
      sudo fuser /var/cache/apt/archives/lock >/dev/null 2>&1; then
      printf "."
      sleep 5
    else
      echo
      return 0
    fi
  done

  echo
  echo "[remote] apt/dpkg lock did not clear after 10 minutes." >&2
  echo "[remote] Check the VM for a stuck apt process, then run deployment again." >&2
  exit 100
}

git_auth_args=()
if [[ -n "${GITHUB_PAT_B64:-}" ]]; then
  GITHUB_PAT="$(printf '%s' "$GITHUB_PAT_B64" | base64 -d)"
  GITHUB_BASIC_AUTH="$(printf 'x-access-token:%s' "$GITHUB_PAT" | base64 | tr -d '\n')"
  git_auth_args=(-c "http.https://github.com/.extraheader=AUTHORIZATION: basic ${GITHUB_BASIC_AUTH}")
fi

if [[ "$REPO_URL" == https://github.com/ruh-ai/* && -z "${GITHUB_PAT_B64:-}" ]]; then
  echo "[remote] GitHub token is missing." >&2
  echo "[remote] The repo is private, so the VM cannot clone/fetch it anonymously." >&2
  echo "[remote] Start the deployment frontend with GITHUB_TOKEN or GITHUB_PAT." >&2
  exit 128
fi

if ! command -v git >/dev/null 2>&1; then
  echo "[remote] Installing git..."
  wait_for_apt
  sudo apt-get update
  wait_for_apt
  sudo apt-get install -y git
fi

if ! command -v docker >/dev/null 2>&1; then
  echo "[remote] Docker is not installed. Installing Docker..."
  sudo bash -lc '
    set -euo pipefail
    export DEBIAN_FRONTEND=noninteractive
    wait_for_apt() {
      echo "[remote] Waiting for apt/dpkg lock if another install is running..."
      for _ in $(seq 1 120); do
        if fuser /var/lib/dpkg/lock-frontend >/dev/null 2>&1 ||
          fuser /var/lib/dpkg/lock >/dev/null 2>&1 ||
          fuser /var/lib/apt/lists/lock >/dev/null 2>&1 ||
          fuser /var/cache/apt/archives/lock >/dev/null 2>&1; then
          printf "."
          sleep 5
        else
          echo
          return 0
        fi
      done

      echo
      echo "[remote] apt/dpkg lock did not clear after 10 minutes." >&2
      exit 100
    }
    wait_for_apt
    apt-get update
    wait_for_apt
    apt-get install -y ca-certificates curl git lsof
    install -m 0755 -d /etc/apt/keyrings
    curl -fsSL https://download.docker.com/linux/ubuntu/gpg -o /etc/apt/keyrings/docker.asc
    chmod a+r /etc/apt/keyrings/docker.asc
    . /etc/os-release
    echo "deb [arch=$(dpkg --print-architecture) signed-by=/etc/apt/keyrings/docker.asc] https://download.docker.com/linux/ubuntu $VERSION_CODENAME stable" > /etc/apt/sources.list.d/docker.list
    wait_for_apt
    apt-get update
    wait_for_apt
    apt-get install -y docker-ce docker-ce-cli containerd.io docker-buildx-plugin docker-compose-plugin
    systemctl enable docker
    systemctl start docker
  '
else
  echo "[remote] Docker is already installed."
fi

if ! command -v lsof >/dev/null 2>&1; then
  echo "[remote] Installing lsof..."
  wait_for_apt
  sudo apt-get update
  wait_for_apt
  sudo apt-get install -y lsof
fi

if ! sudo docker compose version >/dev/null 2>&1; then
  echo "[remote] Docker Compose plugin is missing." >&2
  exit 1
fi

if [[ -d "$REMOTE_DIR/.git" ]]; then
  echo "[remote] Repo already exists. Fetching latest changes..."
  sudo chown -R "$(id -u):$(id -g)" "$REMOTE_DIR"
  git "${git_auth_args[@]}" -C "$REMOTE_DIR" fetch origin "$REPO_REF" --prune
else
  echo "[remote] Cloning repo..."
  sudo rm -rf "$REMOTE_DIR"
  if ! git "${git_auth_args[@]}" clone --branch "$REPO_REF" "$REPO_URL" "$REMOTE_DIR"; then
    echo "[remote] Git clone failed." >&2
    echo "[remote] If this is a private GitHub repo, the VM needs GitHub authentication." >&2
    echo "[remote] Set GITHUB_TOKEN or GITHUB_PAT before starting the deployment frontend." >&2
    exit 128
  fi
fi

echo "[remote] Checking out $REPO_REF..."
git -C "$REMOTE_DIR" checkout "$REPO_REF"
git "${git_auth_args[@]}" -C "$REMOTE_DIR" reset --hard "origin/$REPO_REF"
git -C "$REMOTE_DIR" clean -fd -e dashboard/node_modules -e dashboard/apps/client/node_modules -e dashboard/apps/server/node_modules

if [[ ! -f "$REMOTE_DIR/dashboard/docker-compose.yml" ]]; then
  echo "[remote] Expected dashboard/docker-compose.yml in the GitHub repo, but it was not found." >&2
  exit 1
fi

cd "$REMOTE_DIR/dashboard"

if [[ ! -f "../../agent-builder/.env" ]]; then
  echo "[remote] Creating empty agent-builder/.env because dashboard compose references it."
  mkdir -p ../../agent-builder
  touch ../../agent-builder/.env
fi

echo "[remote] Starting PI dashboard with Docker on VM..."
echo "[remote] Removing old dashboard containers if they exist..."
sudo docker rm -f pi-dashboard-frontend pi-dashboard-backend pi-dashboard-postgres >/dev/null 2>&1 || true

export FRONTEND_HOST_PORT
export BACKEND_HOST_PORT
export POSTGRES_HOST_PORT

cat > docker-compose.remote.yml <<'COMPOSE'
x-dashboard-service: &dashboard-service
  image: oven/bun:1
  working_dir: /app
  env_file:
    - ../../agent-builder/.env
  volumes:
    - .:/app
    - pi-dashboard-node-modules:/app/node_modules

services:
  dependencies:
    <<: *dashboard-service
    command: sh -lc "bun install && cd apps/client && bun install"
    restart: "no"

  postgres:
    image: postgres:16-alpine
    container_name: pi-dashboard-postgres
    restart: unless-stopped
    environment:
      POSTGRES_DB: agent_dashboard
      POSTGRES_USER: postgres
      POSTGRES_PASSWORD: postgres
    ports:
      - "${POSTGRES_HOST_PORT:-55432}:5432"
    volumes:
      - pi-dashboard-postgres-data:/var/lib/postgresql/data
    healthcheck:
      test: ["CMD-SHELL", "pg_isready -U postgres -d agent_dashboard"]
      interval: 5s
      timeout: 5s
      retries: 10

  backend:
    <<: *dashboard-service
    container_name: pi-dashboard-backend
    restart: unless-stopped
    depends_on:
      dependencies:
        condition: service_completed_successfully
      postgres:
        condition: service_healthy
    environment:
      DATABASE_URL: postgres://postgres:postgres@postgres:5432/agent_dashboard
      PG_CONNECTION_STRING: postgres://postgres:postgres@postgres:5432/agent_dashboard
      DASHBOARD_ALLOWED_ORIGINS: "http://localhost:${FRONTEND_HOST_PORT:-3000}"
      DASHBOARD_FRAME_ANCESTORS: "http://localhost:${FRONTEND_HOST_PORT:-3000}"
      PORT: "8000"
    command: >
      sh -lc "if ls apps/server/src/db/migrations/*.sql >/dev/null 2>&1; then
      bun run db:migrate;
      else
      echo 'No SQL migrations found; skipping db:migrate.';
      fi &&
      bun --watch apps/server/src/index.ts"
    ports:
      - "${BACKEND_HOST_PORT:-8000}:8000"
    healthcheck:
      test:
        [
          "CMD-SHELL",
          'bun -e "const r = await fetch(''http://localhost:8000/api/health''); process.exit(r.ok ? 0 : 1)"',
        ]
      interval: 5s
      timeout: 5s
      retries: 20

  frontend:
    image: oven/bun:1
    container_name: pi-dashboard-frontend
    restart: unless-stopped
    working_dir: /app/apps/client
    env_file:
      - ../../agent-builder/.env
    depends_on:
      dependencies:
        condition: service_completed_successfully
      backend:
        condition: service_healthy
    environment:
      PORT: "3000"
      NEXT_TELEMETRY_DISABLED: "1"
    command: sh -lc "bun install && bun run dev --hostname 0.0.0.0 --port 3000"
    ports:
      - "${FRONTEND_HOST_PORT:-3000}:3000"
    volumes:
      - ./apps/client:/app/apps/client
      - pi-dashboard-client-node-modules:/app/apps/client/node_modules
    healthcheck:
      test:
        [
          "CMD-SHELL",
          'bun -e "const r = await fetch(''http://localhost:3000''); process.exit(r.ok ? 0 : 1)"',
        ]
      interval: 5s
      timeout: 5s
      retries: 30

volumes:
  pi-dashboard-node-modules:
  pi-dashboard-client-node-modules:
  pi-dashboard-postgres-data:
COMPOSE

compose_cmd=(docker compose -f docker-compose.remote.yml)
sudo -E "${compose_cmd[@]}" down --remove-orphans >/dev/null 2>&1 || true
sudo -E "${compose_cmd[@]}" up -d

echo "[remote] Waiting for services to become healthy..."
for service in postgres backend frontend; do
  container="pi-dashboard-$service"
  printf "[remote] %s" "$container"
  for _ in $(seq 1 90); do
    status="$(sudo docker inspect --format '{{if .State.Health}}{{.State.Health.Status}}{{else}}{{.State.Status}}{{end}}' "$container" 2>/dev/null || true)"
    if [[ "$status" == "healthy" || "$status" == "running" ]]; then
      printf " is %s\n" "$status"
      break
    fi
    printf "."
    sleep 2
  done

  status="$(sudo docker inspect --format '{{if .State.Health}}{{.State.Health.Status}}{{else}}{{.State.Status}}{{end}}' "$container" 2>/dev/null || true)"
  if [[ "$status" != "healthy" && "$status" != "running" ]]; then
    echo
    echo "[remote] $container did not become healthy. Recent logs:"
    sudo -E "${compose_cmd[@]}" logs --tail=120 "$service"
    exit 1
  fi
done

echo "[remote] Checking backend health inside VM..."
curl -fsS "http://localhost:${BACKEND_HOST_PORT}/api/health" >/dev/null

echo "[remote] Checking frontend inside VM..."
curl -fsS "http://localhost:${FRONTEND_HOST_PORT}" >/dev/null

setup_cloudflare_tunnel() {
  if [[ -z "${CLOUDFLARE_TUNNEL_TOKEN_B64:-}" ]]; then
    echo "[cloudflare] No tunnel token configured. Skipping Cloudflare Tunnel setup."
    return 0
  fi

  local tunnel_token
  tunnel_token="$(printf '%s' "$CLOUDFLARE_TUNNEL_TOKEN_B64" | base64 -d)"

  if ! command -v cloudflared >/dev/null 2>&1; then
    echo "[cloudflare] cloudflared is not installed. Installing..."
    wait_for_apt
    sudo mkdir -p --mode=0755 /usr/share/keyrings
    curl -fsSL https://pkg.cloudflare.com/cloudflare-main.gpg |
      sudo tee /usr/share/keyrings/cloudflare-main.gpg >/dev/null
    echo "deb [signed-by=/usr/share/keyrings/cloudflare-main.gpg] https://pkg.cloudflare.com/cloudflared any main" |
      sudo tee /etc/apt/sources.list.d/cloudflared.list >/dev/null
    wait_for_apt
    sudo apt-get update
    wait_for_apt
    sudo apt-get install -y cloudflared
  else
    echo "[cloudflare] cloudflared is already installed."
  fi

  echo "[cloudflare] Installing Cloudflare Tunnel service for this VM..."
  sudo cloudflared service uninstall >/dev/null 2>&1 || true
  sudo cloudflared service install "$tunnel_token" >/dev/null
  sudo systemctl enable cloudflared >/dev/null
  sudo systemctl restart cloudflared

  echo "[cloudflare] Waiting for cloudflared service..."
  for _ in $(seq 1 30); do
    if sudo systemctl is-active --quiet cloudflared; then
      echo "[cloudflare] cloudflared is active."
      break
    fi
    printf "."
    sleep 2
  done

  if ! sudo systemctl is-active --quiet cloudflared; then
    echo
    echo "[cloudflare] cloudflared did not become active. Recent logs:" >&2
    sudo journalctl -u cloudflared --no-pager -n 80 >&2
    exit 1
  fi

  if [[ -n "${CLOUDFLARE_HOSTNAME:-}" ]]; then
    echo "[cloudflare] Checking public hostname https://${CLOUDFLARE_HOSTNAME} ..."
    for _ in $(seq 1 30); do
      if curl -fsS "https://${CLOUDFLARE_HOSTNAME}" >/dev/null 2>&1; then
        echo "[cloudflare] Public URL is reachable: https://${CLOUDFLARE_HOSTNAME}"
        return 0
      fi
      printf "."
      sleep 5
    done

    echo
    echo "[cloudflare] cloudflared is running, but public hostname is not reachable yet." >&2
    echo "[cloudflare] Check that the tunnel route points ${CLOUDFLARE_HOSTNAME} to http://localhost:${FRONTEND_HOST_PORT}." >&2
    exit 1
  fi
}

setup_cloudflare_tunnel

ensure_gcloud_cli_auth() {
  echo "[gcloud] Checking gcloud CLI on VM..."

  if ! command -v gcloud >/dev/null 2>&1; then
    echo "[gcloud] gcloud is not installed. Installing Google Cloud CLI..."
    wait_for_apt
    sudo apt-get update
    wait_for_apt
    sudo apt-get install -y apt-transport-https ca-certificates gnupg curl
    sudo mkdir -p /usr/share/keyrings

    if [[ ! -f /usr/share/keyrings/cloud.google.gpg ]]; then
      curl -fsSL https://packages.cloud.google.com/apt/doc/apt-key.gpg |
        sudo gpg --dearmor -o /usr/share/keyrings/cloud.google.gpg
    fi

    echo "deb [signed-by=/usr/share/keyrings/cloud.google.gpg] https://packages.cloud.google.com/apt cloud-sdk main" |
      sudo tee /etc/apt/sources.list.d/google-cloud-sdk.list >/dev/null
    wait_for_apt
    sudo apt-get update
    wait_for_apt
    sudo apt-get install -y google-cloud-cli
  else
    echo "[gcloud] gcloud is already installed."
  fi

  if [[ -n "${PROJECT_ID:-}" ]]; then
    echo "[gcloud] Setting default project: ${PROJECT_ID}"
    gcloud config set project "$PROJECT_ID" >/dev/null
  fi

  echo "[gcloud] Verifying VM service account authorization..."
  if ! gcloud auth print-access-token >/dev/null 2>&1; then
    echo "[gcloud] gcloud is installed, but service account auth is not available on this VM." >&2
    echo "[gcloud] Attach a service account to the VM, then run deployment again." >&2
    exit 1
  fi

  local service_account
  service_account="$(
    curl -fsS \
      -H "Metadata-Flavor: Google" \
      "http://metadata.google.internal/computeMetadata/v1/instance/service-accounts/default/email" 2>/dev/null || true
  )"

  if [[ -n "$service_account" ]]; then
    echo "[gcloud] Authorized through VM service account: $service_account"
  else
    echo "[gcloud] Authorized through VM service account."
  fi
}

ensure_gcloud_cli_auth

echo "[remote] Docker deployment finished on VM."
echo "[remote] Frontend: http://localhost:${FRONTEND_HOST_PORT}"
echo "[remote] Backend health: http://localhost:${BACKEND_HOST_PORT}/api/health"
echo "[remote] Postgres host port: ${POSTGRES_HOST_PORT}"
if [[ -n "${CLOUDFLARE_HOSTNAME:-}" ]]; then
  echo "[remote] Cloudflare public frontend: https://${CLOUDFLARE_HOSTNAME}"
fi
REMOTE_SCRIPT

echo "[remote] Remote Docker deployment finished."
