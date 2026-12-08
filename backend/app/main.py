from __future__ import annotations

import json
import uuid
from contextlib import asynccontextmanager
from pathlib import Path
from typing import Annotated, Any

from fastapi import FastAPI, File, Form, HTTPException, UploadFile
from fastapi.middleware.cors import CORSMiddleware
from fastapi.responses import FileResponse, Response
from pydantic import BaseModel

from . import pdf_engine
from .config import settings
from .db import store
from .media_client import MediaHostingError, media_client


@asynccontextmanager
async def lifespan(_: FastAPI):
    await store.connect()
    try:
        yield
    finally:
        await store.close()


app = FastAPI(
    title="MyPDF Local-First Backend",
    version="1.0.0",
    description="Local-first PDF toolkit & library backend powered by PyMuPDF, pypdf, MongoDB Atlas, and optional Media Hosting API.",
    lifespan=lifespan,
)

# Allow Flutter Web, Desktop, and Mobile emulators to connect locally
app.add_middleware(
    CORSMiddleware,
    allow_origins=["*"],
    allow_credentials=True,
    allow_methods=["*"],
    allow_headers=["*"],
)


class DocumentUpdate(BaseModel):
    title: str | None = None
    tags: list[str] | None = None
    notes: str | None = None


class CloudUploadRequest(BaseModel):
    api_url: str | None = None
    api_key: str | None = None
    file_field: str | None = None


class RegisterCloudDocumentRequest(BaseModel):
    title: str
    filename: str
    cloud_url: str
    size_bytes: int = 0
    page_count: int = 0
    tags: list[str] = []
    notes: str = ""
    owner_username: str = "local"


class UserSetupRequest(BaseModel):
    username: str
    pin: str


class TextToPdfRequest(BaseModel):
    content: str
    is_html: bool = False
    is_markdown: bool = False
    filename: str = "document.pdf"


def _pdf_response(data: bytes, filename: str) -> Response:
    return Response(
        content=data,
        media_type="application/pdf",
        headers={"Content-Disposition": f'attachment; filename="{filename}"'},
    )


def _zip_response(data: bytes, filename: str) -> Response:
    return Response(
        content=data,
        media_type="application/zip",
        headers={"Content-Disposition": f'attachment; filename="{filename}"'},
    )


@app.get("/")
async def root() -> dict[str, Any]:
    return {
        "service": "MyPDF Backend",
        "status": "ok",
        "db_mode": store.mode,
        "health": "/health",
        "docs": "/docs",
        "capabilities": "/api/capabilities",
    }


@app.get("/health")
async def health() -> dict[str, Any]:
    return {
        "status": "ok",
        "db_mode": store.mode,
        "media_hosting_configured": media_client.is_configured(),
    }


@app.get("/api/capabilities")
async def capabilities() -> dict[str, Any]:
    return {
        "db_mode": store.mode,
        "media_hosting_configured": media_client.is_configured(),
        "engines": pdf_engine.get_capabilities(),
    }


# ---------------------------------------------------------------------------
# Document Library (Local-first + MongoDB Atlas metadata + Optional Cloud URL)
# ---------------------------------------------------------------------------


@app.get("/api/users/check")
async def check_username(username: str) -> dict[str, Any]:
    available = await store.is_username_available(username)
    return {"username": username.strip(), "available": available}


@app.post("/api/users/setup")
async def setup_or_verify_user(payload: UserSetupRequest) -> dict[str, Any]:
    try:
        return await store.setup_or_verify_user(payload.username, payload.pin)
    except ValueError as exc:
        raise HTTPException(status_code=400, detail=str(exc)) from exc
    except PermissionError as exc:
        raise HTTPException(status_code=401, detail=str(exc)) from exc


@app.get("/api/documents")
async def list_documents(
    tag: str | None = None,
    search: str | None = None,
    owner: str | None = None,
) -> dict[str, Any]:
    docs = await store.list_documents(tag=tag, search=search, owner=owner)
    return {"db_mode": store.mode, "documents": docs}


async def _get_pdf_bytes(doc: dict[str, Any]) -> bytes:
    """Load PDF bytes from local storage, or fall back to cloud_url (e.g. after Vercel cold start)."""
    local_path = Path(doc.get("local_path", ""))
    if local_path.exists():
        return local_path.read_bytes()
    cloud_url = doc.get("cloud_url")
    if cloud_url:
        try:
            raw = await media_client.download_from_url(cloud_url)
            local_path.parent.mkdir(parents=True, exist_ok=True)
            local_path.write_bytes(raw)
            return raw
        except MediaHostingError as exc:
            raise HTTPException(status_code=502, detail=str(exc)) from exc
    raise HTTPException(status_code=404, detail="Local PDF file missing and no cloud_url is set")


