# -----------------------------------------------------------------------------
# main.tf — quy ước đặt tên + bật API
# Bước 0 (bộ khung). Xong khi: apply bật API, destroy chạy sạch.
# -----------------------------------------------------------------------------
locals {
  name = "platform-${var.env_name}" # tiền tố chung: mỗi env một bộ tài nguyên riêng

  # Tên tài nguyên dùng ở các file khác
  vpc_name     = "vpc-${local.name}"
  subnet_name  = "snet-gke-${local.name}"
  router_name  = "cr-${local.name}"
  nat_name     = "nat-${local.name}"
  cluster_name = "gke-${local.name}"

  labels = {
    env        = var.env_name
    managed-by = "terraform"
    stack      = "gke-oneclick"
  }

  apis = [
    "compute.googleapis.com",
    "container.googleapis.com",
    "logging.googleapis.com",
    "monitoring.googleapis.com",
    "iam.googleapis.com",
    "cloudresourcemanager.googleapis.com",
    # TODO: thêm API khác nếu cần (vd. artifactregistry.googleapis.com)
  ]
}

resource "google_project_service" "apis" {
  for_each = toset(local.apis)

  service            = each.value
  disable_on_destroy = false # không tắt API khi destroy (tránh làm hỏng thứ khác trong project)
}
