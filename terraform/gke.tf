# -----------------------------------------------------------------------------
# gke.tf — service account cho node, cluster GKE private, node pool
# Bước 3. Xong khi: node Ready, pod kube-system Running, pull image được.
# Bước 4 (giám sát) cũng bật ở đây: logging_config / monitoring_config.
# -----------------------------------------------------------------------------

# --- Service account riêng cho node (không dùng default compute SA) ---------
resource "google_service_account" "nodes" {
  count        = var.enable_gke ? 1 : 0
  account_id   = "sa-gke-${var.env_name}"
  display_name = "GKE nodes (${local.name})"
}

resource "google_project_iam_member" "nodes" {
  for_each = var.enable_gke ? toset([
    "roles/logging.logWriter",
    "roles/monitoring.metricWriter",
    "roles/monitoring.viewer",
    "roles/stackdriver.resourceMetadata.writer",
    "roles/artifactregistry.reader",
  ]) : toset([])
  project = var.project_id
  role    = each.value
  member  = "serviceAccount:${google_service_account.nodes[0].email}"
}

# --- Cluster ----------------------------------------------------------------
resource "google_container_cluster" "this" {
  count    = var.enable_gke ? 1 : 0
  name     = local.cluster_name
  location = var.region # regional cluster

  network    = google_compute_network.vpc.id
  subnetwork = google_compute_subnetwork.gke.id

  # Xóa default node pool, tự quản node pool bên dưới.
  # TODO: provider mới báo deprecated — với GKE >= 1.36.4 có thể bỏ 2 dòng này
  # và đặt initial_node_count = 0 (xem warning của `terraform validate`).
  remove_default_node_pool = true
  initial_node_count       = 1
  deletion_protection      = var.deletion_protection

  release_channel { channel = var.release_channel }

  # VPC-native: pod/service lấy IP từ range phụ
  ip_allocation_policy {
    cluster_secondary_range_name  = "pods"
    services_secondary_range_name = "services"
  }

  # Node private, control plane endpoint public (giới hạn bằng authorized_networks)
  private_cluster_config {
    enable_private_nodes    = true
    enable_private_endpoint = false
    master_ipv4_cidr_block  = var.master_cidr
  }

  # TODO: master_authorized_networks_config với dynamic "cidr_blocks" lặp qua var.authorized_networks

  datapath_provider = "ADVANCED_DATAPATH" # Dataplane V2

  workload_identity_config {
    workload_pool = "${var.project_id}.svc.id.goog"
  }

  # --- Bước 4: giám sát ---
  logging_config {
    enable_components = ["SYSTEM_COMPONENTS", "WORKLOADS"]
  }
  monitoring_config {
    enable_components = ["SYSTEM_COMPONENTS"]
    managed_prometheus { enabled = true }
  }

  resource_labels = local.labels

  # NAT phải có trước: node private cần đường ra để pull image khi khởi động
  depends_on = [google_compute_router_nat.nat]
}

# --- Node pool tự co giãn ---------------------------------------------------
resource "google_container_node_pool" "default" {
  count    = var.enable_gke ? 1 : 0
  name     = "np-default"
  cluster  = google_container_cluster.this[0].id
  location = var.region

  autoscaling {
    min_node_count = var.min_nodes # chú ý: regional => số node x số zone
    max_node_count = var.max_nodes
  }

  management {
    auto_repair  = true
    auto_upgrade = true
  }

  node_config {
    machine_type    = var.machine_type
    spot            = var.use_spot
    service_account = google_service_account.nodes[0].email
    oauth_scopes    = ["https://www.googleapis.com/auth/cloud-platform"]
    labels          = local.labels

    workload_metadata_config { mode = "GKE_METADATA" }

    # TODO: disk_size_gb, disk_type, shielded_instance_config
  }
}

# --- Cho tài khoản của bạn dùng kubectl --------------------------------------
resource "google_project_iam_member" "cluster_admin" {
  count   = var.enable_gke && var.cluster_admin != "" ? 1 : 0
  project = var.project_id
  role    = "roles/container.admin"
  member  = var.cluster_admin
}
