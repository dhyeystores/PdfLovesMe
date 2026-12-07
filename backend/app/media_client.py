from __future__ import annotations

from pathlib import Path
from typing import Any

import httpx

from .config import settings


class MediaHostingError(RuntimeError):
    """Raised when uploading to the configured Media Hosting API fails."""


class MediaHostingClient:
    """
    Uploads PDFs to the user-supplied Media Hosting API when requested.
    Matches POST /api/upload with multipart 'file' and optional 'X-API-Key' header.
    """

    def is_configured(self, override_url: str | None = None) -> bool:
        url = (override_url if override_url is not None else settings.media_hosting_api_url).strip()
        return bool(url)

    async def upload_pdf(
        self,
        file_path: Path | None = None,
        file_bytes: bytes | None = None,
        filename: str = "document.pdf",
        api_url: str | None = None,
        api_key: str | None = None,
        file_field: str | None = None,
    ) -> dict[str, Any]:
        target_url = (api_url or settings.media_hosting_api_url).strip()
        if not target_url:
            raise MediaHostingError(
                "Media Hosting API URL is not configured. Add MEDIA_HOSTING_API_URL in .env or Settings."
            )

        key = (api_key or settings.media_hosting_api_key).strip()
        field_name = (file_field or settings.media_hosting_file_field or "file").strip()

        headers: dict[str, str] = {}
        if key:
            headers["X-API-Key"] = key

        raw = file_bytes if file_bytes is not None else (file_path.read_bytes() if file_path else b"")
        if not raw:
            raise MediaHostingError("No PDF bytes provided for upload.")

        async with httpx.AsyncClient(timeout=120.0) as client:
            files = {field_name: (filename, raw, "application/pdf")}
            response = await client.post(target_url, files=files, headers=headers)

        if response.status_code >= 400:
            raise MediaHostingError(
                f"Media Hosting API returned HTTP {response.status_code}: {response.text[:300]}"
            )

        try:
            data = response.json()
        except Exception:
            data = {"raw": response.text}

        extracted_url = self._extract_url(data)
        return {
            "cloud_url": extracted_url,
            "provider_response": data,
        }

    async def download_from_url(self, url: str) -> bytes:
        async with httpx.AsyncClient(timeout=60.0, follow_redirects=True) as client:
            res = await client.get(url)
        if res.status_code >= 400:
            raise MediaHostingError(f"Failed to fetch cloud PDF (HTTP {res.status_code}).")
        return res.content

    @staticmethod
    def _extract_url(payload: Any) -> str | None:
        if not isinstance(payload, dict):
            return None
        for key in ("url", "file_url", "secure_url", "link", "download_url", "Location"):
            val = payload.get(key)
            if isinstance(val, str) and val.startswith(("http://", "https://")):
                return val
        nested = payload.get("data")
        if isinstance(nested, dict):
            for key in ("url", "file_url", "secure_url", "link", "download_url"):
                val = nested.get(key)
                if isinstance(val, str) and val.startswith(("http://", "https://")):
                    return val
        return None


media_client = MediaHostingClient()
