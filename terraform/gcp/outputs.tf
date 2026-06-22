output "instance_name" {
  description = "Compute Engine instance name."
  value       = google_compute_instance.dashboard.name
}

output "instance_external_ip" {
  description = "Public IP address for the PI Skeleton VM."
  value       = google_compute_instance.dashboard.network_interface[0].access_config[0].nat_ip
}

output "frontend_url" {
  description = "PI Skeleton dashboard frontend URL."
  value       = "http://${google_compute_instance.dashboard.network_interface[0].access_config[0].nat_ip}:${var.frontend_port}"
}

output "backend_health_url" {
  description = "PI Skeleton backend health URL."
  value       = "http://${google_compute_instance.dashboard.network_interface[0].access_config[0].nat_ip}:${var.backend_port}/api/health"
}

output "postgres_connection_hint" {
  description = "Postgres connection string from an allowed source IP."
  value       = "postgres://postgres:postgres@${google_compute_instance.dashboard.network_interface[0].access_config[0].nat_ip}:${var.postgres_host_port}/agent_dashboard"
  sensitive   = true
}
