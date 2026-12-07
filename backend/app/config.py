import os
from pathlib import Path
from pydantic_settings import BaseSettings, SettingsConfigDict


def _default_storage_dir() -> Path:
    if os.environ.get("VERCEL"):
        return Path("/tmp/mypdf_storage")
    return Path("./storage")


class Settings(BaseSettings):
    """Application settings loaded from environment / .env file."""

    mongodb_atlas_url: str = ""
    mongodb_db_name: str = "mypdf"

    media_hosting_api_url: str = "https://media-hosting.dhyeyp254.workers.dev/api/upload"
    media_hosting_api_key: str = "ct_dev_4317e486f8a24cd283dd65a5670aab84"
    media_hosting_file_field: str = "file"
    max_cloud_upload_bytes: int = 20 * 1024 * 1024  # 20 MB limit

    host: str = "127.0.0.1"
    port: int = 8000
    local_storage_dir: Path = _default_storage_dir()

    model_config = SettingsConfigDict(
        env_file=".env",
        env_file_encoding="utf-8",
        extra="ignore",
    )


settings = Settings()
settings.local_storage_dir.mkdir(parents=True, exist_ok=True)
(settings.local_storage_dir / "files").mkdir(parents=True, exist_ok=True)
(settings.local_storage_dir / "temp").mkdir(parents=True, exist_ok=True)