@app.post("/api/documents")
async def save_document(
    file: Annotated[UploadFile, File(...)],
    title: Annotated[str | None, Form()] = None,
    tags: Annotated[str, Form()] = "",
    notes: Annotated[str, Form()] = "",
    owner_username: Annotated[str, Form()] = "local",
    upload_to_cloud: Annotated[bool, Form()] = False,
) -> dict[str, Any]:
    raw = await file.read()
    try:
        info = pdf_engine.inspect_pdf(raw)
    except Exception as exc:
        raise HTTPException(status_code=400, detail=f"Invalid PDF file: {exc}") from exc

    doc_id = str(uuid.uuid4())
    safe_name = Path(file.filename or "document.pdf").name
    if not safe_name.lower().endswith(".pdf"):
        safe_name = f"{safe_name}.pdf"
    local_path = settings.local_storage_dir / "files" / f"{doc_id}_{safe_name}"
    local_path.parent.mkdir(parents=True, exist_ok=True)
    local_path.write_bytes(raw)

    cloud_url: str | None = None
    if upload_to_cloud:
        try:
            upload_bytes, was_compressed = pdf_engine.compress_to_max_bytes(
                raw, settings.max_cloud_upload_bytes
            )
            if was_compressed:
                raw = upload_bytes
                local_path.write_bytes(raw)
            res = await media_client.upload_pdf(file_bytes=raw, filename=safe_name)
            cloud_url = res["cloud_url"]
        except (MediaHostingError, ValueError) as exc:
            raise HTTPException(status_code=400, detail=str(exc)) from exc

    tag_list = [t.strip() for t in tags.split(",") if t.strip()]
    doc = await store.create_document(
        {
            "id": doc_id,
            "owner_username": owner_username,
            "title": title or Path(safe_name).stem,
            "filename": safe_name,
            "local_path": str(local_path),
            "size_bytes": len(raw),
            "page_count": info["page_count"],
            "tags": tag_list,
            "cloud_url": cloud_url,
            "notes": notes,
        }
    )
    return {"document": doc}


@app.post("/api/documents/register-cloud")
async def register_cloud_document(payload: RegisterCloudDocumentRequest) -> dict[str, Any]:
    """Register a PDF that was uploaded directly to the Media Hosting API (bypasses Vercel 4.5MB limit)."""
    doc_id = str(uuid.uuid4())
    local_path = settings.local_storage_dir / "files" / f"{doc_id}_{Path(payload.filename).name}"
    doc = await store.create_document(
        {
            "id": doc_id,
            "owner_username": payload.owner_username,
            "title": payload.title or Path(payload.filename).stem,
            "filename": Path(payload.filename).name,
            "local_path": str(local_path),
            "size_bytes": payload.size_bytes,
            "page_count": payload.page_count,
            "tags": payload.tags,
            "cloud_url": payload.cloud_url,
            "notes": payload.notes,
        }
    )
    return {"document": doc}


@app.get("/api/documents/{doc_id}")
async def get_document(doc_id: str) -> dict[str, Any]:
    doc = await store.get_document(doc_id)
    if not doc:
        raise HTTPException(status_code=404, detail="Document not found")
    return {"document": doc}


@app.get("/api/documents/{doc_id}/download")
async def download_document(doc_id: str) -> Response:
    doc = await store.get_document(doc_id)
    if not doc:
        raise HTTPException(status_code=404, detail="Document not found")
    raw = await _get_pdf_bytes(doc)
    return _pdf_response(raw, doc["filename"])


@app.get("/api/documents/{doc_id}/page/{page_number}")
async def render_document_page(doc_id: str, page_number: int, zoom: float = 1.5) -> Response:
    doc = await store.get_document(doc_id)
    if not doc:
        raise HTTPException(status_code=404, detail="Document not found")
    raw = await _get_pdf_bytes(doc)
    try:
        png = pdf_engine.render_page(raw, page_number=page_number, zoom=zoom)
    except ValueError as exc:
        raise HTTPException(status_code=400, detail=str(exc)) from exc
    return Response(content=png, media_type="image/png")


