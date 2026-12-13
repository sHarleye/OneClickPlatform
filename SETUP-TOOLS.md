# Cài đặt công cụ: gcloud, terraform, gke-gcloud-auth-plugin

Ngày cài: 2026-12-04 · Máy: Ubuntu 24.04 (x86_64), shell zsh

Mọi thứ được cài vào thư mục home (không cần `sudo`).

| Công cụ                | Phiên bản          | Vị trí                                               |
|------------------------|--------------------|------------------------------------------------------|
| Google Cloud CLI       | 594.0.1            | `~/google-cloud-sdk/`                                |
| gke-gcloud-auth-plugin | (component gcloud) | `~/google-cloud-sdk/bin/gke-gcloud-auth-plugin`      |
| Terraform              | 1.17.3             | `~/.local/bin/terraform`                             |
| kubectl (có sẵn)       | v1.37.2            | `~/.local/bin/kubectl`                               |

## 0. Kiểm tra môi trường ban đầu

```bash
cat /etc/os-release | head -4
uname -m
which gcloud terraform gke-gcloud-auth-plugin kubectl
terraform version          # đã có sẵn v1.17.1 -> cần nâng lên 1.17.3
kubectl version --client   # đã có sẵn v1.37.2
```

## 1. Cài Google Cloud CLI (gcloud)

Cài bằng bản tarball chính thức vào `~/google-cloud-sdk`:

```bash
cd ~
curl -fsSLO https://dl.google.com/dl/cloudsdk/channels/rapid/downloads/google-cloud-cli-linux-x86_64.tar.gz
tar -xzf google-cloud-cli-linux-x86_64.tar.gz
rm google-cloud-cli-linux-x86_64.tar.gz

./google-cloud-sdk/install.sh --quiet \
  --usage-reporting=false \
  --path-update=true \
  --command-completion=true \
  --rc-path="$HOME/.zshrc"
```

Installer đã thêm vào cuối `~/.zshrc` (bản backup: `~/.zshrc.backup`):

```bash
# The next line updates PATH for the Google Cloud SDK.
if [ -f '/home/huytai102/google-cloud-sdk/path.zsh.inc' ]; then . '/home/huytai102/google-cloud-sdk/path.zsh.inc'; fi

# The next line enables shell command completion for gcloud.
if [ -f '/home/huytai102/google-cloud-sdk/completion.zsh.inc' ]; then . '/home/huytai102/google-cloud-sdk/completion.zsh.inc'; fi
```

## 2. Cài gke-gcloud-auth-plugin

```bash
export PATH="$HOME/google-cloud-sdk/bin:$PATH"   # hoặc mở terminal mới
gcloud components install gke-gcloud-auth-plugin --quiet
```

## 3. Cập nhật Terraform 1.17.1 → 1.17.3

Tải binary chính thức từ HashiCorp, kiểm tra SHA256 rồi ghi đè vào `~/.local/bin`:

```bash
mkdir -p /tmp/tf && cd /tmp/tf
curl -fsSLO https://releases.hashicorp.com/terraform/1.17.3/terraform_1.17.3_linux_amd64.zip
curl -fsSLO https://releases.hashicorp.com/terraform/1.17.3/terraform_1.17.3_SHA256SUMS
grep linux_amd64.zip terraform_1.17.3_SHA256SUMS | sha256sum -c -   # -> OK
unzip -o -q terraform_1.17.3_linux_amd64.zip terraform
mv terraform ~/.local/bin/terraform
```

## 4. Kiểm tra sau khi cài

```bash
gcloud version
gke-gcloud-auth-plugin --version
terraform version
which gcloud gke-gcloud-auth-plugin terraform
```

Kết quả:

```
Google Cloud SDK 594.0.1
bq 2.1.42
bundled-python3-unix 3.14.9
Kubernetes v37.0.0-22-gb501ae55e        # gke-gcloud-auth-plugin
Terraform v1.17.3
```

## 5. Bước tiếp theo (chưa chạy — cần làm thủ công)

Mở terminal mới (hoặc `source ~/.zshrc`), sau đó đăng nhập:

```bash
gcloud init                              # đăng nhập + chọn project, region/zone mặc định
gcloud auth application-default login    # credential cho Terraform (provider google)

# Sau khi đã có cluster GKE:
gcloud container clusters get-credentials <CLUSTER_NAME> --region <REGION> --project <PROJECT_ID>
kubectl get nodes
```
