# Dự án GKE one-click: tổng quan và quy trình dựng cụm mới

Dec 11, 2026 · @Harley

## Dự án này là gì

Đây là bộ mã Terraform kèm hai script và một workflow GitHub Actions, dựng cả nền tảng Kubernetes trên GCP chỉ với một lần bấm nút. Đầu vào là một project GCP đã gắn billing, tên môi trường (ví dụ `dev`) và region. Đầu ra là một cụm GKE private nằm trong VPC riêng, có Cloud NAT, firewall, giám sát và ArgoCD sẵn sàng nhận ứng dụng từ Git.

Bộ mã chia làm ba lớp:

- Lớp setup, chạy một lần: `bootstrap.sh` tạo service account cho CI và cho GitHub đăng nhập GCP mà không cần key JSON.
- Lớp chạy: workflow `provision.yml` gọi `deploy.sh`, script này tạo bucket lưu state rồi chạy Terraform.
- Lớp hạ tầng: thư mục `terraform/` mô tả mạng, cụm GKE, giám sát và ArgoCD.

## Để làm gì

Dự án thay việc dựng cụm Kubernetes bằng tay (nhiều lệnh, dễ sai thứ tự, khó lặp lại) bằng một quy trình chạy giống nhau ở mọi lần. Cùng một mã cho ra cùng một nền tảng, nên dựng thêm cụm hay dựng lại sau khi xóa đều không cần nhớ từng bước.

Nên dùng khi:

- Cần nhiều môi trường giống nhau (`dev`, `staging`, `prod`), mỗi môi trường một cụm riêng.
- Cần dựng nhanh để thử rồi xóa, ví dụ lab, demo, kiểm thử.
- Muốn mạng, firewall và giám sát được mô tả bằng mã, có lịch sử thay đổi trong Git.
- Muốn ứng dụng sau này được triển khai bằng GitOps qua ArgoCD, không `kubectl apply` tay.

Chưa phù hợp khi:

- Cần chặn egress theo tên miền (FQDN): Cloud NAT chỉ cho hoặc không cho ra ngoài, không lọc theo tên miền.
- Cần Grafana quản lý sẵn: bộ này dùng Google Managed Prometheus và Cloud Monitoring, chưa cài Grafana.
- Cần cụm private hoàn toàn kể cả control plane: endpoint hiện để public, giới hạn bằng danh sách mạng được phép.

## Cái gì được tạo ra

Mỗi lần `apply` tạo ra bảy nhóm tài nguyên, từ mạng đến ứng dụng, mỗi nhóm nằm trong một file Terraform riêng.

| Nhóm | Tạo ra | File | Giá trị mặc định |
| --- | --- | --- | --- |
| API | Bật compute, container, logging, monitoring, iam và các API khác | `main.tf` | Không tắt API khi destroy |
| Mạng | VPC chế độ custom, một subnet có range phụ cho pod và service, Private Google Access, flow log | `network.tf` | Subnet 10.10.0.0/20, pod 10.20.0.0/16, service 10.30.0.0/20 |
| Đường ra | Cloud Router và Cloud NAT cho node private ra Internet | `network.tf` | NAT tự cấp IP, chỉ ghi log lỗi |
| Firewall | Cho phép traffic nội bộ, cho phép master gọi node, chặn ingress còn lại, SSH qua IAP tùy chọn | `firewall.tf` | Master 172.16.0.0/28, rule chặn ở độ ưu tiên 65534 |
| Cụm GKE | Cluster với node private, Workload Identity, Dataplane V2, node pool tự co giãn, service account riêng cho node | `gke.tf` | e2-standard-4, 1 đến 5 node, kênh REGULAR, có tùy chọn spot |
| Giám sát | Cloud Logging, Cloud Monitoring, Managed Prometheus; cảnh báo CPU node trên 80% gửi email nếu có `alert_email` | `gke.tf`, `monitoring.tf` | Cảnh báo tắt nếu không điền email |
| ArgoCD | Cài bằng Helm vào namespace `argocd`; app gốc (app-of-apps) tùy chọn trỏ tới repo GitOps | `argocd.tf` | App gốc chỉ tạo khi điền `gitops_repo_url` |

