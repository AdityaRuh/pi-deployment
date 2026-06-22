provider "google" {
  credentials = var.credentials_file == null ? null : file(var.credentials_file)
  project     = var.project_id
  region      = var.region
  zone        = var.zone
}

locals {
  instance_name       = "${var.name_prefix}-dashboard"
  selected_subnetwork = var.existing_subnetwork_name == null ? null : data.google_compute_subnetwork.existing[0].self_link
  vm_tags             = distinct(concat(["${var.name_prefix}-vm"], var.extra_network_tags))
}

data "google_compute_network" "existing" {
  name = var.existing_network_name
}

data "google_compute_subnetwork" "existing" {
  count  = var.existing_subnetwork_name == null ? 0 : 1
  name   = var.existing_subnetwork_name
  region = var.region
}

resource "google_compute_instance" "dashboard" {
  name         = local.instance_name
  machine_type = var.machine_type
  zone         = var.zone
  tags         = local.vm_tags

  boot_disk {
    initialize_params {
      image = "ubuntu-os-cloud/ubuntu-2404-lts-amd64"
      size  = var.boot_disk_size_gb
      type  = "pd-balanced"
    }
  }

  network_interface {
    network    = data.google_compute_network.existing.self_link
    subnetwork = local.selected_subnetwork

    access_config {
      // Ephemeral public IP.
    }
  }

  metadata = {
    startup-script = file("${path.module}/startup-script.sh")
  }
}
