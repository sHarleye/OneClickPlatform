# -----------------------------------------------------------------------------
# firewall.tf — rule firewall của VPC
# Bước 2. Xong khi: rule deny-all ingress có log.
# Nhớ: priority số nhỏ thắng; cùng priority thì deny thắng.
# -----------------------------------------------------------------------------

# 1) Cho phép traffic nội bộ: node, pod, service nói chuyện với nhau
resource "google_compute_firewall" "allow_internal" {
  name      = "fw-${local.name}-allow-internal"
  network   = google_compute_network.vpc.id
  priority  = 1000
  direction = "INGRESS"

  source_ranges = [var.subnet_cidr, var.pods_cidr, var.services_cidr]

  allow { protocol = "tcp" }
  allow { protocol = "udp" }
  allow { protocol = "icmp" }
}

# 2) Cho phép control plane gọi node (webhook, kubelet...)
resource "google_compute_firewall" "allow_master" {
  name      = "fw-${local.name}-allow-master"
  network   = google_compute_network.vpc.id
  priority  = 1000
  direction = "INGRESS"

  source_ranges = [var.master_cidr]
  # TODO: giới hạn bằng target_tags / target_service_accounts = [google_service_account.nodes.email]

  allow {
    protocol = "tcp"
    ports    = ["443", "8443", "9443", "10250", "15017"]
  }
}

# 3) (Tùy chọn) SSH qua IAP — chỉ dải 35.235.240.0/20 của IAP
resource "google_compute_firewall" "allow_iap_ssh" {
  count = var.enable_iap_ssh ? 1 : 0

  name          = "fw-${local.name}-allow-iap-ssh"
  network       = google_compute_network.vpc.id
  priority      = 1000
  direction     = "INGRESS"
  source_ranges = ["35.235.240.0/20"]

  allow {
    protocol = "tcp"
    ports    = ["22"]
  }
}

# 4) Chặn mọi ingress còn lại, có log để debug
resource "google_compute_firewall" "deny_all_ingress" {
  name          = "fw-${local.name}-deny-all-ingress"
  network       = google_compute_network.vpc.id
  priority      = 65534 # ngay trên rule ngầm 65535
  direction     = "INGRESS"
  source_ranges = ["0.0.0.0/0"]

  deny { protocol = "all" }

  # TODO: bật log
  # log_config { metadata = "INCLUDE_ALL_METADATA" }
}
