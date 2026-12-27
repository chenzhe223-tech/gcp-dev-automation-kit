#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"

if [[ -f "$REPO_ROOT/config.env" ]]; then
  # shellcheck disable=SC1091
  source "$REPO_ROOT/config.env"
else
  # shellcheck disable=SC1091
  source "$REPO_ROOT/config.env.example"
fi

if [[ -z "${PROJECT_ID:-}" ]]; then
  PROJECT_ID="$(gcloud config get-value project 2>/dev/null || true)"
fi

if [[ -z "${PROJECT_ID:-}" || "$PROJECT_ID" == "(unset)" ]]; then
  echo "❌ 未检测到激活的 GCP 项目。请先在 config.env 中设置 PROJECT_ID，或运行："
  echo "   gcloud config set project <你的项目ID>"
  exit 1
fi

echo "==> 使用项目: $PROJECT_ID (区域: $REGION)"
gcloud config set project "$PROJECT_ID" >/dev/null

echo "==> [1/2] 启用所需 Google Cloud API（首次可能需要 1–2 分钟）..."
gcloud services enable \
  compute.googleapis.com \
  run.googleapis.com \
  cloudscheduler.googleapis.com \
  cloudbuild.googleapis.com \
  artifactregistry.googleapis.com \
  aiplatform.googleapis.com \
  billingbudgets.googleapis.com \
  --project="$PROJECT_ID"

echo "✅ API 已全部启用。"

echo "==> [2/2] 检查结算账号并创建 \$${BUDGET_AMOUNT} 预算提醒..."
BILLING_ACCOUNT_FULL="$(gcloud billing projects describe "$PROJECT_ID" --format='value(billingAccountName)' 2>/dev/null || true)"
BILLING_ACCOUNT_ID="${BILLING_ACCOUNT_FULL#billingAccounts/}"

if [[ -z "$BILLING_ACCOUNT_ID" ]]; then
  echo "⚠️  未能自动读取到该项目的结算账号，请确认项目已关联你的 300 美元试用结算账号："
  echo "    https://console.cloud.google.com/billing/linkedaccount?project=${PROJECT_ID}"
  exit 0
fi

BUDGET_DISPLAY_NAME="trial-credit-guard-${PROJECT_ID}"
EXISTING_BUDGET="$(gcloud billing budgets list --billing-account="$BILLING_ACCOUNT_ID" \
  --filter="displayName=${BUDGET_DISPLAY_NAME}" --format='value(name)' 2>/dev/null || true)"

if [[ -n "$EXISTING_BUDGET" ]]; then
  echo "✅ 预算提醒已存在: $BUDGET_DISPLAY_NAME"
else
  if gcloud billing budgets create \
    --billing-account="$BILLING_ACCOUNT_ID" \
    --display-name="$BUDGET_DISPLAY_NAME" \
    --budget-amount="${BUDGET_AMOUNT}USD" \
    --filter-projects="projects/${PROJECT_ID}" \
    --threshold-rule="percent=0.2" \
    --threshold-rule="percent=0.5" \
    --threshold-rule="percent=0.8" \
    --threshold-rule="percent=1.0"; then
    echo "✅ 已创建 \$${BUDGET_AMOUNT} 预算提醒（20% / 50% / 80% / 100% 触发邮件通知）。"
  else
    echo "⚠️  通过 CLI 创建预算告警失败（常见于结算账号权限限制）。"
    echo "    请直接打开控制台手动点 3 下设置预算告警："
    echo "    https://console.cloud.google.com/billing/${BILLING_ACCOUNT_ID}/budgets"
  fi
fi

echo ""
echo "🎉 第 1 步完成！下一步可运行："
echo "   bash scripts/02_create_dev_vm.sh"
