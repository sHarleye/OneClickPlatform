# -----------------------------------------------------------------------------
# versions.tf — phiên bản Terraform, provider và backend lưu state
# Bước 0 (bộ khung)
# -----------------------------------------------------------------------------
terraform {
  required_version = ">= 1.6"

  required_providers {
    google = {
      source  = "hashicorp/google"
      version = ">= 6.0" # TODO: ghim phiên bản cụ thể sau lần `init` đầu (xem .terraform.lock.hcl)
    }
    helm = {
      source  = "hashicorp/helm"
      version = ">= 3.0"
    }
    kubernetes = {
      source  = "hashicorp/kubernetes"
      version = ">= 2.30"
    }
    random = {
      source  = "hashicorp/random"
      version = ">= 3.6"
    }
  }

  # State + plan/apply chạy trên HCP Terraform (app.terraform.io).
  # Workspace nối VCS với repo này: push lên main -> HCP tự plan -> bạn "Confirm & Apply" trên web.
  # Organization lấy từ biến môi trường TF_CLOUD_ORGANIZATION (HCP tự đặt khi chạy remote;
  # chạy CLI trên máy thì export TF_CLOUD_ORGANIZATION=<org> trước `terraform init`).
  cloud {
    workspaces {
      tags = ["oneclick-platform"] # mỗi env một workspace: oneclick-platform-dev, -staging...
    }
  }
}

provider "google" {
  project = var.project_id
  region  = var.region
}

# --- Provider Kubernetes / Helm: nối vào cụm GKE vừa tạo (dùng từ bước 5) ---
data "google_client_config" "default" {}

# enable_gke = false => không có cụm, hai provider này không được dùng tới
locals {
  gke_host = try("https://${google_container_cluster.this[0].endpoint}", null)
  gke_ca   = try(base64decode(google_container_cluster.this[0].master_auth[0].cluster_ca_certificate), null)
}

provider "kubernetes" {
  host                   = local.gke_host
  token                  = data.google_client_config.default.access_token
  cluster_ca_certificate = local.gke_ca
}

provider "helm" {
  # Helm provider v3 dùng cú pháp thuộc tính `kubernetes = { ... }`
  kubernetes = {
    host                   = local.gke_host
    token                  = data.google_client_config.default.access_token
    cluster_ca_certificate = local.gke_ca
  }
}
