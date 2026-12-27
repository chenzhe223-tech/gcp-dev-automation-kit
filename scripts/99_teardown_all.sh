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

echo "⚠️  即将删除以下由本套件创建的资源（项目: ${PROJECT_ID}）："
echo "  - Cloud Scheduler: ${SCHEDULER_JOB_NAME} (${REGION})"
echo "  - Cloud Run:       ${SERVICE_NAME} (${REGION})"
echo "  - Compute VM:      ${VM_NAME} (${ZONE}) 及启动盘"
echo "  - 定时开关机策略:  ${VM_SCHEDULE_NAME} (${REGION})"
echo ""
echo "请确认 VM 内的代码已推送到 GitHub、n8n 工作流已导出备份！"
read -r -p "输入 DELETE 确认彻底清理: " CONFIRM

if [[ "$CONFIRM" != "DELETE" ]]; then
  echo "已取消清理。"
  exit 0
fi

echo "==> 删除 Cloud Scheduler 任务..."
gcloud scheduler jobs delete "$SCHEDULER_JOB_NAME" \
  --location="$REGION" --project="$PROJECT_ID" --quiet 2>/dev/null || true

echo "==> 删除 Cloud Run 服务..."
gcloud run services delete "$SERVICE_NAME" \
  --region="$REGION" --project="$PROJECT_ID" --quiet 2>/dev/null || true

echo "==> 解绑并删除开发机 VM..."
gcloud compute instances remove-resource-policies "$VM_NAME" \
  --zone="$ZONE" --project="$PROJECT_ID" \
  --resource-policies="$VM_SCHEDULE_NAME" --quiet 2>/dev/null || true

gcloud compute instances delete "$VM_NAME" \
  --zone="$ZONE" --project="$PROJECT_ID" --quiet 2>/dev/null || true

echo "==> 删除定时开关机策略..."
gcloud compute resource-policies delete "$VM_SCHEDULE_NAME" \
  --region="$REGION" --project="$PROJECT_ID" --quiet 2>/dev/null || true

echo ""
echo "✅ 核心资源已清理完毕。建议再运行一次巡检确认无残留硬盘或镜像："
echo "   bash scripts/04_check_status_and_cost.sh"
