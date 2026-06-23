variable "project_id" {
  description = "GCP project ID where the PI Skeleton VM will be created."
  type        = string
}

variable "credentials_file" {
  description = "Optional path to a GCP service account JSON key. Prefer GOOGLE_APPLICATION_CREDENTIALS for local/CI usage."
  type        = string
  default     = null
  sensitive   = true
}

variable "region" {
  description = "GCP region for regional resources."
  type        = string
  default     = "us-central1"
}

variable "zone" {
  description = "GCP zone for the VM."
  type        = string
  default     = "us-central1-a"
}

variable "name_prefix" {
  description = "Prefix used for resource names. If omitted from terraform.tfvars, scripts/terraform-then-deploy.sh derives it from the Git repo name."
  type        = string
  default     = "pi-skeleton"
}

variable "existing_network_name" {
  description = "Name of the already-created VPC network where the VM should be placed."
  type        = string
}

variable "existing_subnetwork_name" {
  description = "Optional existing subnet name in var.region. Leave null if the VPC is auto-mode or GCP can pick the subnet."
  type        = string
  default     = null
}

variable "extra_network_tags" {
  description = "Extra network tags to attach to the VM so existing firewall rules can match it."
  type        = list(string)
  default     = []
}

variable "machine_type" {
  description = "Compute Engine machine type."
  type        = string
  default     = "e2-medium"
}

variable "boot_disk_size_gb" {
  description = "Boot disk size in GB."
  type        = number
  default     = 30
}

variable "allow_stopping_for_update" {
  description = "Allow Terraform to stop/start the VM when changing fields such as service account or machine type."
  type        = bool
  default     = true
}

variable "vm_service_account_email" {
  description = "Optional service account email to attach to the VM for metadata server / gcloud authentication."
  type        = string
  default     = null
}

variable "vm_service_account_scopes" {
  description = "OAuth scopes granted to the VM service account. IAM roles still control what the service account can do."
  type        = list(string)
  default     = ["https://www.googleapis.com/auth/cloud-platform"]
}

variable "frontend_port" {
  description = "Host port exposed for the PI dashboard frontend."
  type        = number
  default     = 3000
}

variable "backend_port" {
  description = "Host port exposed for the PI dashboard backend."
  type        = number
  default     = 8000
}

variable "postgres_host_port" {
  description = "Host port exposed for Postgres. Set app_source_ranges carefully if exposing this."
  type        = number
  default     = 55432
}
