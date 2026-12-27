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

SA_EMAIL="${SERVICE_ACCOUNT_NAME}@${PROJECT_ID}.iam.gserviceaccount.com"

echo "==> [1/4] 创建最小权限专用 Service Account: $SA_EMAIL"
if ! gcloud iam service-accounts describe "$SA_EMAIL" --project="$PROJECT_ID" >/dev/null 2>&1; then
  gcloud iam service-accounts create "$SERVICE_ACCOUNT_NAME" \
    --project="$PROJECT_ID" \
    --display-name="AI Automation Worker Service Account"
else
  echo "ℹ️  Service Account 已存在。"
fi

echo "==> [2/4] 授予 Vertex AI 调用权限与 Cloud Run 私有调用权限..."
gcloud projects add-iam-policy-binding "$PROJECT_ID" \
  --member="serviceAccount:${SA_EMAIL}" \
  --role="roles/aiplatform.user" \
  --quiet >/dev/null

echo "==> [3/4] 构建并部署 Cloud Run 私有服务: $SERVICE_NAME"
ENV_VARS="GOOGLE_GENAI_USE_ENTERPRISE=true,GOOGLE_CLOUD_PROJECT=${PROJECT_ID},GOOGLE_CLOUD_LOCATION=${GEMINI_LOCATION},GEMINI_MODEL=${GEMINI_MODEL},DIGEST_FEEDS=${DIGEST_FEEDS}"
if [[ -n "${WEBHOOK_URL:-}" ]]; then
  ENV_VARS="${ENV_VARS},WEBHOOK_URL=${WEBHOOK_URL}"
fi

gcloud run deploy "$SERVICE_NAME" \
  --project="$PROJECT_ID" \
  --region="$REGION" \
  --source="${REPO_ROOT}/cloud-run-ai-worker" \
  --service-account="$SA_EMAIL" \
  --no-allow-unauthenticated \
  --memory="512Mi" \
  --cpu="1" \
  --max-instances="2" \
  --timeout="180s" \
  --set-env-vars="$ENV_VARS"

SERVICE_URL="$(gcloud run services describe "$SERVICE_NAME" \
  --project="$PROJECT_ID" \
  --region="$REGION" \
  --format='value(status.url)')"

gcloud run services add-iam-policy-binding "$SERVICE_NAME" \
  --project="$PROJECT_ID" \
  --region="$REGION" \
  --member="serviceAccount:${SA_EMAIL}" \
  --role="roles/run.invoker" \
  --quiet >/dev/null

echo "✅ Cloud Run 服务已部署: $SERVICE_URL"

echo "==> [4/4] 配置 Cloud Scheduler 定时任务 ($SCHEDULER_CRON, 时区 $TIMEZONE)..."
TARGET_URI="${SERVICE_URL}/run-digest"

if gcloud scheduler jobs describe "$SCHEDULER_JOB_NAME" \
  --location="$REGION" --project="$PROJECT_ID" >/dev/null 2>&1; then
  gcloud scheduler jobs update http "$SCHEDULER_JOB_NAME" \
    --project="$PROJECT_ID" \
    --location="$REGION" \
    --schedule="$SCHEDULER_CRON" \
    --time-zone="$TIMEZONE" \
    --uri="$TARGET_URI" \
    --http-method="POST" \
    --oidc-service-account-email="$SA_EMAIL" \
    --oidc-token-audience="$SERVICE_URL"
else
  gcloud scheduler jobs create http "$SCHEDULER_JOB_NAME" \
    --project="$PROJECT_ID" \
    --location="$REGION" \
    --schedule="$SCHEDULER_CRON" \
    --time-zone="$TIMEZONE" \
    --uri="$TARGET_URI" \
    --http-method="POST" \
    --oidc-service-account-email="$SA_EMAIL" \
    --oidc-token-audience="$SERVICE_URL"
fi

echo ""
echo "🎉 Cloud Run + Cloud Scheduler + Gemini AI 自动化服务部署完成！"
echo ""
echo "立刻手动触发一次测试："
echo "  gcloud scheduler jobs run ${SCHEDULER_JOB_NAME} --location=${REGION} --project=${PROJECT_ID}"
echo ""
echo "或直接带身份令牌调用接口查看 AI 摘要输出："
echo "  curl -s -X POST \"${TARGET_URI}\" \\"
echo "    -H \"Authorization: Bearer \$(gcloud auth print-identity-token)\" | jq ."
echo ""
echo "查看运行日志："
echo "  gcloud run services logs read ${SERVICE_NAME} --region=${REGION} --project=${PROJECT_ID} --limit=30"
