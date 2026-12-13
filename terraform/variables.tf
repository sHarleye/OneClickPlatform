# -----------------------------------------------------------------------------
# variables.tf — MỌI tham số của nền tảng nằm ở đây
# project_id / env_name / region / cluster_admin đến từ deploy.sh (TF_VAR_*)
# -----------------------------------------------------------------------------

# --- Định danh ---
variable "project_id" {
  type        = string
  description = "GCP project ID (đã gắn billing)"
}

variable "env_name" {
  type        = string
  default     = "dev"
  description = "Tên môi trường; quyết định tên tài nguyên platform-<env> và prefix state"
  validation {
    condition     = can(regex("^[a-z][a-z0-9-]{1,15}$", var.env_name))
    error_message = "env_name: chữ thường, số, gạch ngang, 2-16 ký tự."
  }
}

variable "region" {
  type    = string
  default = "asia-southeast1"
}

# --- Mạng (xem mục "Tính CIDR" trong doc) ---
variable "subnet_cidr" {
  type    = string
  default = "10.10.0.0/20" # node: 4092 IP khả dụng
}

variable "pods_cidr" {
  type    = string
  default = "10.20.0.0/16" # tối đa 256 node (mỗi node 1 khối /24)
}

variable "services_cidr" {
  type    = string
  default = "10.30.0.0/20" # ~4096 ClusterIP
}

variable "master_cidr" {
  type    = string
  default = "172.16.0.0/28" # dải control plane, peering vào VPC
}

variable "authorized_networks" {
  type = list(object({
    cidr_block   = string
    display_name = string
  }))
  default     = [] # TODO: điền IP của bạn / runner, ví dụ [{ cidr_block = "1.2.3.4/32", display_name = "home" }]
  description = "Ai được gọi API server (control plane endpoint đang public)"
}

variable "enable_iap_ssh" {
  type    = bool
  default = false
}

# --- Node pool ---
variable "machine_type" {
  type    = string
  default = "e2-standard-4"
}

variable "min_nodes" {
  type    = number
  default = 1
}

variable "max_nodes" {
  type    = number
  default = 5
}

variable "use_spot" {
  type    = bool
  default = false # bật true cho dev để giảm chi phí
}

variable "release_channel" {
  type    = string
  default = "REGULAR"
}

variable "deletion_protection" {
  type    = bool
  default = false # TODO: bật true cho prod
}

# --- Quyền & giám sát ---
variable "cluster_admin" {
  type        = string
  default     = ""
  description = "Ví dụ user:you@gmail.com — được cấp roles/container.admin"
}

variable "alert_email" {
  type    = string
  default = "" # trống = không tạo cảnh báo
}

# --- ArgoCD / GitOps ---
variable "argocd_chart_version" {
  type    = string
  default = "" # TODO: ghim phiên bản chart argo-cd (trống = mới nhất)
}

variable "gitops_repo_url" {
  type        = string
  default     = "https://github.com/sHarleye/OneClickGitops.git"
  description = "Repo GitOps mà app gốc ArgoCD đọc. Đặt \"\" để không tạo app gốc"
}

variable "gitops_repo_path" {
  type    = string
  default = "apps" # thư mục chứa các Application con (trong repo OneClickGitops)
}

variable "gitops_repo_revision" {
  type    = string
  default = "main"
}