@app.patch("/api/documents/{doc_id}")
async def update_document(doc_id: str, payload: DocumentUpdate) -> dict[str, Any]:
    updates = {k: v for k, v in payload.model_dump().items() if v is not None}
    doc = await store.update_document(doc_id, updates)
    if not doc:
        raise HTTPException(status_code=404, detail="Document not found")
    return {"document": doc}


@app.delete("/api/documents/{doc_id}")
async def delete_document(doc_id: str) -> dict[str, Any]:
    doc = await store.get_document(doc_id)
    if not doc:
        raise HTTPException(status_code=404, detail="Document not found")
    path = Path(doc["local_path"])
    if path.exists():
        path.unlink(missing_ok=True)
    await store.delete_document(doc_id)
    return {"deleted": True, "id": doc_id}


@app.post("/api/documents/{doc_id}/upload-cloud")
async def upload_document_to_cloud(
    doc_id: str,
    payload: CloudUploadRequest | None = None,
) -> dict[str, Any]:
    doc = await store.get_document(doc_id)
    if not doc:
        raise HTTPException(status_code=404, detail="Document not found")
    raw = await _get_pdf_bytes(doc)

    req = payload or CloudUploadRequest()
    original_size = len(raw)
    try:
        upload_bytes, was_compressed = pdf_engine.compress_to_max_bytes(
            raw, settings.max_cloud_upload_bytes
        )
        result = await media_client.upload_pdf(
            file_bytes=upload_bytes,
            filename=doc["filename"],
            api_url=req.api_url,
            api_key=req.api_key,
            file_field=req.file_field,
        )
    except (MediaHostingError, ValueError) as exc:
        raise HTTPException(status_code=400, detail=str(exc)) from exc

    updates: dict[str, Any] = {"cloud_url": result["cloud_url"]}
    if was_compressed:
        local_path = Path(doc.get("local_path", ""))
        if local_path:
            local_path.parent.mkdir(parents=True, exist_ok=True)
            local_path.write_bytes(upload_bytes)
        updates["size_bytes"] = len(upload_bytes)

    updated = await store.update_document(doc_id, updates)
    return {
        "document": updated,
        "cloud_url": result["cloud_url"],
        "was_compressed": was_compressed,
        "original_size_bytes": original_size,
        "final_size_bytes": len(upload_bytes),
        "provider_response": result["provider_response"],
    }


# ---------------------------------------------------------------------------
# Direct Local PDF Tools (Stirling-PDF / BentoPDF / PDFArranger / DocuSeal)
# ---------------------------------------------------------------------------


@app.post("/api/tools/inspect")
async def tool_inspect(file: Annotated[UploadFile, File(...)]) -> dict[str, Any]:
    try:
        return pdf_engine.inspect_pdf(await file.read())
    except Exception as exc:
        raise HTTPException(status_code=400, detail=str(exc)) from exc


@app.post("/api/tools/render-page")
async def tool_render_page(
    file: Annotated[UploadFile, File(...)],
    page_number: Annotated[int, Form()] = 1,
    zoom: Annotated[float, Form()] = 1.5,
) -> Response:
    try:
        png = pdf_engine.render_page(await file.read(), page_number=page_number, zoom=zoom)
        return Response(content=png, media_type="image/png")
    except Exception as exc:
        raise HTTPException(status_code=400, detail=str(exc)) from exc


@app.post("/api/tools/extract-text")
async def tool_extract_text(
    file: Annotated[UploadFile, File(...)],
    page_number: Annotated[int | None, Form()] = None,
    output_format: Annotated[str, Form()] = "text",
) -> dict[str, Any]:
    try:
        return pdf_engine.extract_text(
            await file.read(),
            page_number=page_number,
            output_format=output_format,
        )
    except Exception as exc:
        raise HTTPException(status_code=400, detail=str(exc)) from exc


@app.post("/api/tools/merge")
async def tool_merge(files: Annotated[list[UploadFile], File(...)]) -> Response:
    try:
        raw_list = [await f.read() for f in files]
        merged = pdf_engine.merge_pdfs(raw_list)
        return _pdf_response(merged, "merged.pdf")
    except Exception as exc:
        raise HTTPException(status_code=400, detail=str(exc)) from exc


