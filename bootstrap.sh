#!/usr/bin/env bash
# =============================================================================
# bootstrap.sh — CHẠY MỘT LẦN cho mỗi cặp (project GCP, repo GitHub)
#
# Việc của script:
#   1. Bật các API tối thiểu để tạo IAM / WIF
#   2. Tạo service account `tf-oneclick` cho CI và gán role
#   3. Tạo Workload Identity Pool + Provider chỉ tin đúng repo GitHub của bạn
#   4. Ghi 3 secret + 1 variable lên repo bằng `gh`
#
# Cách chạy (Cloud Shell hoặc máy đã `gcloud auth login` và `gh auth login`):
#   PROJECT_ID=my-project REPO=sHarleye/OneClickPlatform CLUSTER_ADMIN=user:me@example.com ./bootstrap.sh
#
# Yêu cầu: idempotent — chạy lại nhiều lần không hỏng gì.
# =============================================================================
set -euo pipefail

: "${PROJECT_ID:?Cần PROJECT_ID}"
: "${REPO:?Cần REPO dạng org/repo}"
CLUSTER_ADMIN="${CLUSTER_ADMIN:-}"          # ví dụ user:you@gmail.com

SA_NAME="tf-oneclick"
SA_EMAIL="${SA_NAME}@${PROJECT_ID}.iam.gserviceaccount.com"
POOL_ID="github-pool"
PROVIDER_ID="github-provider"

# TODO(bước 0): rà lại danh sách role. Hiện để rộng cho gọn,
# thu hẹp sau khi pipeline chạy ổn (xem mục "Quyền CI" trong doc).
SA_ROLES=(
  roles/compute.admin
  roles/container.admin
  roles/iam.serviceAccountAdmin
  roles/iam.serviceAccountUser
  roles/resourcemanager.projectIamAdmin
  roles/serviceusage.serviceUsageAdmin
  roles/monitoring.admin
  roles/logging.admin
  roles/storage.admin
)

log() { printf '\n==> %s\n' "$*"; }

enable_apis() {
  log "Bật API cho IAM / WIF"
  gcloud services enable \
    iam.googleapis.com iamcredentials.googleapis.com sts.googleapis.com \
    cloudresourcemanager.googleapis.com serviceusage.googleapis.com \
    --project "$PROJECT_ID"
}

create_service_account() {
  log "Tạo service account $SA_EMAIL (nếu chưa có)"
  gcloud iam service-accounts describe "$SA_EMAIL" --project "$PROJECT_ID" >/dev/null 2>&1 \
    || gcloud iam service-accounts create "$SA_NAME" --project "$PROJECT_ID" \
         --display-name "Terraform one-click CI"

  for role in "${SA_ROLES[@]}"; do
    gcloud projects add-iam-policy-binding "$PROJECT_ID" \
      --member "serviceAccount:${SA_EMAIL}" --role "$role" --condition=None >/dev/null
  done
}

create_wif() {
  log "Tạo Workload Identity Pool + Provider cho repo $REPO"
  local project_number
  project_number="$(gcloud projects describe "$PROJECT_ID" --format='value(projectNumber)')"

  # Pool: mỗi project một pool `github-pool`
  gcloud iam workload-identity-pools describe "$POOL_ID" \
      --project "$PROJECT_ID" --location global >/dev/null 2>&1 \
    || gcloud iam workload-identity-pools create "$POOL_ID" \
         --project "$PROJECT_ID" --location global \
         --display-name "GitHub Actions"

  # Provider OIDC: chỉ tin token do GitHub Actions phát cho đúng repo $REPO
  gcloud iam workload-identity-pools providers describe "$PROVIDER_ID" \
      --project "$PROJECT_ID" --location global --workload-identity-pool "$POOL_ID" >/dev/null 2>&1 \
    || gcloud iam workload-identity-pools providers create-oidc "$PROVIDER_ID" \
         --project "$PROJECT_ID" --location global --workload-identity-pool "$POOL_ID" \
         --display-name "GitHub OIDC" \
         --issuer-uri "https://token.actions.githubusercontent.com" \
         --attribute-mapping "google.subject=assertion.sub,attribute.repository=assertion.repository" \
         --attribute-condition "assertion.repository=='${REPO}'"

  # Cho workflow của repo $REPO được "đội lốt" service account CI
  gcloud iam service-accounts add-iam-policy-binding "$SA_EMAIL" \
    --project "$PROJECT_ID" \
    --role roles/iam.workloadIdentityUser \
    --member "principalSet://iam.googleapis.com/projects/${project_number}/locations/global/workloadIdentityPools/${POOL_ID}/attribute.repository/${REPO}" \
    >/dev/null
}

set_github_secrets() {
  log "Ghi secrets / variables lên GitHub repo $REPO"
  local project_number provider
  project_number="$(gcloud projects describe "$PROJECT_ID" --format='value(projectNumber)')"
  provider="projects/${project_number}/locations/global/workloadIdentityPools/${POOL_ID}/providers/${PROVIDER_ID}"

  gh secret set GCP_PROJECT_ID      --repo "$REPO" --body "$PROJECT_ID"
  gh secret set GCP_SERVICE_ACCOUNT --repo "$REPO" --body "$SA_EMAIL"
  gh secret set GCP_WIF_PROVIDER    --repo "$REPO" --body "$provider"
  [[ -n "$CLUSTER_ADMIN" ]] && gh variable set CLUSTER_ADMIN --repo "$REPO" --body "$CLUSTER_ADMIN"
}

enable_apis
create_service_account
create_wif
set_github_secrets
log "Xong. Vào tab Actions → Provision GKE platform → Run workflow."
