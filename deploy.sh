#!/usr/bin/env bash
# =============================================================================
# deploy.sh — được workflow gọi, hoặc chạy tay:
#   PROJECT_ID=my-project ENV_NAME=dev REGION=asia-southeast1 ACTION=plan ./deploy.sh
#
# Việc của script:
#   1. Bật 2 API mà Terraform cần để tự bật các API còn lại
#   2. Tạo bucket state <project>-tfstate (nếu chưa có), bật versioning
#   3. terraform init với backend gcs, prefix platform/<env_name>
#   4. terraform plan | apply | destroy  (có thể giới hạn bằng TARGETS)
# =============================================================================
set -euo pipefail

: "${PROJECT_ID:?Cần PROJECT_ID}"
ENV_NAME="${ENV_NAME:-dev}"
REGION="${REGION:-asia-southeast1}"
ACTION="${ACTION:-plan}"                    # plan | apply | destroy
TARGETS="${TARGETS:-}"                      # tùy chọn: dựng từng lớp, vd. "google_compute_network.vpc google_compute_subnetwork.gke"

STATE_BUCKET="${PROJECT_ID}-tfstate"
STATE_PREFIX="platform/${ENV_NAME}"
TF_DIR="$(cd "$(dirname "$0")" && pwd)/terraform"

# Biến truyền vào Terraform (TF_VAR_* được Terraform tự đọc)
export TF_VAR_project_id="$PROJECT_ID"
export TF_VAR_env_name="$ENV_NAME"
export TF_VAR_region="$REGION"
# TF_VAR_cluster_admin được workflow đặt từ vars.CLUSTER_ADMIN

echo "==> Bật serviceusage + cloudresourcemanager"
gcloud services enable serviceusage.googleapis.com cloudresourcemanager.googleapis.com \
  --project "$PROJECT_ID"

echo "==> Bucket state gs://${STATE_BUCKET}"
if ! gcloud storage buckets describe "gs://${STATE_BUCKET}" >/dev/null 2>&1; then
  # TODO: chọn location cho bucket (mặc định theo REGION)
  gcloud storage buckets create "gs://${STATE_BUCKET}" \
    --project "$PROJECT_ID" --location "$REGION" --uniform-bucket-level-access
  gcloud storage buckets update "gs://${STATE_BUCKET}" --versioning
fi

cd "$TF_DIR"
terraform init -input=false -reconfigure \
  -backend-config="bucket=${STATE_BUCKET}" \
  -backend-config="prefix=${STATE_PREFIX}"

TARGET_ARGS=()
for t in $TARGETS; do TARGET_ARGS+=("-target=$t"); done

case "$ACTION" in
  plan)    terraform plan    -input=false "${TARGET_ARGS[@]}" ;;
  apply)   terraform apply   -input=false -auto-approve "${TARGET_ARGS[@]}" ;;
  destroy) terraform destroy -input=false -auto-approve "${TARGET_ARGS[@]}" ;;
  *) echo "ACTION phải là plan | apply | destroy"; exit 1 ;;
esac

# TODO(rủi ro Helm): nếu cluster bị thay thế, apply 2 pha:
#   terraform apply -target=google_container_cluster.this -auto-approve && terraform apply -auto-approve
