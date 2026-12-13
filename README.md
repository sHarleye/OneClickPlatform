# OneClickPlatform

Dựng nền tảng GKE (VPC, NAT, firewall, cluster private, giám sát, ArgoCD) và VM giám sát (VictoriaMetrics + Grafana)
bằng Terraform chạy trên **HCP Terraform** (app.terraform.io): push code → xem plan trên web → **Confirm & Apply**.
Mọi thứ chạy *trong* cụm nằm ở repo [OneClickGitops](https://github.com/sHarleye/OneClickGitops) và được ArgoCD đồng bộ.

| Repo / dịch vụ | Chứa gì | Ai áp dụng |
|---|---|---|
| **OneClickPlatform** (repo này) | `terraform/`, `bootstrap.sh` | HCP Terraform → GCP, chỉ khi bạn bấm Confirm & Apply |
| **HCP Terraform** workspace | state, lịch sử plan/apply, biến (`project_id`, `enable_gke`...) | — |
| **OneClickGitops** | `apps/` (Application con), `workloads/` (Kustomize) | ArgoCD trong cụm, tự kéo từ Git |

## Luồng

```text
 (1 lần)  Web HCP: tạo org, nối GitHub, tạo workspace oneclick-platform-dev (VCS → repo này)
          bootstrap.sh ──► GCP: SA tf-oneclick + WIF chỉ tin HCP Terraform của org bạn
                      └──► HCP: workspace (thư mục terraform/, auto-apply TẮT, biến, dynamic credentials)

 (mỗi lần) git push lên main có sửa terraform/**
     │
     ▼  HCP Terraform nhận webhook, tự chạy
   terraform plan   (đăng nhập GCP bằng OIDC → WIF → SA tf-oneclick, không key JSON)
     │
     ▼  app.terraform.io → workspace → Runs → run mới nhất
   Bạn xem plan: "+ create / ~ update / - destroy" từng resource
     ├─ Confirm & Apply  → terraform apply ĐÚNG plan đó
     └─ Discard run      → không có gì thay đổi

   Mở PR sửa terraform/** → HCP chạy speculative plan (chỉ xem, không apply được), gắn kết quả lên PR.

 Tài nguyên (terraform/):
   main.tf          bật API              network.tf   VPC, subnet, Cloud Router, NAT
   firewall.tf      rule firewall        monitoring_vm.tf  VM giám sát: VictoriaMetrics + Grafana (IP public)
   gke.tf           cluster + node pool  ┐
   monitoring.tf    cảnh báo email       ├ chỉ khi enable_gke = true
   argocd.tf        ArgoCD + app gốc ────┘──► OneClickGitops/apps ──► ArgoCD tự sync
```

## Chạy lần đầu

1. **Trên app.terraform.io** (~2 phút):
   - Tạo organization (gói Free đủ dùng cho dự án nhỏ).
   - *Organization Settings → Version Control → Providers*: nối GitHub, cấp quyền repo `sHarleye/OneClickPlatform`.
   - *Workspaces → New → Version Control Workflow* → chọn repo `OneClickPlatform` → tên `oneclick-platform-dev`
     → **Create** (các cài đặt khác bootstrap.sh sẽ chỉnh).
2. **Trên máy** (cần `gcloud`, `jq`, `curl`; project GCP đã gắn billing):
   ```bash
   gcloud auth login
   terraform login            # lấy token HCP Terraform, lưu ở ~/.terraform.d/credentials.tfrc.json
   PROJECT_ID=<project-id> TFC_ORG=<org> CLUSTER_ADMIN=user:<email> ENABLE_GKE=false ./bootstrap.sh
   ```
   `ENABLE_GKE=false`: lần đầu chỉ dựng mạng + VM giám sát. Muốn dựng cả GKE: bỏ biến này (mặc định `true`).
3. **Chạy plan đầu tiên**: push code lên `main`, hoặc trên workspace bấm **New run → Plan and apply**.
4. **Xem và duyệt**: workspace → **Runs** → mở run → đọc plan → **Confirm & Apply** (ghi chú lý do nếu muốn).
5. **Outputs**: tab **Outputs** của workspace có `monitoring_vm.grafana_url`, lệnh `get_credentials`...

Muốn bật GKE sau đó: workspace → **Variables** → đổi `enable_gke` thành `true` → New run → xem plan → Confirm & Apply.

## VM giám sát (VictoriaMetrics + Grafana)

`terraform/monitoring_vm.tf` dựng VM `vm-monitoring-<env>` (Debian 12, IP nội bộ + **IP public tĩnh**) chạy
3 container: **VictoriaMetrics** (`:8428`, lưu metric, scrape target), **Grafana** (`:3000`, datasource VictoriaMetrics
tạo sẵn), **node-exporter** (`:9100`, metric của chính VM).

Cổng mở ra internet: **chỉ 3000 (Grafana)**, từ `grafana_allowed_cidrs` (mặc định `0.0.0.0/0` — nên thu hẹp, đặt
trong Variables của workspace với HCL bật, vd. `["203.0.113.10/32"]`). VictoriaMetrics không có đăng nhập nên `:8428`
chỉ mở cho nội bộ VPC và IAP tunnel.

Sau khi apply ~3–5 phút (VM tải Docker image), mở `grafana_url` ở tab Outputs. User `admin`, mật khẩu
(sensitive nên HCP không hiện) lấy bằng:

```bash
gcloud compute instances describe vm-monitoring-dev --zone asia-southeast1-a --project <project-id> --format=json \
  | jq -r '.metadata.items[] | select(.key=="grafana-admin-password").value'
```

**Thêm target `IP:Port`** — sửa `terraform/monitoring/targets-<env>.yaml`:

```yaml
node:                 # job_name
  - 10.10.0.21:9100   # IP:Port đang expose /metrics
mysql:
  - 10.10.0.30:9104
```

Push lên `main` → HCP plan (chỉ thấy `~ metadata` của VM thay đổi) → Confirm & Apply. VM **không** bị tạo lại;
service `monitoring-sync` trên VM thấy metadata đổi, ghi `/opt/monitoring/scrape.yml` và gửi SIGHUP để
VictoriaMetrics nạp lại — không cần SSH vào restart tay.

**VictoriaMetrics UI / SSH** (qua IAP, không lộ ra internet):

```bash
gcloud compute start-iap-tunnel vm-monitoring-dev 8428 --local-host-port=localhost:8428 --zone asia-southeast1-a --project <project-id>
# mở http://localhost:8428/targets
gcloud compute ssh vm-monitoring-dev --tunnel-through-iap --zone asia-southeast1-a --project <project-id>
```

Target phải đi tới được từ VM: cùng VPC (subnet, dải pod GKE đã được rule `allow-internal` cho phép) hoặc qua peering/VPN.
Pod GKE đổi IP liên tục nên không hợp với `IP:Port` tĩnh — trong cụm nên chạy **vmagent** (qua OneClickGitops)
và `remote_write` về `http://<IP nội bộ VM>:8428/api/v1/write`.

## Kiểm tra GKE (khi `enable_gke = true`)

```bash
gcloud container clusters get-credentials gke-platform-dev --region asia-southeast1 --project <project-id>
kubectl -n argocd get applications           # root, sample-app: Synced / Healthy
kubectl -n sample-app get pods
kubectl -n argocd get secret argocd-initial-admin-secret -o jsonpath='{.data.password}' | base64 -d
kubectl -n argocd port-forward svc/argocd-server 8080:443   # https://localhost:8080, user admin
```

## Vận hành

- **Đổi hạ tầng**: sửa `terraform/` → push (hoặc PR để xem speculative plan trước) → Runs → Confirm & Apply.
  Push không đụng `terraform/**` (README, docs) thì HCP không chạy.
- **Đổi ứng dụng**: chỉ sửa repo OneClickGitops → merge → ArgoCD tự sync. Không cần HCP.
- **Môi trường mới**: tạo workspace `oneclick-platform-staging` trên web, rồi `ENV_NAME=staging ./bootstrap.sh`
  (state riêng, tài nguyên riêng `platform-staging`).
- **Dọn dẹp**: workspace → *Settings → Destruction and Deletion* → **Queue destroy plan** → xem → Confirm & Apply.
- **Plan từ máy** (không apply): `export TF_CLOUD_ORGANIZATION=<org> TF_WORKSPACE=oneclick-platform-dev`,
  `cd terraform && terraform init && terraform plan` — plan chạy trên HCP, log trả về terminal. Apply từ CLI bị chặn
  với workspace nối VCS: mọi apply đều đi qua nút Confirm & Apply trên web.

Tài liệu thiết kế: `gke-project-overview.md`, `gke-plan-one-click.md`, `docs/index.html` — viết cho phương án cũ
(GitHub Actions + state trên GCS, `gitops/` chung repo); nay đã chuyển sang HCP Terraform và tách OneClickGitops.
