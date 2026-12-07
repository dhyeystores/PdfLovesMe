from __future__ import annotations

import io
import shutil
import subprocess
import tempfile
import zipfile
from pathlib import Path
from typing import Any

import fitz  # PyMuPDF
from PIL import Image
from pypdf import PdfReader, PdfWriter


def get_capabilities() -> dict[str, bool]:
    """Detect available local PDF engines and optional system binaries."""
    return {
        "pymupdf": True,
        "pypdf": True,
        "pillow": True,
        "ocrmypdf": shutil.which("ocrmypdf") is not None,
        "tesseract": shutil.which("tesseract") is not None,
        "qpdf": shutil.which("qpdf") is not None,
        "libreoffice": (shutil.which("soffice") or shutil.which("libreoffice")) is not None,
    }


def _parse_page_ranges(range_str: str, total_pages: int) -> list[int]:
    """Parse 1-based page range string like '1-3, 5, 7-8' into 0-based indices."""
    indices: list[int] = []
    for part in range_str.split(","):
        part = part.strip()
        if not part:
            continue
        if "-" in part:
            start_s, end_s = part.split("-", 1)
            start = max(1, int(start_s.strip()))
            end = min(total_pages, int(end_s.strip()))
            if start <= end:
                indices.extend(range(start - 1, end))
        else:
            p = int(part)
            if 1 <= p <= total_pages:
                indices.append(p - 1)
    if not indices:
        raise ValueError(f"No valid pages found in range '{range_str}' (total pages: {total_pages}).")
    return indices


def _hex_to_rgb_tuple(hex_color: str) -> tuple[float, float, float]:
    h = hex_color.lstrip("#")
    if len(h) != 6:
        return (0.4, 0.45, 0.55)
    return (
        int(h[0:2], 16) / 255.0,
        int(h[2:4], 16) / 255.0,
        int(h[4:6], 16) / 255.0,
    )


def inspect_pdf(pdf_bytes: bytes) -> dict[str, Any]:
    with fitz.open(stream=pdf_bytes, filetype="pdf") as doc:
        pages = []
        for i, page in enumerate(doc):
            rect = page.rect
            pages.append(
                {
                    "page": i + 1,
                    "width": round(rect.width, 2),
                    "height": round(rect.height, 2),
                    "rotation": page.rotation,
                }
            )
        return {
            "page_count": doc.page_count,
            "is_encrypted": doc.is_encrypted,
            "metadata": doc.metadata or {},
            "size_bytes": len(pdf_bytes),
            "pages": pages,
        }


def render_page(pdf_bytes: bytes, page_number: int = 1, zoom: float = 1.5) -> bytes:
    with fitz.open(stream=pdf_bytes, filetype="pdf") as doc:
        if page_number < 1 or page_number > doc.page_count:
            raise ValueError(f"Page {page_number} out of range (1..{doc.page_count}).")
        page = doc.load_page(page_number - 1)
        mat = fitz.Matrix(zoom, zoom)
        pix = page.get_pixmap(matrix=mat, alpha=False)
        return pix.tobytes("png")


def extract_text(pdf_bytes: bytes, page_number: int | None = None) -> dict[str, Any]:
    with fitz.open(stream=pdf_bytes, filetype="pdf") as doc:
        if page_number is not None:
            if page_number < 1 or page_number > doc.page_count:
                raise ValueError(f"Page {page_number} out of range (1..{doc.page_count}).")
            text = doc.load_page(page_number - 1).get_text("text")
            return {"page_count": doc.page_count, "pages": [{"page": page_number, "text": text}]}

        pages_text = []
        full_parts = []
        for idx in range(doc.page_count):
            t = doc.load_page(idx).get_text("text")
            pages_text.append({"page": idx + 1, "text": t})
            full_parts.append(t)
        return {
            "page_count": doc.page_count,
            "full_text": "\n\n".join(full_parts),
            "pages": pages_text,
        }


def merge_pdfs(pdf_bytes_list: list[bytes]) -> bytes:
    if len(pdf_bytes_list) < 2:
        raise ValueError("Provide at least 2 PDF files to merge.")
    out_doc = fitz.open()
    try:
        for raw in pdf_bytes_list:
            with fitz.open(stream=raw, filetype="pdf") as src:
                out_doc.insert_pdf(src)
        return out_doc.tobytes(garbage=3, deflate=True)
    finally:
        out_doc.close()


