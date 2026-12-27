"""Cloud Run AI Automation Worker powered by Google GenAI SDK (Gemini)."""

from __future__ import annotations

import logging
import os
from datetime import datetime, timezone
from typing import Any

import feedparser
import httpx
from fastapi import FastAPI, HTTPException
from google import genai
from pydantic import BaseModel, Field

logging.basicConfig(level=logging.INFO, format="%(asctime)s %(levelname)s %(message)s")
logger = logging.getLogger("ai-automation-worker")

DEFAULT_MODEL = os.getenv("GEMINI_MODEL", "gemini-helium")
DEFAULT_FEEDS = [
    url.strip()
    for url in os.getenv(
        "DIGEST_FEEDS",
        "https://hnrss.org/frontpage,https://github.blog/feed/",
    ).split(",")
    if url.strip()
]

app = FastAPI(title="GCP AI Automation Worker", version="1.0.0")


class DigestRequest(BaseModel):
    feeds: list[str] | None = Field(default=None, description="可选：覆盖默认 RSS 订阅源列表")
    max_items_per_feed: int = Field(default=6, ge=1, le=20)
    language: str = Field(default="zh-CN")
    send_webhook: bool = Field(default=True)


class AnalyzeRequest(BaseModel):
    prompt: str = Field(..., min_length=1, max_length=32000)
    system_instruction: str | None = Field(default=None, max_length=4000)
    max_output_tokens: int = Field(default=1200, ge=64, le=8192)


def build_genai_client() -> genai.Client:
    """Create a GenAI client bound to GCP billing (Enterprise/Vertex) or API key."""
    use_enterprise = os.getenv("GOOGLE_GENAI_USE_ENTERPRISE", "").lower() in {"1", "true", "yes"}
    project = os.getenv("GOOGLE_CLOUD_PROJECT")
    location = os.getenv("GOOGLE_CLOUD_LOCATION", "global")

    if use_enterprise or (project and not os.getenv("GEMINI_API_KEY")):
        if not project:
            raise RuntimeError("GOOGLE_CLOUD_PROJECT must be set when using GCP project billing.")
        return genai.Client(enterprise=True, project=project, location=location)

    return genai.Client()


def fetch_feed_items(feed_urls: list[str], max_items_per_feed: int = 6) -> list[dict[str, str]]:
    """Fetch recent entries from RSS/Atom feeds."""
    items: list[dict[str, str]] = []
    with httpx.Client(timeout=15.0, follow_redirects=True) as http_client:
        for url in feed_urls:
            try:
                resp = http_client.get(url, headers={"User-Agent": "gcp-ai-automation-worker/1.0"})
                resp.raise_for_status()
                parsed = feedparser.parse(resp.text)
                source_title = parsed.feed.get("title", url)
                for entry in parsed.entries[:max_items_per_feed]:
                    items.append(
                        {
                            "source": str(source_title),
                            "title": str(entry.get("title", "(no title)")).strip(),
                            "link": str(entry.get("link", "")).strip(),
                            "summary": str(entry.get("summary", ""))[:300].strip(),
                        }
                    )
            except Exception as exc:  # noqa: BLE001
                logger.warning("Failed to fetch feed %s: %s", url, exc)
    return items


def build_webhook_payload(webhook_url: str, title: str, body: str) -> dict[str, Any]:
    """Adapt payload schema for Discord, Slack, Feishu/Lark, or generic JSON webhooks."""
    text = f"{title}\n\n{body}"
    lower_url = webhook_url.lower()
    if "discord.com/api/webhooks" in lower_url:
        return {"content": text[:1950]}
    if "open.feishu.cn/open-apis/bot" in lower_url or "open.larksuite.com/open-apis/bot" in lower_url:
        return {"msg_type": "text", "content": {"text": text}}
    if "hooks.slack.com" in lower_url:
        return {"text": text}
    return {"title": title, "content": body}


