# Plan: GKE platform one-click (GCP)

Dec 4, 2026 · @Harley

## Mục tiêu và phạm vi

Mục tiêu là một cú bấm: chạy workflow GitHub Actions (hoặc `PROJECT_ID=... ./deploy.sh`) để có cụm GKE đủ VPC, subnet, Cloud NAT, firewall, monitoring và ArgoCD, rồi bấm một lần nữa để xóa sạch.

- **Trong phạm vi:** bật API, VPC và subnet (có range riêng cho pod và service), Cloud Router + Cloud NAT, VPC firewall rule, GKE (node private), Cloud Logging, Cloud Monitoring, Managed Prometheus, ArgoCD, bucket remote state, workflow one-click.
- **Ngoài phạm vi (làm sau):** Grafana, allow-list egress theo FQDN (cần Cloud NGFW, tính phí), ingress và TLS, private endpoint, nhiều môi trường.
- **Cách làm:** không viết sẵn toàn bộ code. Dựng từng lớp, mỗi lớp chạy bằng chính nút one-click rồi kiểm tra xong mới thêm lớp tiếp theo.

## Kiến trúc

&#91;embedded content: kiến trúc · 5 khối theo thứ tự phụ thuộc\]

Cloud NAT phải có trước GKE để node private có đường ra internet khi khởi động. Cloud Logging và Cloud Monitoring nhận log và metric của cluster, còn ArgoCD cần node pool sẵn sàng để chạy.

## Chuẩn bị một lần

Mất khoảng 10–15 phút và chỉ làm một lần; sau đó nút bấm dùng lại được cho mọi bước.

- [x] Project GCP đã **liên kết billing**, tài khoản có quyền Owner (hoặc đủ role để tạo service account và gán IAM)
- [x] Đã cài `gcloud`, `terraform` (>= 1.6), `kubectl`, `gke-gcloud-auth-plugin`, `gh`
- [x] Đặt **budget alert** trên billing account trước khi làm bước 2
- [ ] Repo GitHub chứa code, và một repo GitOps trống cho ArgoCD
- [ ] Tạo service account `tf-oneclick`, gán role, tạo Workload Identity Pool và provider cho repo
- [ ] Đặt secrets `GCP_PROJECT_ID`, `GCP_SERVICE_ACCOUNT`, `GCP_WIF_PROVIDER`
- [ ] Đặt biến `CLUSTER_ADMIN` (ví dụ `user:you@gmail.com`) để bạn dùng được `kubectl`

Các lệnh cụ thể nằm trong `README.md` của project. Provider Workload Identity chỉ tin đúng repo GitHub của bạn, nên không cần lưu key JSON nào.

## Các bước thực hiện

Bảy bước, mỗi bước thêm một lớp và chỉ sang bước sau khi cột "Xong khi" đã đạt.&#32;&#32;&#32;

| Bước | Thêm gì | Xong khi | Lưu ý |
| --- | --- | --- | --- |
| 0. Bộ khung | `versions.tf`, `variables.tf`, `main.tf` (bật API), `deploy.sh`, workflow | Bấm one-click: apply bật API và tạo bucket state, destroy chạy sạch | Làm phần chuẩn bị ở bước này. Sau đó nút bấm đã chạy được |
| 1. Nền | `network.tf` (VPC, subnet, secondary range, Cloud Router) | `gcloud compute networks subnets describe` thấy range `pods` và `services` | Gần như không tốn tiền |
| 2. NAT và firewall | Cloud NAT (trong `network.tf`) và `firewall.tf` | NAT ở trạng thái active, rule deny-all ingress có log | Rẻ hơn Azure Firewall nhiều, nhưng không lọc egress theo FQDN |
| 3. GKE | `gke.tf` | Node Ready, pod `kube-system` Running, pull image thành công | NAT phải có trước vì node là private và cần ra internet |
| 4. Monitoring | `monitoring.tf` (alert) | Logs Explorer thấy log, Metrics Explorer chạy được PromQL | Logging, Monitoring và Managed Prometheus đã bật cùng cluster ở bước 3. Đặt `alert_email` nếu muốn nhận mail |
| 5. ArgoCD | `argocd.tf` | Pod ArgoCD Running, đăng nhập được qua port-forward | Sau đó mới bật `gitops_repo_url` |
| 6. Chốt | Destroy toàn bộ rồi apply lại từ trống | Chạy sạch, không can thiệp tay | Đây là bài test thật của one-click, đừng bỏ qua |

