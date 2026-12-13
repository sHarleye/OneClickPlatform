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
  }

  # Partial config: bucket và prefix do deploy.sh truyền qua -backend-config
  backend "gcs" {}
}

provider "google" {
  project = var.project_id
  region  = var.region
}

# --- Provider Kubernetes / Helm: nối vào cụm GKE vừa tạo (dùng từ bước 5) ---
data "google_client_config" "default" {}

provider "kubernetes" {
  host                   = "https://${google_container_cluster.this.endpoint}"
  token                  = data.google_client_config.default.access_token
  cluster_ca_certificate = base64decode(google_container_cluster.this.master_auth[0].cluster_ca_certificate)
}

provider "helm" {
  # Helm provider v3 dùng cú pháp thuộc tính `kubernetes = { ... }`
  kubernetes = {
    host                   = "https://${google_container_cluster.this.endpoint}"
    token                  = data.google_client_config.default.access_token
    cluster_ca_certificate = base64decode(google_container_cluster.this.master_auth[0].cluster_ca_certificate)
  }
}
