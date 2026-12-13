# -----------------------------------------------------------------------------
# outputs.tf — những gì cần sau khi apply: lệnh kết nối, mật khẩu, link giám sát
# -----------------------------------------------------------------------------

output "cluster_name" {
  value = google_container_cluster.this.name
}

output "get_credentials" {
  description = "Chạy lệnh này để nối kubectl"
  value       = "gcloud container clusters get-credentials ${google_container_cluster.this.name} --region ${var.region} --project ${var.project_id}"
}

output "argocd_port_forward" {
  value = "kubectl -n argocd port-forward svc/argocd-server 8080:443   # mở https://localhost:8080"
}

output "argocd_admin_password" {
  value     = try(data.kubernetes_secret_v1.argocd_admin.data["password"], "")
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