def split_pdf(pdf_bytes: bytes, page_ranges: str | None = None, burst: bool = False) -> tuple[bytes, str]:
    """
    If burst=True, returns (zip_bytes, 'application/zip') with 1 PDF per page.
    Otherwise extracts page_ranges into a single PDF and returns (pdf_bytes, 'application/pdf').
    """
    with fitz.open(stream=pdf_bytes, filetype="pdf") as src:
        if burst:
            buf = io.BytesIO()
            with zipfile.ZipFile(buf, "w", zipfile.ZIP_DEFLATED) as zf:
                for i in range(src.page_count):
                    single = fitz.open()
                    single.insert_pdf(src, from_page=i, to_page=i)
                    zf.writestr(f"page_{i + 1:03d}.pdf", single.tobytes(garbage=2, deflate=True))
                    single.close()
            return buf.getvalue(), "application/zip"

        if not page_ranges:
            raise ValueError("Provide page_ranges (e.g. '1-3,5') or set burst=true.")
        indices = _parse_page_ranges(page_ranges, src.page_count)
        out = fitz.open()
        try:
            for idx in indices:
                out.insert_pdf(src, from_page=idx, to_page=idx)
            return out.tobytes(garbage=3, deflate=True), "application/pdf"
        finally:
            out.close()


def organize_pages(pdf_bytes: bytes, operations: list[dict[str, int]]) -> bytes:
    """
    PDFArranger-style visual page organizer.
    operations: list of {"page": 1-based page number, "rotate": 0|90|180|270}
    """
    if not operations:
        raise ValueError("operations list cannot be empty.")
    with fitz.open(stream=pdf_bytes, filetype="pdf") as src:
        out = fitz.open()
        try:
            for op in operations:
                p_num = int(op["page"])
                if p_num < 1 or p_num > src.page_count:
                    raise ValueError(f"Page {p_num} out of range (1..{src.page_count}).")
                out.insert_pdf(src, from_page=p_num - 1, to_page=p_num - 1)
                rot = int(op.get("rotate", 0)) % 360
                if rot:
                    page = out[-1]
                    page.set_rotation((page.rotation + rot) % 360)
            return out.tobytes(garbage=3, deflate=True)
        finally:
            out.close()


def compress_pdf(pdf_bytes: bytes, level: str = "medium") -> bytes:
    """
    Compress PDF using PyMuPDF stream deflation, garbage collection,
    and optional image downsampling for medium/high compression.
    """
    with fitz.open(stream=pdf_bytes, filetype="pdf") as doc:
        if level in ("medium", "high"):
            dpi = 120 if level == "medium" else 85
            quality = 70 if level == "medium" else 50
            try:
                doc.rewrite_images(dpi_threshold=dpi + 30, dpi_target=dpi, quality=quality)
            except Exception:
                # Fallback if rewrite_images is not supported on a specific PDF object
                pass
        return doc.tobytes(garbage=4, deflate=True, clean=True)


def protect_pdf(pdf_bytes: bytes, user_password: str, owner_password: str | None = None) -> bytes:
    if not user_password:
        raise ValueError("Password cannot be empty.")
    with fitz.open(stream=pdf_bytes, filetype="pdf") as doc:
        perm = (
            fitz.PDF_PERM_ACCESSIBILITY
            | fitz.PDF_PERM_PRINT
            | fitz.PDF_PERM_COPY
            | fitz.PDF_PERM_ANNOTATE
        )
        return doc.tobytes(
            encryption=fitz.PDF_ENCRYPT_AES_256,
            user_pw=user_password,
            owner_pw=owner_password or user_password,
            permissions=perm,
        )


def unlock_pdf(pdf_bytes: bytes, password: str) -> bytes:
    with fitz.open(stream=pdf_bytes, filetype="pdf") as doc:
        if doc.needs_pass:
            if not doc.authenticate(password):
                raise ValueError("Incorrect password for encrypted PDF.")
        return doc.tobytes(garbage=2, deflate=True, encryption=fitz.PDF_ENCRYPT_NONE)


def add_watermark(
    pdf_bytes: bytes,
    text: str,
    opacity: float = 0.25,
    font_size: int = 42,
    color_hex: str = "#64748B",
) -> bytes:
    if not text.strip():
        raise ValueError("Watermark text cannot be empty.")
    color = _hex_to_rgb_tuple(color_hex)
    with fitz.open(stream=pdf_bytes, filetype="pdf") as doc:
        for page in doc:
            rect = page.rect
            center_rect = fitz.Rect(
                rect.width * 0.1,
                rect.height * 0.35,
                rect.width * 0.9,
                rect.height * 0.65,
            )
            page.insert_textbox(
                center_rect,
                text,
                fontsize=font_size,
                color=color,
                fill_opacity=max(0.05, min(1.0, opacity)),
                align=fitz.TEXT_ALIGN_CENTER,
            )
        return doc.tobytes(garbage=3, deflate=True)


