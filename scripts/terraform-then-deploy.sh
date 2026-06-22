#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
TERRAFORM_DIR="$ROOT_DIR/terraform/gcp"
TFVARS_FILE="${TFVARS_FILE:-terraform.tfvars}"

export PATH="/opt/homebrew/bin:/usr/local/bin:$PATH"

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

sanitize_name_prefix() {
  local raw="$1"
  local sanitized
  sanitized="$(
    printf '%s' "$raw" |
      tr '[:upper:]' '[:lower:]' |
      sed -E 's/[^a-z0-9-]+/-/g; s/^-+//; s/-+$//; s/-+/-/g'
  )"

  if [[ ! "$sanitized" =~ ^[a-z] ]]; then
    sanitized="app-${sanitized}"
  fi

  printf '%s' "${sanitized:0:40}"
}

repo_name_prefix() {
  local remote_url repo_name
  remote_url="$(git -C "$ROOT_DIR" config --get remote.origin.url 2>/dev/null || true)"

  if [[ -n "$remote_url" ]]; then
    repo_name="${remote_url##*/}"
    repo_name="${repo_name%.git}"
  else
    repo_name="$(basename "$ROOT_DIR")"
  fi

  sanitize_name_prefix "$repo_name"
}

configure_name_prefix() {
  local tfvars_prefix
  tfvars_prefix="$(tfvar_value name_prefix)"

  if [[ -n "$tfvars_prefix" ]]; then
    echo "[terraform] Name prefix from tfvars: $tfvars_prefix"
    return
  fi

  if [[ -n "${TF_VAR_name_prefix:-}" ]]; then
    TF_VAR_name_prefix="$(sanitize_name_prefix "$TF_VAR_name_prefix")"
    export TF_VAR_name_prefix
    echo "[terraform] Name prefix from TF_VAR_name_prefix: $TF_VAR_name_prefix"
    return
  fi

  TF_VAR_name_prefix="$(repo_name_prefix)"
  export TF_VAR_name_prefix
  echo "[terraform] Name prefix from repo name: $TF_VAR_name_prefix"
}

echo "[pipeline] Starting Terraform first, then Docker deployment."

ensure_terraform() {
  if command -v terraform >/dev/null 2>&1; then
    echo "[terraform] Terraform found: $(terraform version | head -n 1)"
    return
  fi

  echo "[terraform] Terraform is not installed."

  if [[ "$(uname -s)" != "Darwin" ]]; then
    echo "[terraform] Auto-install is currently supported only on macOS with Homebrew." >&2
    echo "[terraform] Please install Terraform manually, then run again." >&2
    exit 127
  fi

  if ! command -v brew >/dev/null 2>&1; then
    echo "[terraform] Homebrew is not installed, so Terraform cannot be installed automatically." >&2
    echo "[terraform] Install Homebrew or Terraform manually, then run again." >&2
    exit 127
  fi

  echo "[terraform] Installing Terraform with Homebrew..."
  brew tap hashicorp/tap
  brew install hashicorp/tap/terraform

  if ! command -v terraform >/dev/null 2>&1; then
    echo "[terraform] Terraform install finished, but terraform is still not available in PATH." >&2
    exit 127
  fi

  echo "[terraform] Terraform installed: $(terraform version | head -n 1)"
}

if ! command -v terraform >/dev/null 2>&1; then
  ensure_terraform
else
  ensure_terraform
fi

if [[ ! -f "$TERRAFORM_DIR/$TFVARS_FILE" ]]; then
  echo "[terraform] Missing tfvars file: $TERRAFORM_DIR/$TFVARS_FILE" >&2
  exit 1
fi

if grep -q "REPLACE_WITH_YOUR_GCP_PROJECT_ID" "$TERRAFORM_DIR/$TFVARS_FILE"; then
  echo "[terraform] Please edit $TERRAFORM_DIR/$TFVARS_FILE and set project_id." >&2
  exit 1
fi

if ! grep -q '^[[:space:]]*existing_subnetwork_name[[:space:]]*=' "$TERRAFORM_DIR/$TFVARS_FILE"; then
  echo "[terraform] Missing existing_subnetwork_name in $TERRAFORM_DIR/$TFVARS_FILE." >&2
  echo "[terraform] The existing VPC is custom subnet mode, so the VM must use a subnet." >&2
  echo "[terraform] Example: existing_subnetwork_name = \"ruh-ai-dev-public-subnet-1\"" >&2
  exit 1
fi

credentials_file_value="$(
  awk -F= '
    /^[[:space:]]*credentials_file[[:space:]]*=/ {
      value=$2
      sub(/^[[:space:]]*/, "", value)
      sub(/[[:space:]]*$/, "", value)
      gsub(/^"|"$/, "", value)
      print value
    }
  ' "$TERRAFORM_DIR/$TFVARS_FILE"
)"

