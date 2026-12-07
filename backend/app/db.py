from __future__ import annotations

import json
import uuid
from datetime import datetime, timezone
from pathlib import Path
from typing import Any

from motor.motor_asyncio import AsyncIOMotorClient

from .config import settings


def _now_iso() -> str:
    return datetime.now(timezone.utc).isoformat()


class DocumentStore:
    """
    Stores PDF document metadata, tags, local paths, and optional cloud URLs.
    Uses MongoDB Atlas when MONGODB_ATLAS_URL is set, otherwise uses local JSON storage.
    """

    def __init__(self) -> None:
        self._client: AsyncIOMotorClient | None = None
        self._collection = None
        self._local_db_path: Path = settings.local_storage_dir / "library.json"
        self._mode: str = "local_json"

    async def connect(self) -> None:
        url = settings.mongodb_atlas_url.strip()
        if url:
            try:
                client = AsyncIOMotorClient(url, serverSelectionTimeoutMS=5000)
                await client.admin.command("ping")
                self._client = client
                db = client[settings.mongodb_db_name]
                self._collection = db["documents"]
                self._mode = "mongodb_atlas"
                return
            except Exception as exc:
                print(f"[DB] MongoDB Atlas connection failed ({exc}); falling back to local JSON.")
        self._mode = "local_json"
        if not self._local_db_path.exists():
            self._local_db_path.write_text("[]", encoding="utf-8")

    async def close(self) -> None:
        if self._client is not None:
            self._client.close()
            self._client = None

    @property
    def mode(self) -> str:
        return self._mode

    def _read_local(self) -> list[dict[str, Any]]:
        if not self._local_db_path.exists():
            return []
        try:
            return json.loads(self._local_db_path.read_text(encoding="utf-8"))
        except json.JSONDecodeError:
            return []

    def _write_local(self, items: list[dict[str, Any]]) -> None:
        self._local_db_path.write_text(
            json.dumps(items, indent=2, ensure_ascii=False),
            encoding="utf-8",
        )

    async def list_documents(
        self,
        tag: str | None = None,
        search: str | None = None,
    ) -> list[dict[str, Any]]:
        if self._mode == "mongodb_atlas" and self._collection is not None:
            query: dict[str, Any] = {}
            if tag:
                query["tags"] = tag
            if search:
                query["title"] = {"$regex": search, "$options": "i"}
            cursor = self._collection.find(query, {"_id": 0}).sort("updated_at", -1)
            return await cursor.to_list(length=500)

        items = self._read_local()
        if tag:
            items = [d for d in items if tag in d.get("tags", [])]
        if search:
            q = search.lower()
            items = [
                d
                for d in items
                if q in d.get("title", "").lower() or q in d.get("filename", "").lower()
            ]
        items.sort(key=lambda d: d.get("updated_at", ""), reverse=True)
        return items

    async def get_document(self, doc_id: str) -> dict[str, Any] | None:
        if self._mode == "mongodb_atlas" and self._collection is not None:
            return await self._collection.find_one({"id": doc_id}, {"_id": 0})
        for item in self._read_local():
            if item.get("id") == doc_id:
                return item
        return None

    async def create_document(self, payload: dict[str, Any]) -> dict[str, Any]:
        now = _now_iso()
        doc = {
            "id": payload.get("id") or str(uuid.uuid4()),
            "title": payload.get("title") or payload.get("filename", "Untitled.pdf"),
            "filename": payload["filename"],
            "local_path": payload["local_path"],
            "size_bytes": payload.get("size_bytes", 0),
            "page_count": payload.get("page_count", 0),
            "tags": payload.get("tags", []),
            "cloud_url": payload.get("cloud_url"),
            "notes": payload.get("notes", ""),
            "created_at": now,
            "updated_at": now,
        }
        if self._mode == "mongodb_atlas" and self._collection is not None:
            await self._collection.insert_one(dict(doc))
            return doc

        items = self._read_local()
        items.append(doc)
        self._write_local(items)
        return doc

    async def update_document(self, doc_id: str, updates: dict[str, Any]) -> dict[str, Any] | None:
        updates["updated_at"] = _now_iso()
        if self._mode == "mongodb_atlas" and self._collection is not None:
            await self._collection.update_one({"id": doc_id}, {"$set": updates})
            return await self.get_document(doc_id)

        items = self._read_local()
        for item in items:
            if item.get("id") == doc_id:
                item.update(updates)
                self._write_local(items)
                return item
        return None

    async def delete_document(self, doc_id: str) -> bool:
        if self._mode == "mongodb_atlas" and self._collection is not None:
            res = await self._collection.delete_one({"id": doc_id})
            return res.deleted_count > 0

        items = self._read_local()
        new_items = [d for d in items if d.get("id") != doc_id]
        if len(new_items) == len(items):
            return False
        self._write_local(new_items)
        return True


store = DocumentStore()