@app.post("/api/tools/split")
async def tool_split(
    file: Annotated[UploadFile, File(...)],
    page_ranges: Annotated[str | None, Form()] = None,
    burst: Annotated[bool, Form()] = False,
) -> Response:
    try:
        out_bytes, media_type = pdf_engine.split_pdf(
            await file.read(),
            page_ranges=page_ranges,
            burst=burst,
        )
        if media_type == "application/zip":
            return _zip_response(out_bytes, "split_pages.zip")
        return _pdf_response(out_bytes, "extracted.pdf")
    except Exception as exc:
        raise HTTPException(status_code=400, detail=str(exc)) from exc


@app.post("/api/tools/organize")
async def tool_organize(
    file: Annotated[UploadFile, File(...)],
    operations_json: Annotated[str, Form(...)],
) -> Response:
    try:
        ops = json.loads(operations_json)
        out = pdf_engine.organize_pages(await file.read(), ops)
        return _pdf_response(out, "organized.pdf")
    except Exception as exc:
        raise HTTPException(status_code=400, detail=str(exc)) from exc


@app.post("/api/tools/compress")
async def tool_compress(
    file: Annotated[UploadFile, File(...)],
    level: Annotated[str, Form()] = "medium",
) -> Response:
    try:
        out = pdf_engine.compress_pdf(await file.read(), level=level)
        return _pdf_response(out, "compressed.pdf")
    except Exception as exc:
        raise HTTPException(status_code=400, detail=str(exc)) from exc


@app.post("/api/tools/protect")
async def tool_protect(
    file: Annotated[UploadFile, File(...)],
    password: Annotated[str, Form(...)],
) -> Response:
    try:
        out = pdf_engine.protect_pdf(await file.read(), user_password=password)
        return _pdf_response(out, "protected.pdf")
    except Exception as exc:
        raise HTTPException(status_code=400, detail=str(exc)) from exc


@app.post("/api/tools/unlock")
async def tool_unlock(
    file: Annotated[UploadFile, File(...)],
    password: Annotated[str, Form(...)],
) -> Response:
    try:
        out = pdf_engine.unlock_pdf(await file.read(), password=password)
        return _pdf_response(out, "unlocked.pdf")
    except Exception as exc:
        raise HTTPException(status_code=400, detail=str(exc)) from exc


@app.post("/api/tools/watermark")
async def tool_watermark(
    file: Annotated[UploadFile, File(...)],
    text: Annotated[str, Form(...)],
    opacity: Annotated[float, Form()] = 0.25,
    font_size: Annotated[int, Form()] = 42,
    color_hex: Annotated[str, Form()] = "#64748B",
) -> Response:
    try:
        out = pdf_engine.add_watermark(
            await file.read(),
            text=text,
            opacity=opacity,
            font_size=font_size,
            color_hex=color_hex,
        )
        return _pdf_response(out, "watermarked.pdf")
    except Exception as exc:
        raise HTTPException(status_code=400, detail=str(exc)) from exc


@app.post("/api/tools/sign")
async def tool_sign(
    file: Annotated[UploadFile, File(...)],
    signature: Annotated[UploadFile, File(...)],
    page_number: Annotated[int, Form()] = 1,
    x_percent: Annotated[float, Form()] = 0.6,
    y_percent: Annotated[float, Form()] = 0.8,
    width_percent: Annotated[float, Form()] = 0.28,
) -> Response:
    try:
        out = pdf_engine.sign_pdf(
            await file.read(),
            signature_png_bytes=await signature.read(),
            page_number=page_number,
            x_percent=x_percent,
            y_percent=y_percent,
            width_percent=width_percent,
        )
        return _pdf_response(out, "signed.pdf")
    except Exception as exc:
        raise HTTPException(status_code=400, detail=str(exc)) from exc


@app.post("/api/tools/images-to-pdf")
async def tool_images_to_pdf(files: Annotated[list[UploadFile], File(...)]) -> Response:
    try:
        imgs = [await f.read() for f in files]
        out = pdf_engine.images_to_pdf(imgs)
        return _pdf_response(out, "images.pdf")
    except Exception as exc:
        raise HTTPException(status_code=400, detail=str(exc)) from exc