## Quy trình mỗi bước và checklist hoàn thành

Mỗi bước đi qua cùng một vòng bốn việc, dùng đúng nút one-click:

1. Thêm file của bước đó, mở PR, chạy workflow với `action = plan` và đọc kết quả.
2. Chạy lại với `action = apply`, rồi kiểm tra theo cột "Xong khi".
3. Merge PR rồi sang bước tiếp theo. Nếu lỗi, copy log để sửa đúng file đó.
4. Xong buổi thì `destroy` (bước 2–5) để không tốn tiền.

Tiêu chí hoàn thành của cả dự án:

- [ ] `action = plan` không lỗi
- [ ] `kubectl get nodes` thấy Ready, `kubectl -n argocd get pods` thấy Running
- [ ] Log hiện trong Logs Explorer, PromQL trả về metric trong Metrics Explorer
- [ ] Đổi một file trong repo GitOps thì ArgoCD tự sync
- [ ] `action = destroy` xóa sạch, không còn tài nguyên trong RG
- [ ] Chạy được toàn bộ từ trống một lần mà không can thiệp tay (bước 6)

## Rủi ro, chi phí và dọn dẹp

Rủi ro lớn nhất là code chưa được chạy `terraform validate` hay `plan` thật, nên lần `plan` đầu có thể còn lỗi nhỏ; kế đến là chi phí VM, NAT và log.

| Rủi ro | Cách xử lý |
| --- | --- |
| Chưa liên kết billing hoặc chưa bật API | Liên kết billing trước; `deploy.sh` tự bật các API cần thiết |
| Pod pull image bị treo | Kiểm tra Cloud NAT còn active, xem NAT log trong Logs Explorer |
| Thiếu quota (CPU, địa chỉ IP) trong region | Đổi `machine_type` hoặc region, hoặc xin tăng quota |
| Code chưa được validate | Chạy `plan` trước, sửa lỗi attribute nếu có |
| Cluster bị thay thế làm hỏng Helm | Apply `-target` cluster trước, rồi apply toàn bộ |
| Chưa có Grafana | Dùng Metrics Explorer (tab PromQL); thêm Grafana qua ArgoCD sau |
| API endpoint mở công khai | Đặt `authorized_networks` và dùng self-hosted runner |
| Chi phí tăng | `use_spot = true` cho dev, `destroy` khi xong, đặt budget alert |

Dọn dẹp: chạy workflow với `action = destroy`. State nằm trong bucket GCS riêng (`<project>-tfstate`) nên không bị xóa theo.

## Kiến thức network cloud cần nắm

Sáu khái niệm dưới đây là toàn bộ phần network của project: CIDR, VPC và subnet, alias IP của GKE, route, Cloud NAT và firewall. Nắm chắc chúng là đọc hiểu được `network.tf`, `firewall.tf` và `gke.tf`.

### 1. Khái niệm và cách chúng xuất hiện trong project

