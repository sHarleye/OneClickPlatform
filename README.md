# OneClickPlatform

Dựng nền tảng GKE (VPC, NAT, firewall, cluster private, giám sát, ArgoCD) bằng **một nút bấm** trên GitHub Actions.
Mọi thứ chạy *trong* cụm nằm ở repo [OneClickGitops](https://github.com/sHarleye/OneClickGitops) và được ArgoCD đồng bộ.

| Repo | Chứa gì | Ai áp dụng |
|---|---|---|
| **OneClickPlatform** (repo này) | `terraform/`, `bootstrap.sh`, `deploy.sh`, workflow | GitHub Actions → Terraform → GCP |
| **OneClickGitops** | `apps/` (Application con), `workloads/` (Kustomize) | ArgoCD trong cụm, tự kéo từ Git |

## Luồng tổng thể

```text
 (1 lần)  bootstrap.sh ──► GCP: SA tf-oneclick + WIF pool/provider
                     └──► GitHub: secrets GCP_PROJECT_ID / GCP_SERVICE_ACCOUNT / GCP_WIF_PROVIDER

 (one-click) Actions ▸ "Provision GKE platform" ▸ Run workflow (env, region, action)
     │
     ├─ google-github-actions/auth: OIDC token GitHub ──WIF──► đội lốt SA tf-oneclick (không key JSON)
     └─ deploy.sh
          ├─ bật serviceusage + cloudresourcemanager
          ├─ tạo bucket gs://<project>-tfstate (versioning)
          ├─ terraform init  (backend gcs, prefix platform/<env>)
          └─ terraform plan | apply | destroy
                 main.tf       bật API
                 network.tf    VPC, subnet (+ range pods/services), Cloud Router, NAT
                 firewall.tf   rule firewall
                 gke.tf        SA node, cluster private regional, node pool autoscale
                 monitoring.tf cảnh báo (nếu có alert_email)
                 argocd.tf     Helm argo-cd  ──►  app gốc "root" ──► OneClickGitops/apps
                                                                     │
                 ArgoCD (trong cụm) ◄────────── kéo Git mỗi ~3 phút ─┘
                   root ─► apps/sample-app.yaml ─► workloads/sample-app/overlays/dev ─► namespace sample-app
```

## Chạy lần đầu

1. **Chuẩn bị**: project GCP đã gắn billing; máy có `gcloud auth login` và `gh auth login` (hoặc dùng Cloud Shell).
2. **Bootstrap (1 lần cho mỗi project)**:
   ```bash
   PROJECT_ID=<project-id> REPO=sHarleye/OneClickPlatform CLUSTER_ADMIN=user:<email> ./bootstrap.sh
   ```
3. **One-click**: GitHub → Actions → *Provision GKE platform* → *Run workflow*
   - `action = plan` trước để xem thay đổi, rồi chạy lại với `action = apply` (~15–25 phút).
   - `targets` để trống = dựng tất cả; có thể dựng từng lớp, vd. `google_compute_network.vpc`.
4. **Kiểm tra** (lệnh in ở bước *In Outputs*):
   ```bash
   gcloud container clusters get-credentials gke-platform-dev --region asia-southeast1 --project <project-id>
   kubectl -n argocd get applications           # root, sample-app: Synced / Healthy
   kubectl -n sample-app get pods
   kubectl -n argocd get secret argocd-initial-admin-secret -o jsonpath='{.data.password}' | base64 -d
   kubectl -n argocd port-forward svc/argocd-server 8080:443   # https://localhost:8080, user admin
   ```

## Sau khi có nền

- **Đổi hạ tầng**: mở PR sửa `terraform/` → workflow *Plan on pull request* chạy `plan` → merge → bấm *Run workflow* `apply`.
- **Đổi ứng dụng**: chỉ sửa repo OneClickGitops → merge → ArgoCD tự sync. Không cần chạy lại workflow này.
- **Môi trường mới**: Run workflow với `env_name = staging` → bộ tài nguyên `platform-staging` + state riêng `platform/staging`.
- **Dọn dẹp**: Run workflow với `action = destroy` (bucket state giữ lại).

Tài liệu thiết kế: `gke-project-overview.md`, `gke-plan-one-click.md`, `docs/index.html`
(viết khi `gitops/` còn nằm chung repo — nay đã tách sang OneClickGitops, `gitops_repo_path = "apps"`).
