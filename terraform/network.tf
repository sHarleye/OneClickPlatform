# -----------------------------------------------------------------------------
# network.tf — VPC, subnet (+ range phụ cho pod/service), Cloud Router, Cloud NAT
# Bước 1: VPC + subnet + router.  Bước 2: Cloud NAT.
# -----------------------------------------------------------------------------

resource "google_compute_network" "vpc" {
  name                    = local.vpc_name
  auto_create_subnetworks = false # chế độ custom: tự định nghĩa subnet
  routing_mode            = "REGIONAL"

  depends_on = [google_project_service.apis]
}

resource "google_compute_subnetwork" "gke" {
  name                     = local.subnet_name
  region                   = var.region
  network                  = google_compute_network.vpc.id
  ip_cidr_range            = var.subnet_cidr # dải primary cho node
  private_ip_google_access = true            # node private vẫn gọi được Google API

  secondary_ip_range {
    range_name    = "pods"
    ip_cidr_range = var.pods_cidr
  }

  secondary_ip_range {
    range_name    = "services"
    ip_cidr_range = var.services_cidr
  }

  # TODO: bật flow log (aggregation_interval, flow_sampling, metadata)
  # log_config { ... }
}

resource "google_compute_router" "router" {
  name    = local.router_name
  region  = var.region
  network = google_compute_network.vpc.id
}

# ---- Bước 2 ----------------------------------------------------------------
resource "google_compute_router_nat" "nat" {
  name                               = local.nat_name
  router                             = google_compute_router.router.name
  region                             = var.region
  nat_ip_allocate_option             = "AUTO_ONLY"                     # NAT tự cấp IP public
  source_subnetwork_ip_ranges_to_nat = "ALL_SUBNETWORKS_ALL_IP_RANGES" # phủ cả range pod

  # TODO: chỉ ghi log lỗi
  # log_config {
  #   enable = true
  #   filter = "ERRORS_ONLY"
  # }

  # TODO(tùy chọn): min_ports_per_vm, enable_dynamic_port_allocation nếu nhiều pod gọi ra ngoài
}
