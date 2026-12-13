# -----------------------------------------------------------------------------
# monitoring_vm.tf — VM giám sát tập trung: VictoriaMetrics + Grafana + node-exporter
#
# Luồng thêm target:
#   1. Sửa terraform/monitoring/targets-<env>.yaml (job -> danh sách "IP:Port")
#   2. Push lên main -> HCP Terraform tự plan -> bạn xem plan -> Confirm & Apply trên web
#   3. Terraform cập nhật metadata `scrape-config` của VM (KHÔNG tạo lại VM)
#   4. Service monitoring-sync trên VM thấy metadata đổi -> ghi /opt/monitoring/scrape.yml
#      -> gửi SIGHUP cho VictoriaMetrics để nạp lại (tương đương "restart")
#   5. Grafana (datasource VictoriaMetrics có sẵn) thấy metric mới
#
# VM nằm trong subnet GKE, có IP public tĩnh: Grafana mở thẳng tại http://<IP public>:3000
# (chỉ cổng 3000, giới hạn bằng var.grafana_allowed_cidrs). VictoriaMetrics :8428 KHÔNG có
# đăng nhập nên chỉ mở cho nội bộ VPC và IAP tunnel.
# -----------------------------------------------------------------------------

locals {
  mon_name = "vm-monitoring-${var.env_name}"
  mon_zone = var.monitoring_vm_zone != "" ? var.monitoring_vm_zone : "${var.region}-a"

  # File target theo env; chưa có file thì chỉ scrape chính VM giám sát
  mon_targets_file = "${path.module}/monitoring/targets-${var.env_name}.yaml"
  mon_targets_raw  = fileexists(local.mon_targets_file) ? file(local.mon_targets_file) : ""
  # File chỉ có comment / trống => {}; YAML sai cú pháp thì vẫn báo lỗi khi plan
  mon_targets = length(regexall("(?m)^[^#\\s]", local.mon_targets_raw)) > 0 ? yamldecode(local.mon_targets_raw) : {}

  # Cấu hình scrape kiểu Prometheus mà VictoriaMetrics đọc (-promscrape.config)
  mon_scrape_config = yamlencode({
    global = { scrape_interval = var.monitoring_scrape_interval }
    scrape_configs = concat(
      [
        { job_name = "victoriametrics", static_configs = [{ targets = ["localhost:8428"] }] },
        { job_name = "monitoring-vm", static_configs = [{ targets = ["localhost:9100"] }] },
      ],
      [for job, targets in local.mon_targets : {
        job_name       = job
        static_configs = [{ targets = targets }]
      }]
    )
  })
}

# --- Service account riêng cho VM (chỉ ghi log / metric hệ thống) -----------
resource "google_service_account" "monitoring" {
  count        = var.monitoring_vm_enabled ? 1 : 0
  account_id   = "sa-monitoring-${var.env_name}"
  display_name = "Monitoring VM (${local.name})"
}

resource "google_project_iam_member" "monitoring" {
  for_each = var.monitoring_vm_enabled ? toset([
    "roles/logging.logWriter",
    "roles/monitoring.metricWriter",
  ]) : toset([])
  project = var.project_id
  role    = each.value
  member  = "serviceAccount:${google_service_account.monitoring[0].email}"
}

# --- IP nội bộ cố định: các exporter / vmagent trỏ remote_write về đây ------
resource "google_compute_address" "monitoring" {
  count        = var.monitoring_vm_enabled ? 1 : 0
  name         = "ip-${local.mon_name}"
  region       = var.region
  subnetwork   = google_compute_subnetwork.gke.id
  address_type = "INTERNAL"
}

# IP public tĩnh: giữ nguyên khi VM bị tạo lại, URL Grafana không đổi
resource "google_compute_address" "monitoring_public" {
  count        = var.monitoring_vm_enabled ? 1 : 0
  name         = "ip-${local.mon_name}-public"
  region       = var.region
  address_type = "EXTERNAL"
  network_tier = "PREMIUM"
}