Ngoài ra `outputs.tf` in ra lệnh lấy credentials, lệnh port-forward ArgoCD, mật khẩu admin và link tới trang giám sát.

## Cấu trúc repo

Repo có bốn phần, mỗi phần một việc, và chỉ `terraform/` mô tả hạ tầng.

```text
gke-platform/
├── bootstrap.sh                      # chạy 1 lần: service account, WIF, secrets GitHub
├── deploy.sh                         # bucket state + terraform init/plan/apply/destroy
├── .github/workflows/provision.yml   # nút Run workflow
└── terraform/
    ├── versions.tf     # provider, backend gcs
    ├── variables.tf    # mọi tham số (project, region, CIDR, node...)
    ├── main.tf         # bật API
    ├── network.tf      # VPC, subnet, Router, NAT
    ├── firewall.tf     # rule firewall
    ├── gke.tf          # service account node, cluster, node pool
    ├── monitoring.tf   # cảnh báo
    ├── argocd.tf       # ArgoCD qua Helm
    └── outputs.tf      # lệnh kết nối, mật khẩu
```

Terraform không tự tạo được service account và bucket state của chính nó, vì cần chúng mới chạy được. Vì vậy `bootstrap.sh` tạo service account cùng Workload Identity Federation, còn `deploy.sh` tạo bucket trước khi gọi Terraform.

## Mỗi lần lên một cụm mới thì như thế nào

Dựng cụm mới trong cùng một project chỉ cần đổi tên môi trường rồi bấm Run workflow; phần setup chỉ làm một lần cho mỗi cặp project và repo.

&#91;embedded content: quy trình dựng cụm mới · 1 điểm quyết định\]

Nếu `plan` chưa đúng thì sửa mã hoặc tham số rồi chạy lại `plan`; chỉ khi đúng mới chạy `apply`.

### Làm một lần cho mỗi project và repo

1. Gắn billing cho project GCP.
2. Chạy `PROJECT_ID=<project> REPO=<org>/<repo> ./bootstrap.sh` trong Cloud Shell, đã đăng nhập `gcloud` và `gh`.
3. Script tạo service account, Workload Identity Federation, ba secret (`GCP_PROJECT_ID`, `GCP_SERVICE_ACCOUNT`, `GCP_WIF_PROVIDER`) và biến `CLUSTER_ADMIN` trên repo. Chạy lại nhiều lần không hỏng gì.

### Làm mỗi cụm mới

1. Vào GitHub, tab Actions, chọn Provision GKE platform, bấm Run workflow.
2. Nhập `env_name` mới (ví dụ `staging`) và `region`, chọn `plan` để xem trước sẽ tạo gì.
3. Đọc kết quả `plan`. Nếu đúng, chạy lại với `apply`.
4. Chờ workflow xong (giới hạn 60 phút), mở log để lấy phần Outputs.
5. Chạy lệnh `get_credentials` để nối `kubectl`, rồi lệnh port-forward để mở ArgoCD.

Mỗi `env_name` là một cụm độc lập vì hai lý do: state được lưu ở `platform/<env_name>` trong bucket `<project>-tfstate`, và tên tài nguyên đều có tiền tố `platform-<env_name>`. Vì thế `staging` có VPC, NAT và cụm riêng, không đụng tới `dev`. Chạy lại với `env_name` đã có sẽ cập nhật cụm đó, không tạo cụm thứ hai.

### Tham số có thể đổi cho từng cụm

| Tham số | Đổi ở đâu | Mặc định |
| --- | --- | --- |
| `env_name` | Ô nhập của workflow | `dev` |
| `region` | Ô nhập của workflow | `asia-southeast1` |
| `action` | Ô chọn của workflow (`plan`, `apply`, `destroy`) | `apply` |
| `machine_type`, `min_nodes`, `max_nodes`, `use_spot` | Sửa `terraform/variables.tf` | `e2-standard-4`, 1, 5, tắt |
| `subnet_cidr`, `pods_cidr`, `services_cidr` | Sửa `terraform/variables.tf` | 10.10.0.0/20, 10.20.0.0/16, 10.30.0.0/20 |
| `gitops_repo_url` | Sửa `terraform/variables.tf` | trống, chưa nối repo GitOps |

