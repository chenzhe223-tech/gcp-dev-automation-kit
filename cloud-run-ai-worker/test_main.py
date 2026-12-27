"""Unit tests for Cloud Run AI Automation Worker."""

from __future__ import annotations

import unittest
from unittest.mock import MagicMock, patch

from fastapi.testclient import TestClient

import main


class TestAutomationWorker(unittest.TestCase):
    def setUp(self) -> None:
        self.client = TestClient(main.app)

    def test_healthz(self) -> None:
        resp = self.client.get("/healthz")
        self.assertEqual(resp.status_code, 200)
        self.assertEqual(resp.json()["status"], "ok")

    def test_webhook_payload_variants(self) -> None:
        discord = main.build_webhook_payload("https://discord.com/api/webhooks/1/abc", "T", "B")
        self.assertIn("content", discord)

        feishu = main.build_webhook_payload("https://open.feishu.cn/open-apis/bot/v2/hook/x", "T", "B")
        self.assertEqual(feishu["msg_type"], "text")

        slack = main.build_webhook_payload("https://hooks.slack.com/services/a/b/c", "T", "B")
        self.assertIn("text", slack)

        generic = main.build_webhook_payload("https://example.com/hook", "T", "B")
        self.assertEqual(generic, {"title": "T", "content": "B"})

    @patch("main.build_genai_client")
    def test_analyze_endpoint(self, mock_builder: MagicMock) -> None:
        fake_client = MagicMock()
        fake_interaction = MagicMock()
        fake_interaction.output_text = "整理完成：测试输出"
        fake_client.interactions.create.return_value = fake_interaction
        mock_builder.return_value = fake_client

        resp = self.client.post("/analyze", json={"prompt": "总结一下这段日志"})
        self.assertEqual(resp.status_code, 200)
        data = resp.json()
        self.assertEqual(data["output"], "整理完成：测试输出")
        fake_client.interactions.create.assert_called_once()
        fake_client.close.assert_called_once()

    @patch("main.send_webhook_notification")
    @patch("main.generate_text", return_value="## 今日要点\n- 测试条目")
    @patch(
        "main.fetch_feed_items",
        return_value=[{"source": "HN", "title": "Hello", "link": "https://example.com", "summary": "..."}],
    )
    def test_run_digest_endpoint(
        self,
        mock_fetch: MagicMock,
        mock_gen: MagicMock,
        mock_webhook: MagicMock,
    ) -> None:
        resp = self.client.post("/run-digest", json={"send_webhook": False})
        self.assertEqual(resp.status_code, 200)
        data = resp.json()
        self.assertEqual(data["item_count"], 1)
        self.assertIn("今日要点", data["digest"])
        mock_fetch.assert_called_once()
        mock_gen.assert_called_once()
        mock_webhook.assert_not_called()


if __name__ == "__main__":
    unittest.main()
