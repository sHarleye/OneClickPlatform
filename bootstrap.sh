#!/usr/bin/env bash
# =============================================================================
# bootstrap.sh — CHẠY MỘT LẦN cho mỗi cặp (project GCP, workspace HCP Terraform)
#
# Trước khi chạy (làm tay trên web, ~2 phút — xem README "Chạy lần đầu"):
#   - Có organization trên app.terraform.io, đã nối GitHub (Settings → Version Control)
#   - Tạo workspace kiểu "Version Control Workflow" trỏ tới repo OneClickPlatform
#   - `terraform login` trên máy (hoặc export TFC_TOKEN=<user/team token>)
#
# Việc của script:
#   1. Bật các API tối thiểu cho IAM / WIF
#   2. Tạo service account `tf-oneclick` mà HCP Terraform dùng để tạo tài nguyên, gán role
#   3. Tạo Workload Identity Pool + Provider OIDC chỉ tin HCP Terraform của đúng organization,
#      và chỉ workspace $TFC_WORKSPACE được "đội lốt" service account (không có key JSON)
#   4. Cấu hình workspace qua API: thư mục terraform/, chỉ chạy khi đổi terraform/**,
#      auto-apply = TẮT (luôn chờ bạn Confirm & Apply), tag, biến Terraform + biến dynamic credentials
#
# Cách chạy:
#   PROJECT_ID=my-project TFC_ORG=my-org CLUSTER_ADMIN=user:me@example.com ./bootstrap.sh
#   # chỉ dựng VM giám sát trước (chưa tạo GKE):  ENABLE_GKE=false ...
#
# Idempotent — chạy lại nhiều lần không hỏng gì (biến workspace được cập nhật).
# =============================================================================
set -euo pipefail

: "${PROJECT_ID:?Cần PROJECT_ID}"
: "${TFC_ORG:?Cần TFC_ORG (tên organization trên app.terraform.io)}"
ENV_NAME="${ENV_NAME:-dev}"
TFC_WORKSPACE="${TFC_WORKSPACE:-oneclick-platform-${ENV_NAME}}"
REGION="${REGION:-asia-southeast1}"
CLUSTER_ADMIN="${CLUSTER_ADMIN:-}"          # ví dụ user:you@gmail.com
ENABLE_GKE="${ENABLE_GKE:-true}"            # false = chỉ mạng + VM giám sát
TFC_HOST="${TFC_HOST:-app.terraform.io}"

SA_NAME="tf-oneclick"
SA_EMAIL="${SA_NAME}@${PROJECT_ID}.iam.gserviceaccount.com"
POOL_ID="hcp-terraform"
PROVIDER_ID="hcp-terraform"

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
)

log() { printf '\n==> %s\n' "$*"; }

# Token HCP Terraform: TFC_TOKEN hoặc file do `terraform login` tạo
TFC_TOKEN="${TFC_TOKEN:-$(jq -r --arg h "$TFC_HOST" '.credentials[$h].token // empty' \
  "${HOME}/.terraform.d/credentials.tfrc.json" 2>/dev/null || true)}"
: "${TFC_TOKEN:?Chưa có token HCP Terraform: chạy 'terraform login' hoặc export TFC_TOKEN}"

