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
  echo "❌ 未检测到 PROJECT_ID，请先运行 gcloud config set project <你的项目ID> 或配置 config.env"
  exit 1
fi

echo "==> 项目: $PROJECT_ID | 区域: $REGION | 可用区: $ZONE"
echo "==> 开发机: $VM_NAME ($VM_MACHINE_TYPE, 磁盘 $VM_DISK_SIZE $VM_DISK_TYPE)"

if gcloud compute instances describe "$VM_NAME" --zone="$ZONE" --project="$PROJECT_ID" >/dev/null 2>&1; then
  echo "ℹ️  开发机 $VM_NAME 已存在，跳过创建步骤。"
else
  echo "==> [1/3] 创建 Ubuntu 24.04 LTS 云端开发机..."
  gcloud compute instances create "$VM_NAME" \
    --project="$PROJECT_ID" \
    --zone="$ZONE" \
    --machine-type="$VM_MACHINE_TYPE" \
    --image-family="ubuntu-2404-lts-amd64" \
    --image-project="ubuntu-os-cloud" \
    --boot-disk-size="$VM_DISK_SIZE" \
    --boot-disk-type="$VM_DISK_TYPE" \
    --scopes="https://www.googleapis.com/auth/cloud-platform" \
    --metadata-from-file="startup-script=${REPO_ROOT}/vm/startup.sh" \
    --tags="dev-workstation"
  echo "✅ 开发机创建成功（启动脚本会在后台自动安装 Docker、Node.js、Python、Tailscale，约需 2–3 分钟）。"
fi

if [[ "${ENABLE_VM_SCHEDULE:-true}" == "true" ]]; then
  echo "==> [2/3] 为 Compute Engine 系统服务账号授予自动开关机权限..."
  PROJECT_NUMBER="$(gcloud projects describe "$PROJECT_ID" --format='value(projectNumber)')"
  COMPUTE_SA="service-${PROJECT_NUMBER}@compute-system.iam.gserviceaccount.com"

  gcloud projects add-iam-policy-binding "$PROJECT_ID" \
    --member="serviceAccount:${COMPUTE_SA}" \
    --role="roles/compute.instanceAdmin.v1" \
    --quiet >/dev/null

  echo "==> [3/3] 创建并绑定定时开关机策略 ($VM_START_CRON 开机 / $VM_STOP_CRON 关机, 时区 $TIMEZONE)..."
  if ! gcloud compute resource-policies describe "$VM_SCHEDULE_NAME" \
    --region="$REGION" --project="$PROJECT_ID" >/dev/null 2>&1; then
    gcloud compute resource-policies create instance-schedule "$VM_SCHEDULE_NAME" \
      --project="$PROJECT_ID" \
      --region="$REGION" \
      --description="Auto start/stop dev workstation to conserve trial credits" \
      --vm-start-schedule="$VM_START_CRON" \
      --vm-stop-schedule="$VM_STOP_CRON" \
      --timezone="$TIMEZONE"
  else
    echo "ℹ️  定时策略 $VM_SCHEDULE_NAME 已存在。"
  fi

  gcloud compute instances add-resource-policies "$VM_NAME" \
    --project="$PROJECT_ID" \
    --zone="$ZONE" \
    --resource-policies="$VM_SCHEDULE_NAME" 2>/dev/null || true

  echo "✅ 定时开关机策略已绑定。"
else
  echo "ℹ️  已跳过定时开关机配置（ENABLE_VM_SCHEDULE=false）。"
fi

echo ""
echo "🎉 云端开发机已就绪！"
echo "常用命令："
echo "  1) 直接 SSH 登录:"
echo "     gcloud compute ssh ${VM_NAME} --zone=${ZONE} --project=${PROJECT_ID}"
echo "  2) 生成本地 SSH 配置（供 VS Code / Cursor Remote-SSH 直接连接）:"
echo "     gcloud compute config-ssh --project=${PROJECT_ID}"
echo "  3) 登录 VM 后查看初始化进度:"
echo "     sudo journalctl -u google-startup-scripts.service -f"
echo "  4) 推荐登录后执行 'sudo tailscale up' 组建加密内网，安全访问 n8n 和开发服务。"
echo ""
echo "下一步可运行："
echo "   bash scripts/03_deploy_ai_automation.sh"