if [[ -n "$credentials_file_value" ]]; then
  if [[ "$credentials_file_value" == "/absolute/path/to/service-account.json" ]]; then
    echo "[terraform] credentials_file still has the placeholder path." >&2
    echo "[terraform] Replace it with the real downloaded service account JSON path." >&2
    echo "[terraform] Example: credentials_file = \"/Users/rapidinnovation/Downloads/terraform-key.json\"" >&2
    exit 1
  fi

  if [[ ! -f "$credentials_file_value" ]]; then
    echo "[terraform] credentials_file does not exist: $credentials_file_value" >&2
    echo "[terraform] Set credentials_file to the real service account JSON file path." >&2
    exit 1
  fi
elif [[ -n "${GOOGLE_APPLICATION_CREDENTIALS:-}" && ! -f "$GOOGLE_APPLICATION_CREDENTIALS" ]]; then
  echo "[terraform] GOOGLE_APPLICATION_CREDENTIALS file does not exist: $GOOGLE_APPLICATION_CREDENTIALS" >&2
  exit 1
else
  echo "[terraform] No credential file configured; using gcloud ADC."
  if ! command -v gcloud >/dev/null 2>&1; then
    echo "[terraform] gcloud is not installed, so ADC cannot be checked." >&2
    echo "[terraform] Install gcloud, then run: gcloud auth application-default login" >&2
    exit 1
  fi

  if ! gcloud auth application-default print-access-token >/dev/null 2>&1; then
    echo "[terraform] ADC is not configured." >&2
    echo "[terraform] Run: gcloud auth application-default login" >&2
    echo "[terraform] Then restart this frontend and click Run Terraform + deploy again." >&2
    exit 1
  fi

  echo "[terraform] ADC is available."
fi

echo "[terraform] Working directory: $TERRAFORM_DIR"
configure_name_prefix
cd "$TERRAFORM_DIR"

run_terraform_command() {
  local label="$1"
  shift
  local log_file
  log_file="$(mktemp)"

  echo "[terraform] $label"
  set +e
  "$@" 2>&1 | tee "$log_file"
  local exit_code="${PIPESTATUS[0]}"
  set -e

  if [[ "$exit_code" -ne 0 ]]; then
    if grep -q "compute.networks.create" "$log_file"; then
      echo "[terraform] Terraform is still trying to create a VPC network." >&2
      echo "[terraform] Check that main.tf uses data.google_compute_network and not google_compute_network." >&2
    elif grep -q "compute.networks.get" "$log_file"; then
      echo "[terraform] Permission problem: Terraform cannot read the existing VPC network." >&2
      echo "[terraform] Ask your GCP admin for compute.networks.get on the existing VPC." >&2
    elif grep -q "compute.subnetworks.get" "$log_file"; then
      echo "[terraform] Permission problem: Terraform cannot read the existing subnet." >&2
      echo "[terraform] Ask your GCP admin for compute.subnetworks.get on the existing subnet." >&2
    elif grep -q "compute.subnetworks.use" "$log_file"; then
      echo "[terraform] Permission problem: Terraform cannot attach the VM to the existing subnet." >&2
      echo "[terraform] Ask your GCP admin for compute.subnetworks.use on the existing subnet." >&2
    elif grep -q "compute.instances.create" "$log_file"; then
      echo "[terraform] Permission problem: your current GCP login cannot create VM instances." >&2
      echo "[terraform] Ask your GCP admin for a VM create role, or a custom role that includes compute.instances.create." >&2
    elif grep -qi "has not been used.*compute.googleapis.com\\|Compute Engine API" "$log_file"; then
      echo "[terraform] GCP setup problem: Compute Engine API is not enabled for this project." >&2
      echo "[terraform] Enable Compute Engine API in project ruh-ai-dev, then run again." >&2
    fi

    rm -f "$log_file"
    exit "$exit_code"
  fi

  rm -f "$log_file"
}

echo "[terraform] terraform init"
terraform init -input=false

project_id="$(tfvar_value project_id)"
zone="$(tfvar_value zone)"
name_prefix="$(tfvar_value name_prefix)"
if [[ -z "$name_prefix" ]]; then
  name_prefix="${TF_VAR_name_prefix:-$(repo_name_prefix)}"
fi
instance_name="${name_prefix}-dashboard"
instance_import_id="projects/${project_id}/zones/${zone}/instances/${instance_name}"

if ! terraform state show google_compute_instance.dashboard >/dev/null 2>&1; then
  echo "[terraform] VM is not in local Terraform state. Checking if it already exists in GCP..."
  if gcloud compute instances describe "$instance_name" \
    --project "$project_id" \
    --zone "$zone" >/dev/null 2>&1; then
    echo "[terraform] Existing VM found in GCP. Importing it into Terraform state..."
    terraform import -input=false -var-file="$TFVARS_FILE" google_compute_instance.dashboard "$instance_import_id"
  else
    echo "[terraform] Existing VM not found. Terraform will create it."
  fi
fi

run_terraform_command "terraform plan" terraform plan -input=false -var-file="$TFVARS_FILE"
run_terraform_command "terraform apply" terraform apply -input=false -auto-approve -var-file="$TFVARS_FILE"

echo "[terraform] Terraform completed successfully."
echo "[deploy] Starting Docker deployment on the created VM."

cd "$ROOT_DIR"
"$ROOT_DIR/scripts/deploy-remote-vm.sh"