def sign_pdf(
    pdf_bytes: bytes,
    signature_png_bytes: bytes,
    page_number: int = 1,
    x_percent: float = 0.6,
    y_percent: float = 0.8,
    width_percent: float = 0.28,
) -> bytes:
    """
    DocuSeal-style signature embedding using normalized page coordinates (0.0 .. 1.0)
    so Flutter mobile, desktop, and web previews map identically to PDF points.
    """
    with fitz.open(stream=pdf_bytes, filetype="pdf") as doc:
        if page_number < 1 or page_number > doc.page_count:
            raise ValueError(f"Page {page_number} out of range (1..{doc.page_count}).")
        page = doc.load_page(page_number - 1)
        rect = page.rect

        with Image.open(io.BytesIO(signature_png_bytes)) as img:
            aspect = img.height / max(1, img.width)

        sig_w = rect.width * max(0.05, min(0.9, width_percent))
        sig_h = sig_w * aspect
        x0 = rect.width * max(0.0, min(0.95, x_percent))
        y0 = rect.height * max(0.0, min(0.95, y_percent))
        target_rect = fitz.Rect(x0, y0, x0 + sig_w, y0 + sig_h)

        page.insert_image(target_rect, stream=signature_png_bytes, keep_proportion=True)
        return doc.tobytes(garbage=3, deflate=True)


def images_to_pdf(image_bytes_list: list[bytes]) -> bytes:
    if not image_bytes_list:
        raise ValueError("Provide at least one image.")
    out = fitz.open()
    try:
        for img_bytes in image_bytes_list:
            with Image.open(io.BytesIO(img_bytes)) as im:
                rgb = im.convert("RGB")
                buf = io.BytesIO()
                rgb.save(buf, format="PNG")
                png_bytes = buf.getvalue()
                w, h = rgb.size
            page = out.new_page(width=w, height=h)
            page.insert_image(fitz.Rect(0, 0, w, h), stream=png_bytes)
        return out.tobytes(garbage=3, deflate=True)
    finally:
        out.close()


def pdf_to_images_zip(pdf_bytes: bytes, dpi: int = 150) -> bytes:
    zoom = max(72, min(300, dpi)) / 72.0
    buf = io.BytesIO()
    with fitz.open(stream=pdf_bytes, filetype="pdf") as doc:
        with zipfile.ZipFile(buf, "w", zipfile.ZIP_DEFLATED) as zf:
            mat = fitz.Matrix(zoom, zoom)
            for idx in range(doc.page_count):
                pix = doc.load_page(idx).get_pixmap(matrix=mat, alpha=False)
                zf.writestr(f"page_{idx + 1:03d}.png", pix.tobytes("png"))
    return buf.getvalue()


def html_or_text_to_pdf(content: str, is_html: bool = False) -> bytes:
    """Convert HTML or plain text locally to PDF using PyMuPDF Story."""
    html_body = content if is_html else f"<pre style='font-family: sans-serif; white-space: pre-wrap;'>{content}</pre>"
    story = fitz.Story(html=html_body)
    writer = fitz.DocumentWriter(buf := io.BytesIO())
    mediabox = fitz.paper_rect("a4")
    where = mediabox + (36, 36, -36, -36)
    more = True
    while more:
        dev = writer.begin_page(mediabox)
        more, _ = story.place(where)
        story.draw(dev, None)
        writer.end_page()
    writer.close()
    return buf.getvalue()


def ocr_pdf(pdf_bytes: bytes, language: str = "eng") -> bytes:
    """Run OCRmyPDF locally if installed."""
    if shutil.which("ocrmypdf") is None:
        raise RuntimeError(
            "OCRmyPDF is not installed on this machine. Install 'ocrmypdf' and 'tesseract' to enable local OCR."
        )
    with tempfile.TemporaryDirectory() as tmpdir:
        in_path = Path(tmpdir) / "input.pdf"
        out_path = Path(tmpdir) / "output.pdf"
        in_path.write_bytes(pdf_bytes)
        proc = subprocess.run(
            ["ocrmypdf", "-l", language, "--skip-text", str(in_path), str(out_path)],
            capture_output=True,
            text=True,
            timeout=180,
        )
        if proc.returncode != 0:
            raise RuntimeError(f"OCRmyPDF failed: {proc.stderr.strip() or proc.stdout.strip()}")
        return out_path.read_bytes()


def office_to_pdf(file_bytes: bytes, filename: str) -> bytes:
    """Convert Office documents (.docx, .xlsx, .pptx, .odt) using local LibreOffice headless."""
    soffice = shutil.which("soffice") or shutil.which("libreoffice")
    if soffice is None:
        raise RuntimeError(
            "LibreOffice is not installed on this machine. Install LibreOffice to convert Office files locally."
        )
    with tempfile.TemporaryDirectory() as tmpdir:
        in_path = Path(tmpdir) / filename
        in_path.write_bytes(file_bytes)
        proc = subprocess.run(
            [soffice, "--headless", "--convert-to", "pdf", "--outdir", tmpdir, str(in_path)],
            capture_output=True,
            text=True,
            timeout=120,
        )
        if proc.returncode != 0:
            raise RuntimeError(f"LibreOffice conversion failed: {proc.stderr.strip() or proc.stdout.strip()}")
        out_pdf = Path(tmpdir) / f"{in_path.stem}.pdf"
        if not out_pdf.exists():
            raise RuntimeError("LibreOffice finished without producing a PDF file.")
        return out_pdf.read_bytes()