tfc() { # tfc METHOD PATH [JSON]
  local data=()
  if [[ $# -ge 3 ]]; then data=(--data "$3"); fi
  curl -fsS -X "$1" "https://${TFC_HOST}/api/v2$2" \
    -H "Authorization: Bearer ${TFC_TOKEN}" \
    -H "Content-Type: application/vnd.api+json" \
    "${data[@]}"
}

PROJECT_NUMBER="$(gcloud projects describe "$PROJECT_ID" --format='value(projectNumber)')"
WIF_PROVIDER="projects/${PROJECT_NUMBER}/locations/global/workloadIdentityPools/${POOL_ID}/providers/${PROVIDER_ID}"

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
         --display-name "Terraform one-click (HCP Terraform)"

  for role in "${SA_ROLES[@]}"; do
    gcloud projects add-iam-policy-binding "$PROJECT_ID" \
      --member "serviceAccount:${SA_EMAIL}" --role "$role" --condition=None >/dev/null
  done
}

create_wif() {
  log "Tạo Workload Identity Pool + Provider cho HCP Terraform (org ${TFC_ORG})"
  gcloud iam workload-identity-pools describe "$POOL_ID" \
      --project "$PROJECT_ID" --location global >/dev/null 2>&1 \
    || gcloud iam workload-identity-pools create "$POOL_ID" \
         --project "$PROJECT_ID" --location global \
         --display-name "HCP Terraform"

  # Chỉ tin token do HCP Terraform phát cho organization $TFC_ORG
  gcloud iam workload-identity-pools providers describe "$PROVIDER_ID" \
      --project "$PROJECT_ID" --location global --workload-identity-pool "$POOL_ID" >/dev/null 2>&1 \
    || gcloud iam workload-identity-pools providers create-oidc "$PROVIDER_ID" \
         --project "$PROJECT_ID" --location global --workload-identity-pool "$POOL_ID" \
         --display-name "HCP Terraform OIDC" \
         --issuer-uri "https://${TFC_HOST}" \
         --attribute-mapping "google.subject=assertion.sub,attribute.terraform_organization_name=assertion.terraform_organization_name,attribute.terraform_workspace_name=assertion.terraform_workspace_name,attribute.terraform_run_phase=assertion.terraform_run_phase" \
         --attribute-condition "assertion.terraform_organization_name=='${TFC_ORG}'"

  # Chỉ workspace $TFC_WORKSPACE được đội lốt service account
  gcloud iam service-accounts add-iam-policy-binding "$SA_EMAIL" \
    --project "$PROJECT_ID" \
    --role roles/iam.workloadIdentityUser \
    --member "principalSet://iam.googleapis.com/projects/${PROJECT_NUMBER}/locations/global/workloadIdentityPools/${POOL_ID}/attribute.terraform_workspace_name/${TFC_WORKSPACE}" \
    >/dev/null
}

configure_workspace() {
  log "Cấu hình workspace ${TFC_ORG}/${TFC_WORKSPACE}"
  local ws_id
  ws_id="$(tfc GET "/organizations/${TFC_ORG}/workspaces/${TFC_WORKSPACE}" | jq -r .data.id)" || {
    echo "Không thấy workspace '${TFC_WORKSPACE}'. Tạo trên web trước (Version Control Workflow → repo OneClickPlatform)."
    exit 1
  }

  # Chạy trong terraform/, chỉ khi đổi terraform/**, KHÔNG tự apply
  tfc PATCH "/workspaces/${ws_id}" "$(jq -n '{data: {type: "workspaces", attributes: {
      "working-directory": "terraform",
      "auto-apply": false,
      "file-triggers-enabled": true,
      "trigger-patterns": ["terraform/**"],
      "speculative-enabled": true }}}')" >/dev/null

  # Tag khớp block `cloud { workspaces { tags } }` trong versions.tf (dùng khi chạy CLI)
  tfc POST "/workspaces/${ws_id}/relationships/tags" \
    '{"data":[{"type":"tags","attributes":{"name":"oneclick-platform"}}]}' >/dev/null

  local existing
  existing="$(tfc GET "/workspaces/${ws_id}/vars")"

  set_var() { # set_var KEY VALUE CATEGORY(terraform|env) HCL(true|false)
    local id body
    id="$(jq -r --arg k "$1" --arg c "$3" \
      '.data[] | select(.attributes.key == $k and .attributes.category == $c) | .id' <<<"$existing")"
    body="$(jq -n --arg k "$1" --arg v "$2" --arg c "$3" --argjson h "$4" --arg id "$id" \
      '{data: ({type: "vars", attributes: {key: $k, value: $v, category: $c, hcl: $h, sensitive: false}}
               + (if $id == "" then {} else {id: $id} end))}')"
    if [[ -n "$id" ]]; then
      tfc PATCH "/workspaces/${ws_id}/vars/${id}" "$body" >/dev/null
    else
      tfc POST "/workspaces/${ws_id}/vars" "$body" >/dev/null
    fi
    echo "    ${3}: ${1}"
  }

  # Dynamic provider credentials: mỗi run HCP tự đổi OIDC token lấy quyền của $SA_EMAIL
  set_var TFC_GCP_PROVIDER_AUTH             true            env false
  set_var TFC_GCP_RUN_SERVICE_ACCOUNT_EMAIL "$SA_EMAIL"     env false
  set_var TFC_GCP_WORKLOAD_PROVIDER_NAME    "$WIF_PROVIDER" env false

  # Biến Terraform
  set_var project_id "$PROJECT_ID" terraform false
  set_var env_name   "$ENV_NAME"   terraform false
  set_var region     "$REGION"     terraform false
  set_var enable_gke "$ENABLE_GKE" terraform true
  if [[ -n "$CLUSTER_ADMIN" ]]; then
    set_var cluster_admin "$CLUSTER_ADMIN" terraform false
  fi
}

enable_apis
create_service_account
create_wif
configure_workspace
log "Xong. Push code lên main (hoặc bấm 'New run' trên workspace) → xem plan → Confirm & Apply."