@app.post("/api/tools/images-to-pdf-pro")
async def tool_images_to_pdf_pro(
    files: Annotated[list[UploadFile], File(...)],
    options_json: Annotated[str, Form()] = "[]",
    page_size: Annotated[str, Form()] = "a4",
    orientation: Annotated[str, Form()] = "auto",
    white_margins: Annotated[bool, Form()] = True,
    compression: Annotated[str, Form()] = "low",
    password: Annotated[str, Form()] = "",
    filename: Annotated[str, Form()] = "images.pdf",
) -> Response:
    try:
        imgs = [await f.read() for f in files]
        opts = json.loads(options_json) if options_json.strip() else []
        out = pdf_engine.images_to_pdf_pro(
            imgs,
            options=opts,
            page_size=page_size,
            orientation=orientation,
            white_margins=white_margins,
            compression=compression,
            password=password,
        )
        safe_name = filename if filename.lower().endswith(".pdf") else f"{filename}.pdf"
        return _pdf_response(out, safe_name)
    except Exception as exc:
        raise HTTPException(status_code=400, detail=str(exc)) from exc


@app.post("/api/tools/pdf-to-images")
async def tool_pdf_to_images(
    file: Annotated[UploadFile, File(...)],
    dpi: Annotated[int, Form()] = 150,
) -> Response:
    try:
        zip_bytes = pdf_engine.pdf_to_images_zip(await file.read(), dpi=dpi)
        return _zip_response(zip_bytes, "pages_images.zip")
    except Exception as exc:
        raise HTTPException(status_code=400, detail=str(exc)) from exc


@app.post("/api/tools/text-to-pdf")
async def tool_text_to_pdf(payload: TextToPdfRequest) -> Response:
    try:
        out = pdf_engine.html_or_text_to_pdf(
            payload.content,
            is_html=payload.is_html,
            is_markdown=payload.is_markdown,
        )
        name = payload.filename if payload.filename.endswith(".pdf") else f"{payload.filename}.pdf"
        return _pdf_response(out, name)
    except Exception as exc:
        raise HTTPException(status_code=400, detail=str(exc)) from exc


@app.post("/api/tools/page-numbers")
async def tool_page_numbers(
    file: Annotated[UploadFile, File(...)],
    position: Annotated[str, Form()] = "bottom-center",
    start_number: Annotated[int, Form()] = 1,
    format_str: Annotated[str, Form()] = "Page {n} of {total}",
) -> Response:
    try:
        out = pdf_engine.add_page_numbers(
            await file.read(),
            position=position,
            start_number=start_number,
            format_str=format_str,
        )
        return _pdf_response(out, "numbered.pdf")
    except Exception as exc:
        raise HTTPException(status_code=400, detail=str(exc)) from exc


@app.post("/api/tools/header-footer")
async def tool_header_footer(
    file: Annotated[UploadFile, File(...)],
    header: Annotated[str, Form()] = "",
    footer: Annotated[str, Form()] = "",
) -> Response:
    try:
        out = pdf_engine.add_header_footer(await file.read(), header=header, footer=footer)
        return _pdf_response(out, "header_footer.pdf")
    except Exception as exc:
        raise HTTPException(status_code=400, detail=str(exc)) from exc


@app.post("/api/tools/crop")
async def tool_crop(
    file: Annotated[UploadFile, File(...)],
    top_pct: Annotated[float, Form()] = 0.0,
    bottom_pct: Annotated[float, Form()] = 0.0,
    left_pct: Annotated[float, Form()] = 0.0,
    right_pct: Annotated[float, Form()] = 0.0,
) -> Response:
    try:
        out = pdf_engine.crop_pdf(
            await file.read(),
            top_pct=top_pct,
            bottom_pct=bottom_pct,
            left_pct=left_pct,
            right_pct=right_pct,
        )
        return _pdf_response(out, "cropped.pdf")
    except Exception as exc:
        raise HTTPException(status_code=400, detail=str(exc)) from exc


@app.post("/api/tools/resize")
async def tool_resize(
    file: Annotated[UploadFile, File(...)],
    paper_size: Annotated[str, Form()] = "a4",
) -> Response:
    try:
        out = pdf_engine.resize_pdf(await file.read(), paper_size=paper_size)
        return _pdf_response(out, f"resized_{paper_size}.pdf")
    except Exception as exc:
        raise HTTPException(status_code=400, detail=str(exc)) from exc


@app.post("/api/tools/n-up")
async def tool_n_up(
    file: Annotated[UploadFile, File(...)],
    pages_per_sheet: Annotated[int, Form()] = 2,
) -> Response:
    try:
        out = pdf_engine.n_up_pdf(await file.read(), pages_per_sheet=pages_per_sheet)
        return _pdf_response(out, f"{pages_per_sheet}up.pdf")
    except Exception as exc:
        raise HTTPException(status_code=400, detail=str(exc)) from exc


