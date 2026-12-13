# -----------------------------------------------------------------------------
# argocd.tf — cài ArgoCD bằng Helm + app gốc (app-of-apps) trỏ tới repo GitOps
# Bước 5. Xong khi: pod ArgoCD Running, đăng nhập được qua port-forward.
# Sau đó mới điền var.gitops_repo_url.
# -----------------------------------------------------------------------------

resource "helm_release" "argocd" {
  count = var.enable_gke ? 1 : 0

  name             = "argocd"
  namespace        = "argocd"
  create_namespace = true

  repository = "https://argoproj.github.io/argo-helm"
  chart      = "argo-cd"
  version    = var.argocd_chart_version == "" ? null : var.argocd_chart_version

  wait    = true
  timeout = 900

  # TODO: values tối thiểu (server.service.type = ClusterIP, tắt dex nếu không dùng SSO...)
  # values = [file("${path.module}/values/argocd.yaml")]

  depends_on = [google_container_node_pool.default] # cần node pool sẵn sàng
}

# App gốc: một Application trỏ vào thư mục chứa các Application con.
# Dùng chart argocd-apps để tránh lỗi CRD chưa có lúc plan (kubernetes_manifest).
resource "helm_release" "root_app" {
  count = var.enable_gke && var.gitops_repo_url != "" ? 1 : 0

  name       = "argocd-root"
  namespace  = "argocd"
  repository = "https://argoproj.github.io/argo-helm"
  chart      = "argocd-apps"

  values = [yamlencode({
    applications = {
      root = {
        namespace = "argocd"
        project   = "default"
        source = {
          repoURL        = var.gitops_repo_url
          targetRevision = var.gitops_repo_revision
          path           = var.gitops_repo_path
          directory      = { recurse = true }
        }
        destination = {
          server    = "https://kubernetes.default.svc"
          namespace = "argocd"
        }
        syncPolicy = {
          automated   = { prune = true, selfHeal = true }
          syncOptions = ["CreateNamespace=true"]
        }
      }
    }
  })]

  # TODO: repo GitOps private => thêm Secret repository (SSH key / GitHub App) cho ArgoCD

  depends_on = [helm_release.argocd]
}

# Mật khẩu admin ban đầu (ArgoCD tự sinh trong Secret này)
data "kubernetes_secret_v1" "argocd_admin" {
  count = var.enable_gke ? 1 : 0
  metadata {
    name      = "argocd-initial-admin-secret"
    namespace = "argocd"
  }
  depends_on = [helm_release.argocd]
}
