# -----------------------------------------------------------------------------
# outputs.tf — những gì cần sau khi apply: lệnh kết nối, mật khẩu, link giám sát
# -----------------------------------------------------------------------------

output "cluster_name" {
  value = try(google_container_cluster.this[0].name, null)
}

output "get_credentials" {
  description = "Chạy lệnh này để nối kubectl"
  value       = var.enable_gke ? "gcloud container clusters get-credentials ${local.cluster_name} --region ${var.region} --project ${var.project_id}" : null
}

output "argocd_port_forward" {
  value = var.enable_gke ? "kubectl -n argocd port-forward svc/argocd-server 8080:443   # mở https://localhost:8080" : null
}

output "argocd_admin_password" {
  value     = try(data.kubernetes_secret_v1.argocd_admin[0].data["password"], "")
  sensitive = true # xem bằng: terraform output -raw argocd_admin_password
}

output "monitoring_console" {
  value = "https://console.cloud.google.com/monitoring?project=${var.project_id}"
}

output "network" {
  value = {
    vpc    = google_compute_network.vpc.name
    subnet = google_compute_subnetwork.gke.name
    nat    = google_compute_router_nat.nat.name
  }
}

# --- VM giám sát ---
output "monitoring_vm" {
  value = var.monitoring_vm_enabled ? {
    name          = google_compute_instance.monitoring[0].name
    internal_ip   = google_compute_address.monitoring[0].address
    public_ip     = google_compute_address.monitoring_public[0].address
    grafana_url   = "http://${google_compute_address.monitoring_public[0].address}:3000   # user admin, mật khẩu: terraform output -raw grafana_admin_password"
    remote_write  = "http://${google_compute_address.monitoring[0].address}:8428/api/v1/write"
    vmui          = "gcloud compute start-iap-tunnel ${local.mon_name} 8428 --local-host-port=localhost:8428 --zone ${local.mon_zone} --project ${var.project_id}   # mở http://localhost:8428/targets"
    ssh           = "gcloud compute ssh ${local.mon_name} --tunnel-through-iap --zone ${local.mon_zone} --project ${var.project_id}"
    scrape_config = "terraform/monitoring/targets-${var.env_name}.yaml"
  } : null
}

output "grafana_admin_password" {
  value     = try(random_password.grafana_admin[0].result, "")
  sensitive = true # xem bằng: terraform output -raw grafana_admin_password
}