@app.post("/api/tools/grayscale")
async def tool_grayscale(
    file: Annotated[UploadFile, File(...)],
    invert: Annotated[bool, Form()] = False,
) -> Response:
    try:
        out = pdf_engine.grayscale_or_invert_pdf(await file.read(), invert=invert)
        return _pdf_response(out, "dark_mode.pdf" if invert else "grayscale.pdf")
    except Exception as exc:
        raise HTTPException(status_code=400, detail=str(exc)) from exc


@app.post("/api/tools/redact")
async def tool_redact(
    file: Annotated[UploadFile, File(...)],
    terms: Annotated[str, Form(...)],
) -> Response:
    try:
        term_list = [t.strip() for t in terms.split(",") if t.strip()]
        result = pdf_engine.redact_pdf(await file.read(), term_list)
        return _pdf_response(result["pdf_bytes"], "redacted.pdf")
    except Exception as exc:
        raise HTTPException(status_code=400, detail=str(exc)) from exc


@app.post("/api/tools/metadata")
async def tool_metadata(
    file: Annotated[UploadFile, File(...)],
    strip: Annotated[bool, Form()] = False,
    metadata_json: Annotated[str, Form()] = "{}",
) -> Response:
    try:
        meta = json.loads(metadata_json) if metadata_json.strip() else {}
        out = pdf_engine.update_metadata(await file.read(), metadata=meta, strip=strip)
        return _pdf_response(out, "metadata_updated.pdf")
    except Exception as exc:
        raise HTTPException(status_code=400, detail=str(exc)) from exc


@app.post("/api/tools/flatten")
async def tool_flatten(file: Annotated[UploadFile, File(...)]) -> Response:
    try:
        out = pdf_engine.flatten_pdf(await file.read())
        return _pdf_response(out, "flattened.pdf")
    except Exception as exc:
        raise HTTPException(status_code=400, detail=str(exc)) from exc


@app.post("/api/tools/repair")
async def tool_repair(file: Annotated[UploadFile, File(...)]) -> Response:
    try:
        out = pdf_engine.repair_pdf(await file.read())
        return _pdf_response(out, "repaired.pdf")
    except Exception as exc:
        raise HTTPException(status_code=400, detail=str(exc)) from exc


@app.post("/api/tools/compare")
async def tool_compare(
    file_a: Annotated[UploadFile, File(...)],
    file_b: Annotated[UploadFile, File(...)],
) -> dict[str, Any]:
    try:
        return pdf_engine.compare_pdfs(await file_a.read(), await file_b.read())
    except Exception as exc:
        raise HTTPException(status_code=400, detail=str(exc)) from exc


@app.post("/api/tools/forms/inspect")
async def tool_forms_inspect(file: Annotated[UploadFile, File(...)]) -> dict[str, Any]:
    try:
        fields = pdf_engine.inspect_form_fields(await file.read())
        return {"fields": fields}
    except Exception as exc:
        raise HTTPException(status_code=400, detail=str(exc)) from exc


@app.post("/api/tools/forms/fill")
async def tool_forms_fill(
    file: Annotated[UploadFile, File(...)],
    values_json: Annotated[str, Form(...)],
    flatten: Annotated[bool, Form()] = False,
) -> Response:
    try:
        values = json.loads(values_json)
        out = pdf_engine.fill_form_fields(await file.read(), values=values, flatten=flatten)
        return _pdf_response(out, "filled_form.pdf")
    except Exception as exc:
        raise HTTPException(status_code=400, detail=str(exc)) from exc


@app.post("/api/tools/ocr")
async def tool_ocr(
    file: Annotated[UploadFile, File(...)],
    language: Annotated[str, Form()] = "eng",
) -> Response:
    try:
        out = pdf_engine.ocr_pdf(await file.read(), language=language)
        return _pdf_response(out, "ocr.pdf")
    except RuntimeError as exc:
        raise HTTPException(status_code=501, detail=str(exc)) from exc
    except Exception as exc:
        raise HTTPException(status_code=400, detail=str(exc)) from exc


@app.post("/api/tools/office-to-pdf")
async def tool_office_to_pdf(file: Annotated[UploadFile, File(...)]) -> Response:
    try:
        out = pdf_engine.office_to_pdf(
            await file.read(),
            filename=file.filename or "document.docx",
        )
        return _pdf_response(out, "converted.pdf")
    except RuntimeError as exc:
        raise HTTPException(status_code=501, detail=str(exc)) from exc
    except Exception as exc:
        raise HTTPException(status_code=400, detail=str(exc)) from exc