resource "random_password" "grafana_admin" {
  count   = var.monitoring_vm_enabled ? 1 : 0
  length  = 20
  special = false
}

# --- VM ---------------------------------------------------------------------
resource "google_compute_instance" "monitoring" {
  count        = var.monitoring_vm_enabled ? 1 : 0
  name         = local.mon_name
  zone         = local.mon_zone
  machine_type = var.monitoring_vm_machine_type
  tags         = ["monitoring"]
  labels       = local.labels

  boot_disk {
    initialize_params {
      image = "debian-cloud/debian-12"
      size  = var.monitoring_vm_disk_gb # dữ liệu metric nằm ở /opt/monitoring/vm-data
      type  = "pd-balanced"
    }
  }

  network_interface {
    subnetwork = google_compute_subnetwork.gke.id
    network_ip = google_compute_address.monitoring[0].address

    access_config {
      nat_ip = google_compute_address.monitoring_public[0].address # IP public cho Grafana
    }
  }

  service_account {
    email  = google_service_account.monitoring[0].email
    scopes = ["https://www.googleapis.com/auth/cloud-platform"]
  }

  shielded_instance_config {
    enable_secure_boot          = true
    enable_vtpm                 = true
    enable_integrity_monitoring = true
  }

  # Dùng `metadata` (không dùng metadata_startup_script) để đổi script / target
  # chỉ cập nhật tại chỗ, không tạo lại VM và không mất dữ liệu.
  metadata = {
    enable-oslogin = "TRUE"
    startup-script = templatefile("${path.module}/templates/monitoring-startup.sh.tftpl", {
      vm_image            = var.monitoring_images.victoriametrics
      grafana_image       = var.monitoring_images.grafana
      node_exporter_image = var.monitoring_images.node_exporter
      retention           = var.monitoring_retention
      grafana_root_url    = "http://${google_compute_address.monitoring_public[0].address}:3000"
    })
    scrape-config          = local.mon_scrape_config
    grafana-admin-password = random_password.grafana_admin[0].result
  }

  allow_stopping_for_update = true

  # VM có IP public nên tự ra internet tải image, không phụ thuộc Cloud NAT
  depends_on = [google_project_iam_member.monitoring]
}

# --- Firewall: Grafana public (chỉ cổng 3000) -----------------------------
resource "google_compute_firewall" "allow_grafana" {
  count = var.monitoring_vm_enabled && length(var.grafana_allowed_cidrs) > 0 ? 1 : 0

  name          = "fw-${local.name}-allow-grafana"
  network       = google_compute_network.vpc.id
  priority      = 1000
  direction     = "INGRESS"
  source_ranges = var.grafana_allowed_cidrs
  target_tags   = ["monitoring"]

  allow {
    protocol = "tcp"
    ports    = ["3000"]
  }
}

# --- Firewall: IAP được vào SSH, Grafana, VictoriaMetrics UI ---------------
resource "google_compute_firewall" "allow_iap_monitoring" {
  count = var.monitoring_vm_enabled ? 1 : 0

  name          = "fw-${local.name}-allow-iap-monitoring"
  network       = google_compute_network.vpc.id
  priority      = 1000
  direction     = "INGRESS"
  source_ranges = ["35.235.240.0/20"] # dải của IAP TCP forwarding
  target_tags   = ["monitoring"]

  allow {
    protocol = "tcp"
    ports    = ["22", "3000", "8428"]
  }
}

# --- Cho cluster_admin mở IAP tunnel (Grafana) và SSH bằng OS Login --------
resource "google_project_iam_member" "monitoring_access" {
  for_each = var.monitoring_vm_enabled && var.cluster_admin != "" ? toset([
    "roles/iap.tunnelResourceAccessor",
    "roles/compute.osAdminLogin",
  ]) : toset([])
  project = var.project_id
  role    = each.value
  member  = var.cluster_admin
}
