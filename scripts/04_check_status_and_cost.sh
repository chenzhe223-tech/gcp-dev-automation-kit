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

echo "============================================================"
echo "GCP 资源与费用风险快速盘点 | 项目: ${PROJECT_ID}"
echo "============================================================"

echo ""
echo "1. Compute Engine 虚拟机（RUNNING 状态按小时收 CPU/内存费）:"
gcloud compute instances list --project="$PROJECT_ID" \
  --format="table(name,zone,machineType.basename(),status,networkInterfaces[0].accessConfigs[0].natIP:label=EXTERNAL_IP)" || true

echo ""
echo "2. Persistent Disks 硬盘（即使 VM 关机，硬盘仍按容量计费）:"
gcloud compute disks list --project="$PROJECT_ID" \
  --format="table(name,zone,sizeGb,type.basename(),status)" || true

echo ""
echo "3. 保留的静态外部 IP（未绑定到运行中 VM 时仍会收费）:"
gcloud compute addresses list --project="$PROJECT_ID" \
  --format="table(name,region,address,status)" || true

echo ""
echo "4. Cloud Run 服务（按实际请求计费，空闲不收费）:"
gcloud run services list --project="$PROJECT_ID" \
  --format="table(metadata.name,region,status.url)" || true

echo ""
echo "5. Cloud Scheduler 定时任务（每月前 3 个任务免费）:"
gcloud scheduler jobs list --location="$REGION" --project="$PROJECT_ID" \
  --format="table(name.basename(),schedule,timeZone,state)" || true

echo ""
echo "💡 实时费用明细与赠金余额请在网页查看："
echo "   https://console.cloud.google.com/billing"