def send_webhook_notification(webhook_url: str, title: str, body: str) -> dict[str, Any]:
    """POST formatted digest to an optional user-configured webhook."""
    payload = build_webhook_payload(webhook_url, title, body)
    with httpx.Client(timeout=15.0) as http_client:
        resp = http_client.post(webhook_url, json=payload)
        resp.raise_for_status()
        return {"status_code": resp.status_code}


def generate_text(
    prompt: str,
    system_instruction: str | None = None,
    max_output_tokens: int = 1200,
) -> str:
    """Invoke Gemini via the current Interactions API."""
    client = build_genai_client()
    try:
        kwargs: dict[str, Any] = {
            "model": DEFAULT_MODEL,
            "input": prompt,
            "generation_config": {"max_output_tokens": max_output_tokens},
        }
        if system_instruction:
            kwargs["system_instruction"] = system_instruction

        interaction = client.interactions.create(**kwargs)
        return (interaction.output_text or "").strip()
    finally:
        client.close()


@app.get("/healthz")
def healthz() -> dict[str, str]:
    return {"status": "ok", "model": DEFAULT_MODEL}


@app.post("/analyze")
def analyze(req: AnalyzeRequest) -> dict[str, Any]:
    """General-purpose AI automation endpoint for n8n, scripts, or GitHub Actions."""
    try:
        result = generate_text(
            prompt=req.prompt,
            system_instruction=req.system_instruction,
            max_output_tokens=req.max_output_tokens,
        )
    except Exception as exc:  # noqa: BLE001
        logger.exception("Gemini request failed")
        raise HTTPException(status_code=502, detail=f"Gemini invocation failed: {exc}") from exc

    return {
        "model": DEFAULT_MODEL,
        "generated_at": datetime.now(timezone.utc).isoformat(),
        "output": result,
    }


@app.post("/run-digest")
def run_digest(req: DigestRequest | None = None) -> dict[str, Any]:
    """Fetch RSS feeds, summarize with Gemini, and optionally notify a webhook."""
    req = req or DigestRequest()
    feed_urls = req.feeds or DEFAULT_FEEDS
    items = fetch_feed_items(feed_urls, max_items_per_feed=req.max_items_per_feed)

    if not items:
        raise HTTPException(status_code=502, detail="No items fetched from configured feeds.")

    formatted_items = "\n".join(
        f"- [{item['source']}] {item['title']} ({item['link']})" for item in items
    )
    system_instruction = (
        "你是一位高效的技术情报助手。请将输入的技术动态去重并筛选出最有价值的 5-8 条，"
        "按主题分组，每条用 1-2 句简洁中文说明核心看点，并保留原始链接。输出纯 Markdown。"
    )
    prompt = f"语言要求：{req.language}\n请整理今日技术简报：\n\n{formatted_items}"

    try:
        digest = generate_text(
            prompt=prompt,
            system_instruction=system_instruction,
            max_output_tokens=1400,
        )
    except Exception as exc:  # noqa: BLE001
        logger.exception("Digest generation failed")
        raise HTTPException(status_code=502, detail=f"Gemini invocation failed: {exc}") from exc

    webhook_result: dict[str, Any] | None = None
    webhook_url = os.getenv("WEBHOOK_URL", "").strip()
    if req.send_webhook and webhook_url:
        today = datetime.now(timezone.utc).strftime("%Y-%m-%d")
        try:
            webhook_result = send_webhook_notification(
                webhook_url=webhook_url,
                title=f"AI 技术日报 ({today})",
                body=digest,
            )
        except Exception as exc:  # noqa: BLE001
            logger.warning("Webhook delivery failed: %s", exc)
            webhook_result = {"error": str(exc)}

    logger.info("Generated digest from %d items across %d feeds.", len(items), len(feed_urls))
    return {
        "model": DEFAULT_MODEL,
        "generated_at": datetime.now(timezone.utc).isoformat(),
        "item_count": len(items),
        "digest": digest,
        "webhook": webhook_result,
    }