Mỗi cụm có VPC riêng nên dùng cùng dải CIDR ở nhiều môi trường là được, trừ khi sau này nối peering hoặc VPN giữa chúng. Workflow hiện dùng một secret `GCP_PROJECT_ID`, nên một repo phục vụ một project; muốn dựng cụm ở project khác thì chạy lại `bootstrap.sh` cho repo khác hoặc thêm input project vào workflow.

Thời gian chạy thực tế chưa đo, vì mã chưa chạy trên project thật.

## Vận hành sau khi có cụm

Mọi thay đổi hạ tầng đi qua cùng một đường: sửa mã Terraform, chạy `plan`, đọc kết quả, rồi chạy `apply`. Không sửa tài nguyên trên console GCP, vì lần chạy sau Terraform sẽ ghi đè về đúng như mã.

- Kết nối `kubectl`: chạy lệnh `get_credentials` trong Outputs. Runner CI là service account nên tài khoản của bạn chỉ dùng được `kubectl` khi đã được cấp quyền qua biến `CLUSTER_ADMIN`.
- Mở ArgoCD: chạy lệnh port-forward trong Outputs, rồi đăng nhập bằng tài khoản `admin` và mật khẩu lấy từ output `argocd_admin_password`.
- Đưa ứng dụng lên: điền `gitops_repo_url`, ArgoCD sẽ tự đồng bộ các app trong repo đó qua app gốc.
- Xem giám sát: dùng link `monitoring_console` trong Outputs tới Cloud Monitoring.
- Xóa cụm: chạy workflow với `destroy` và đúng `env_name` cần xóa. Bucket state không bị xóa theo, nên có thể dựng lại sau.

## Giới hạn, chi phí và rủi ro

Rủi ro lớn nhất hiện tại là mã chưa được kiểm chứng bằng `terraform validate` hay chạy thật, nên lần đầu luôn chạy `plan` và đọc kỹ trước khi `apply`.

| Mục | Hiện trạng | Cách xử lý |
| --- | --- | --- |
| Kiểm chứng mã | Chưa chạy `terraform validate`, chỉ kiểm cú pháp script và YAML | Chạy `plan` trước, sửa lỗi nếu có |
| Chi phí | Cụm, node, NAT và log tính tiền liên tục khi cụm còn sống; chưa ước tính số cụ thể | `destroy` môi trường không dùng; dùng `use_spot` cho dev |
| Control plane | Endpoint public, giới hạn bằng `authorized_networks` | Điền danh sách IP được phép; cân nhắc cụm private hoàn toàn |
| Egress | Cloud NAT không lọc theo tên miền | Thêm giải pháp riêng nếu cần allowlist FQDN |
| Quyền CI | Service account CI có nhiều vai trò admin cho gọn | Thu hẹp sau khi pipeline chạy ổn định |
| Xóa nhầm | `deletion_protection` đang tắt để `destroy` chạy được | Bật lại cho môi trường `prod` |
| Helm trên cụm mới | Provider Helm phụ thuộc cụm; nếu cụm bị thay thế, lần chạy đó có thể lỗi | Chạy lại workflow sau khi cụm đã dựng xong |
| Grafana | Chưa có, chỉ dùng Cloud Monitoring và Managed Prometheus | Cài Grafana qua ArgoCD nếu cần |

## Việc nên làm tiếp theo

- [ ] Chạy `bootstrap.sh` trên project thật.
- [ ] Chạy workflow với `plan`, đọc kết quả và sửa lỗi Terraform nếu có.
- [ ] Chạy `apply` cho `dev`, đo thời gian thực tế và chi phí mỗi ngày rồi ghi lại vào doc này.
- [ ] Điền `authorized_networks` để giới hạn ai gọi được control plane.
- [ ] Tạo repo GitOps và điền `gitops_repo_url` để ArgoCD nhận ứng dụng đầu tiên.
- [ ] Thêm bước tự động chạy `plan` khi mở pull request.
