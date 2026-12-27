# GCP 300 美元赠金一站式套件：云端开发机 + 自动化 + Gemini AI

面向 Google Cloud 90 天 300 美元试用赠金的一键落地工具包，覆盖三大核心场景：

1. **云端开发机**：Ubuntu 24.04 LTS + Docker + Node.js 22 + Python 3 + Tailscale + **自动定时开关机**（防止忘关机烧钱，本地直接用 VS Code / Cursor Remote-SSH 丝滑开发）。
2. **双轨自动化**：
   - **Cloud Run + Cloud Scheduler + Gemini AI**：完全无服务器（空闲不花钱），每天定时抓取技术资讯并用 Gemini 总结，可选推送到 Discord / Slack / 飞书 / 自定义 Webhook，同时提供 `/analyze` 通用 AI 接口。
   - **n8n 可视化工作流**：基于 Docker Compose 一键启动，默认仅监听 `127.0.0.1:5678`（通过 VS Code 端口转发、SSH 隧道或 Tailscale 内网访问，绝不公网裸奔）。
3. **费用安全网**：自动配置 300 美元预算告警（20% / 50% / 80% / 100%）、一键盘点运行中付费资源脚本、90 天到期前一键清理脚本。

---

## 一、在 Google Cloud Shell 中一键部署（约 5 分钟）

使用拥有 300 美元赠金的 Google 账号打开 [Google Cloud Console](https://console.cloud.google.com/)，点击右上角 **Cloud Shell** 图标打开终端，依次执行：

### 1. 拉取代码并调整配置

```bash
git clone https://github.com/chenzhe223-tech/gcp-dev-automation-kit.git
cd gcp-dev-automation-kit
cp config.env.example config.env
```

按需编辑 `config.env`（默认区域为 `europe-west1`，机型 `e2-standard-2`；如需亚洲区可改为 `asia-east1` / `asia-northeast1`，想更高配可改 `e2-standard-4`，想自动推送日报可填入 `WEBHOOK_URL`）：

```bash
nano config.env
```

确认当前激活的 GCP 项目（确保已绑定 300 美元试用结算账号）：

```bash
gcloud config list project
# 如未设置，执行：gcloud config set project <你的项目ID>
```

### 2. 第 1 步：启用所需 API 并设置 \$300 预算告警

```bash
bash scripts/01_init_project_and_budget.sh
```

### 3. 第 2 步：创建云端开发机（含自动开关机策略）

```bash
bash scripts/02_create_dev_vm.sh
```

创建完成后约 2–3 分钟，开发机会自动装好 Docker、Node.js 22、Python、Git、Tailscale。

### 4. 第 3 步：部署 Cloud Run + Cloud Scheduler + Gemini AI 自动化服务

```bash
bash scripts/03_deploy_ai_automation.sh
```

部署完成后，脚本会输出一键测试命令，可立刻调用 `/run-digest` 验证 Gemini 走 GCP 项目赠金计费并返回中文日报。

---

## 二、日常使用指南

### 1. 用 VS Code / Cursor Remote-SSH 连接云端开发机

在**你自己的电脑**安装 `gcloud` CLI 并登录后，运行一次：

```bash
gcloud compute config-ssh
```

之后打开 VS Code / Cursor → Remote-SSH，即可直接看到 `dev-workstation.<zone>.<project>`，点击连接即可像本地一样写代码。

> 强烈建议首次 SSH 登录开发机后运行 `sudo tailscale up`，之后可以通过 Tailscale 加密内网直连开发机和上面跑的 Web 服务，无需在 GCP 防火墙暴露端口。

### 2. 在开发机上启动 n8n 可视化自动化

SSH 进入开发机并拉取本仓库后：

```bash
cd gcp-dev-automation-kit/vm/n8n
cp .env.example .env
sed -i "s/CHANGE_ME_RANDOM_32_CHARS/$(openssl rand -hex 24)/" .env
docker compose up -d
```

访问方式（三选一，均不暴露公网）：
- **VS Code Remote-SSH**：自动转发 `5678` 端口，本地直接打开 `http://localhost:5678`。
- **SSH 隧道**：`gcloud compute ssh dev-workstation --zone=<你的ZONE> -- -L 5678:127.0.0.1:5678`。
- **Tailscale 内网 HTTPS**：在 VM 内运行 `sudo tailscale serve --bg 5678`。

### 3. 随时盘点运行中的付费资源

```bash
bash scripts/04_check_status_and_cost.sh
```

### 4. 90 天到期前一键清理（防止残留磁盘/资源）

先将开发机里的代码推送到 GitHub、导出 n8n 工作流 JSON，然后在 Cloud Shell 运行：

```bash
bash scripts/99_teardown_all.sh
```

---

## 三、目录结构

```text
gcp-dev-automation-kit/
├── config.env.example                  # 集中配置模板
├── scripts/
│   ├── 01_init_project_and_budget.sh   # 启用 API + \$300 预算告警
│   ├── 02_create_dev_vm.sh             # 创建 Ubuntu 24.04 开发机 + 自动开关机
│   ├── 03_deploy_ai_automation.sh      # 部署私有 Cloud Run + Cloud Scheduler + Gemini
│   ├── 04_check_status_and_cost.sh     # 盘点所有潜在计费资源
│   └── 99_teardown_all.sh              # 安全清理全部资源
├── vm/
│   ├── startup.sh                      # 开发机首次启动自动装机脚本
│   └── n8n/                            # 安全本地绑定的 n8n Docker Compose
└── cloud-run-ai-worker/                # FastAPI + google-genai 自动化服务与单元测试
```