| Khái niệm | Cần nhớ | Trong project |
| --- | --- | --- |
| CIDR | Dải IP viết `a.b.c.d/n`, có 2^(32−n) địa chỉ. n càng lớn thì dải càng nhỏ | `10.10.0.0/20` có 4096 địa chỉ |
| VPC và subnet | VPC là tài nguyên global, subnet là tài nguyên regional | `vpc-platform-dev` chứa `snet-gke-platform-dev` |
| IP bị giữ | Mỗi dải primary của subnet giữ 4 địa chỉ: network, gateway, kế cuối, broadcast | /20 còn 4092 địa chỉ cho node |
| Range phụ và alias IP | Pod và Service lấy IP từ range phụ của subnet. IP pod là alias IP gắn vào node và được route native trong VPC | range `pods` và `services` |
| Route | Mỗi VPC có sẵn default route 0.0.0.0/0 trỏ ra internet gateway, Cloud NAT cần route này để đi ra | Không phải tự tạo route |
| Cloud NAT | Dịch địa chỉ nguồn (SNAT) cho traffic đi ra của tài nguyên không có IP public, cấu hình trên Cloud Router. Chỉ nhận phản hồi của kết nối do bên trong mở, không nhận kết nối vào chưa được yêu cầu | `nat-platform-dev`, phủ cả range pod |
| Firewall | VPC firewall rule có tính trạng thái. Mỗi VPC có 2 rule ngầm: cho phép egress và chặn ingress, ở priority thấp nhất (65535). Số priority nhỏ thì ưu tiên cao | Rule deny-all ingress (65534) có bật log |
| Node private | Node không có IP public nên chỉ ra internet được qua NAT. Control plane nằm ở một dải /28 riêng, peering vào VPC | `master_cidr = 172.16.0.0/28` |
| Private Google Access | VM chỉ có IP private vẫn gọi được Google API mà không cần NAT | `private_ip_google_access = true` |

Nguồn: [Subnets](https://cloud.google.com/vpc/docs/subnets), [VPC-native clusters](https://cloud.google.com/kubernetes-engine/docs/concepts/alias-ips), [Cloud NAT](https://cloud.google.com/nat/docs/overview), [Cloud NAT và GKE](https://cloud.google.com/nat/docs/nat-product-interactions), [VPC firewall rules](https://cloud.google.com/firewall/docs/firewalls), [IP addressing basics](https://cloud.google.com/blog/topics/developers-practitioners/ip-addressing-options-google-cloud-networking-basics). Các dòng Node private và Private Google Access là kiến thức chung, chưa được tra lại trong lần soạn này.

### 2. Tính CIDR cho project

Công thức: số địa chỉ = 2^(32−n). Mỗi lần giảm n đi 1 thì dải gấp đôi, nên /24 = 256, /23 = 512, /22 = 1024.

| Dải | CIDR | Số địa chỉ | Giới hạn thực tế |
| --- | --- | --- | --- |
| Node (primary của subnet) | `10.10.0.0/20` | 4096 | 4092 sau khi trừ 4 địa chỉ bị giữ |
| Pod (range phụ `pods`) | `10.20.0.0/16` | 65.536 | Mỗi node nhận một khối /24 (256 IP, mặc định tối đa 110 pod), nên tối đa 2^(24−16) = 256 node |
| Service (range phụ `services`) | `10.30.0.0/20` | 4096 | Khoảng 4096 ClusterIP |
| Control plane | `172.16.0.0/28` | 16 | Dải peering, không dùng cho node |

Bốn dải phải không trùng nhau, và không trùng mạng on-premises hay VPC bạn sẽ peering sau này. Nguồn: [Maximum Pods per node](https://cloud.google.com/kubernetes-engine/docs/how-to/flexible-pod-cidr), [VPC-native clusters](https://cloud.google.com/kubernetes-engine/docs/concepts/alias-ips).

### 3. Đường đi của traffic

&#91;embedded content: traffic · 3 đường đi, 1 đường bị chặn\]

Pod ra internet đi qua node rồi tới Cloud NAT, kết nối từ internet vào bị rule deny-all ingress chặn, còn node gọi Google API trực tiếp nhờ Private Google Access. Từ máy bạn, `kubectl` và Helm vào qua endpoint công khai của control plane (có thể giới hạn bằng `authorized_networks`).

### 4. Lỗi network hay gặp và cách kiểm tra

| Triệu chứng | Nguyên nhân thường gặp | Cách kiểm tra |
| --- | --- | --- |
| Pod `ImagePullBackOff` hoặc treo khi pull image | Cloud NAT chưa active hoặc không phủ range pod | `gcloud compute routers nats describe nat-platform-dev --router cr-platform-dev --region <region>`, xem NAT log trong Logs Explorer |
| Admission webhook báo timeout | Control plane không tới được node ở port của webhook | Xem rule `fw-platform-dev-allow-master` (cổng 443, 8443, 9443, 10250, 15017) |
| `kubectl` hoặc Helm không kết nối được | IP của bạn không nằm trong `authorized_networks`, thiếu `gke-gcloud-auth-plugin`, hoặc thiếu quyền `container.admin` | `gcloud container clusters describe` để xem authorized networks, kiểm tra biến `CLUSTER_ADMIN` |
| Báo trùng dải IP khi tạo subnet hoặc cluster | Hai dải CIDR chồng nhau | `gcloud compute networks subnets list`, so với bốn dải ở mục 2 |
| Không thêm được node dù autoscaler muốn | Range pod đã hết khối /24 cho node mới | Tính lại 2^(24−n) với n của range pod |
| Traffic bị chặn mà không biết rule nào | Rule deny hoặc thiếu rule allow | Mở Logs Explorer, lọc log firewall (rule deny-all đã bật log) |

### 5. Mẹo nhớ

- **Phạm vi:** VPC là global, subnet và Cloud Router là regional, VM là zonal. Cloud NAT được cấu hình trên Cloud Router.
- **Firewall:** ingress mặc định chặn, egress mặc định cho. Priority số nhỏ thắng, cùng priority thì deny thắng ([nguồn](https://cloud.google.com/vpc/docs/firewall-policies-overview)).
- **NAT:** chỉ ra, không vào.
- **Range pod:** số node tối đa = 2^(24−n) khi mỗi node nhận một khối /24.
- **IP bị giữ:** dải primary của subnet luôn trừ 4 địa chỉ.

### 6. Tự kiểm tra

Tự trả lời trước rồi mở từng câu để đối chiếu.

- 1\. Vì sao range pod /16 chỉ chứa tối đa 256 node với cấu hình mặc định?

  Mỗi node nhận một khối /24 từ range pod, và /16 chứa 2^(24−16) = 256 khối như vậy.
- 2\. Nếu bỏ Cloud NAT, pod pull image từ quay.io sẽ ra sao?

  Node private không có IP public và không còn đường ra, nên việc pull image thất bại (treo hoặc `ImagePullBackOff`).
- 3\. Pod khác gửi tới node có qua được, dù có rule deny-all ingress ở priority 65534 không?

  Có. Nguồn nằm trong dải subnet, pod hoặc service nên khớp rule allow-internal ở priority 1000, và rule này được xét trước rule deny ở 65534.
- 4\. Vì sao Cloud NAT không giúp kết nối từ internet vào cluster?

  Cloud NAT chỉ dịch traffic đi ra và nhận phản hồi cho kết nối đã mở từ bên trong, không nhận kết nối vào chưa được yêu cầu.
- 5\. Vì sao 10.10.0.0/20 chỉ còn 4092 IP khả dụng?

  4096 trừ 4 địa chỉ bị giữ: network, gateway, kế cuối và broadcast.

### 7. Nơi cấu hình network trên GCP

Mỗi thứ network có ba nơi để cấu hình: trang trong Google Cloud console, lệnh `gcloud`, và resource Terraform. Trong project này cột Terraform đã tạo sẵn mọi thứ; console và `gcloud` dùng để xem, thử và debug.

| Việc cần cấu hình | Trang trong console | `gcloud` | Terraform (file trong project) |
| --- | --- | --- | --- |
| VPC | VPC networks, nút Create VPC network | `gcloud compute networks create NAME --subnet-mode=custom` | `google_compute_network.vpc` (`network.tf`) |
| Subnet, range phụ, Private Google Access, flow logs | Khi tạo subnet trong trang VPC networks, bật Private Google Access | `gcloud compute networks subnets create` với `--range`, `--secondary-range`, `--enable-private-ip-google-access`, `--enable-flow-logs` | `google_compute_subnetwork.gke` (`network.tf`) |
| Cloud Router và Cloud NAT | Cloud NAT, nút Create Cloud NAT gateway (chọn VPC, region, Cloud Router) | `gcloud compute routers create` rồi `gcloud compute routers nats create` | `google_compute_router`, `google_compute_router_nat` (`network.tf`) |
| Firewall rule | Firewall policies, nút Create firewall rule | `gcloud compute firewall-rules create RULE --network --priority --allow` | `google_compute_firewall` (`firewall.tf`) |
| Network của GKE (alias IP, private node, authorized networks) | Trang cluster trong Kubernetes Engine | `gcloud container clusters create` với `--enable-ip-alias`, `--enable-private-nodes`, `--master-ipv4-cidr`, `--enable-master-authorized-networks` | `google_container_cluster.this` (`gke.tf`) |
| Debug connectivity | Network Intelligence Center: Connectivity Tests, Firewall Insights, Network Topology | — | — |

Tên trang là cách tìm nhanh nhất trong ô tìm kiếm của console, vì menu có thể đổi. Muốn tự setup tay để học, làm theo thứ tự dưới đây trong một project thử, xong thì xóa:

1. Tạo VPC ở chế độ custom.
2. Tạo subnet cùng range phụ `pods` và `services`, bật Private Google Access.
3. Tạo Cloud Router và Cloud NAT gắn vào đúng VPC và region.
4. Tạo firewall rule (allow nội bộ, deny ingress còn lại).
5. Tạo cluster GKE private và chọn đúng subnet và hai range phụ.

Lưu ý: một Cloud NAT gateway gắn với một VPC, một region và một Cloud Router, và áp dụng cho mọi tài nguyên trong các subnet của VPC đó. Tài khoản tạo NAT cần role Compute Network Admin (`roles/compute.networkAdmin`). Nguồn: [Set up Public NAT](https://cloud.google.com/nat/docs/set-up-network-address-translation), [Use VPC firewall rules](https://cloud.google.com/vpc/docs/using-firewalls), [Configure a global network firewall policy](https://cloud.google.com/firewall/docs/configure-global-fw-policies), [Network Intelligence Center](https://cloud.google.com/network-intelligence-center/docs/overview). Các cờ `gcloud` cho subnet và GKE và trang cluster trong Kubernetes Engine là kiến thức chung, chưa được tra lại trong lần soạn này.

## Tài liệu tham khảo

Các trang tài liệu chính thức (địa chỉ gốc, chưa mở lại trong lần soạn này):

- [Terraform trên Google Cloud](https://developer.hashicorp.com/terraform/tutorials/gcp-get-started)
- [GKE](https://cloud.google.com/kubernetes-engine/docs)
- [Cloud NAT](https://cloud.google.com/nat/docs/overview)
- [Workload Identity Federation](https://cloud.google.com/iam/docs/workload-identity-federation)
- [Managed Service for Prometheus](https://cloud.google.com/stackdriver/docs/managed-prometheus)
- [ArgoCD](https://argo-cd.readthedocs.io/en/stable/getting_started/)
- [Kubernetes cơ bản](https://kubernetes.io/docs/tutorials/kubernetes-basics/)

* [VPC subnets](https://cloud.google.com/vpc/docs/subnets)
* [VPC firewall rules](https://cloud.google.com/firewall/docs/firewalls)
* [VPC-native clusters (alias IP)](https://cloud.google.com/kubernetes-engine/docs/concepts/alias-ips)
* [Maximum Pods per node](https://cloud.google.com/kubernetes-engine/docs/how-to/flexible-pod-cidr)
