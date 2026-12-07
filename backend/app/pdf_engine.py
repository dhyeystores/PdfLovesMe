from __future__ import annotations

import difflib
import html as html_lib
import io
import re
import shutil
import subprocess
import tempfile
import zipfile
from pathlib import Path
from typing import Any

import fitz  # PyMuPDF
from PIL import Image, ImageEnhance, ImageOps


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


def extract_text(pdf_bytes: bytes, page_number: int | None = None, output_format: str = "text") -> dict[str, Any]:
    fmt = "html" if output_format == "html" else "text"
    with fitz.open(stream=pdf_bytes, filetype="pdf") as doc:
        if page_number is not None:
            if page_number < 1 or page_number > doc.page_count:
                raise ValueError(f"Page {page_number} out of range (1..{doc.page_count}).")
            text = doc.load_page(page_number - 1).get_text(fmt)
            return {"page_count": doc.page_count, "pages": [{"page": page_number, "text": text}], "full_text": text}

        pages_text = []
        full_parts = []
        for idx in range(doc.page_count):
            t = doc.load_page(idx).get_text(fmt)
            pages_text.append({"page": idx + 1, "text": t})
            if output_format == "markdown":
                full_parts.append(f"## Page {idx + 1}\n\n{t.strip()}")
            else:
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
    """PDFArranger-style visual page organizer: reorder, duplicate, delete, rotate."""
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
    with fitz.open(stream=pdf_bytes, filetype="pdf") as doc:
        if level in ("medium", "high"):
            dpi = 120 if level == "medium" else 80
            quality = 70 if level == "medium" else 45
            try:
                doc.rewrite_images(dpi_threshold=dpi + 30, dpi_target=dpi, quality=quality)
            except Exception:
                pass
        return doc.tobytes(garbage=4, deflate=True, clean=True)


def compress_to_max_bytes(pdf_bytes: bytes, max_bytes: int = 20 * 1024 * 1024) -> tuple[bytes, bool]:
    """
    Ensure PDF is under max_bytes (default 20 MB).
    Returns (resulting_bytes, was_compressed).
    """
    if len(pdf_bytes) <= max_bytes:
        return pdf_bytes, False

    # Progressive compression passes from gentle to aggressive
    passes = [
        (120, 70),
        (96, 55),
        (72, 40),
        (55, 25),
    ]
    best = pdf_bytes
    for dpi, quality in passes:
        with fitz.open(stream=best, filetype="pdf") as doc:
            try:
                doc.rewrite_images(dpi_threshold=dpi + 15, dpi_target=dpi, quality=quality)
            except Exception:
                pass
            candidate = doc.tobytes(garbage=4, deflate=True, clean=True)
        if len(candidate) < len(best):
            best = candidate
        if len(best) <= max_bytes:
            return best, True

    if len(best) > max_bytes:
        raise ValueError(
            f"PDF is still {(len(best) / (1024 * 1024)):.1f} MB after maximum compression (limit: {max_bytes / (1024 * 1024):.0f} MB)."
        )
    return best, True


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


def add_page_numbers(
    pdf_bytes: bytes,
    position: str = "bottom-center",
    start_number: int = 1,
    format_str: str = "Page {n} of {total}",
    font_size: int = 11,
) -> bytes:
    with fitz.open(stream=pdf_bytes, filetype="pdf") as doc:
        total = doc.page_count
        for i, page in enumerate(doc):
            r = page.rect
            label = format_str.replace("{n}", str(i + start_number)).replace("{total}", str(total + start_number - 1))
            y0, y1 = (16, 38) if position.startswith("top") else (r.height - 36, r.height - 14)
            align = fitz.TEXT_ALIGN_CENTER
            if position.endswith("left"):
                align = fitz.TEXT_ALIGN_LEFT
            elif position.endswith("right"):
                align = fitz.TEXT_ALIGN_RIGHT
            box = fitz.Rect(36, y0, r.width - 36, y1)
            page.insert_textbox(box, label, fontsize=font_size, color=(0.25, 0.25, 0.25), align=align)
        return doc.tobytes(garbage=3, deflate=True)


def add_header_footer(
    pdf_bytes: bytes,
    header: str = "",
    footer: str = "",
    font_size: int = 10,
) -> bytes:
    if not header.strip() and not footer.strip():
        raise ValueError("Provide header or footer text.")
    with fitz.open(stream=pdf_bytes, filetype="pdf") as doc:
        for page in doc:
            r = page.rect
            if header.strip():
                page.insert_textbox(
                    fitz.Rect(36, 14, r.width - 36, 34),
                    header.strip(),
                    fontsize=font_size,
                    color=(0.3, 0.3, 0.3),
                    align=fitz.TEXT_ALIGN_CENTER,
                )
            if footer.strip():
                page.insert_textbox(
                    fitz.Rect(36, r.height - 34, r.width - 36, r.height - 14),
                    footer.strip(),
                    fontsize=font_size,
                    color=(0.3, 0.3, 0.3),
                    align=fitz.TEXT_ALIGN_CENTER,
                )
        return doc.tobytes(garbage=3, deflate=True)


def crop_pdf(
    pdf_bytes: bytes,
    top_pct: float = 0.0,
    bottom_pct: float = 0.0,
    left_pct: float = 0.0,
    right_pct: float = 0.0,
) -> bytes:
    with fitz.open(stream=pdf_bytes, filetype="pdf") as doc:
        for page in doc:
            r = page.rect
            new_rect = fitz.Rect(
                r.x0 + r.width * max(0.0, min(0.45, left_pct)),
                r.y0 + r.height * max(0.0, min(0.45, top_pct)),
                r.x1 - r.width * max(0.0, min(0.45, right_pct)),
                r.y1 - r.height * max(0.0, min(0.45, bottom_pct)),
            )
            page.set_cropbox(new_rect)
        return doc.tobytes(garbage=3, deflate=True)


def resize_pdf(pdf_bytes: bytes, paper_size: str = "a4") -> bytes:
    target_rect = fitz.paper_rect(paper_size.lower())
    with fitz.open(stream=pdf_bytes, filetype="pdf") as src:
        out = fitz.open()
        try:
            for i in range(src.page_count):
                new_page = out.new_page(width=target_rect.width, height=target_rect.height)
                new_page.show_pdf_page(target_rect, src, i)
            return out.tobytes(garbage=3, deflate=True)
        finally:
            out.close()


def n_up_pdf(pdf_bytes: bytes, pages_per_sheet: int = 2) -> bytes:
    if pages_per_sheet not in (2, 4):
        raise ValueError("pages_per_sheet must be 2 or 4.")
    a4 = fitz.paper_rect("a4")
    with fitz.open(stream=pdf_bytes, filetype="pdf") as src:
        out = fitz.open()
        try:
            if pages_per_sheet == 2:
                # Landscape A4 with 2 side-by-side pages
                w, h = a4.height, a4.width
                slots = [fitz.Rect(12, 12, w / 2 - 6, h - 12), fitz.Rect(w / 2 + 6, 12, w - 12, h - 12)]
            else:
                w, h = a4.width, a4.height
                slots = [
                    fitz.Rect(12, 12, w / 2 - 6, h / 2 - 6),
                    fitz.Rect(w / 2 + 6, 12, w - 12, h / 2 - 6),
                    fitz.Rect(12, h / 2 + 6, w / 2 - 6, h - 12),
                    fitz.Rect(w / 2 + 6, h / 2 + 6, w - 12, h - 12),
                ]
            for start in range(0, src.page_count, pages_per_sheet):
                sheet = out.new_page(width=w, height=h)
                for offset, slot in enumerate(slots):
                    idx = start + offset
                    if idx < src.page_count:
                        sheet.show_pdf_page(slot, src, idx)
            return out.tobytes(garbage=3, deflate=True)
        finally:
            out.close()


def grayscale_or_invert_pdf(pdf_bytes: bytes, invert: bool = False, dpi: int = 150) -> bytes:
    """Convert PDF pages to grayscale or dark-mode inverted colors."""
    zoom = max(72, min(250, dpi)) / 72.0
    mat = fitz.Matrix(zoom, zoom)
    with fitz.open(stream=pdf_bytes, filetype="pdf") as src:
        out = fitz.open()
        try:
            for page in src:
                pix = page.get_pixmap(matrix=mat, colorspace=fitz.csRGB if invert else fitz.csGRAY, alpha=False)
                img = Image.frombytes("RGB" if invert else "L", [pix.width, pix.height], pix.samples)
                if invert:
                    img = ImageOps.invert(img)
                buf = io.BytesIO()
                img.save(buf, format="PNG")
                new_p = out.new_page(width=page.rect.width, height=page.rect.height)
                new_p.insert_image(new_p.rect, stream=buf.getvalue())
            return out.tobytes(garbage=3, deflate=True)
        finally:
            out.close()


def redact_pdf(pdf_bytes: bytes, terms: list[str]) -> dict[str, Any]:
    clean_terms = [t.strip() for t in terms if t.strip()]
    if not clean_terms:
        raise ValueError("Provide at least one term to redact.")
    redactions = 0
    with fitz.open(stream=pdf_bytes, filetype="pdf") as doc:
        for page in doc:
            for term in clean_terms:
                rects = page.search_for(term)
                for r in rects:
                    page.add_redact_annot(r, fill=(0, 0, 0))
                    redactions += 1
            if redactions:
                page.apply_redactions()
        return {"pdf_bytes": doc.tobytes(garbage=3, deflate=True), "redactions": redactions}


def update_metadata(pdf_bytes: bytes, metadata: dict[str, str] | None = None, strip: bool = False) -> bytes:
    with fitz.open(stream=pdf_bytes, filetype="pdf") as doc:
        if strip:
            doc.set_metadata({})
        elif metadata is not None:
            current = doc.metadata or {}
            for key in ("title", "author", "subject", "keywords", "creator", "producer"):
                if key in metadata:
                    current[key] = metadata[key]
            doc.set_metadata(current)
        return doc.tobytes(garbage=3, deflate=True)


def flatten_pdf(pdf_bytes: bytes) -> bytes:
    """Flatten form widgets and annotations into static page content."""
    with fitz.open(stream=pdf_bytes, filetype="pdf") as doc:
        doc.bake(annots=True, widgets=True)
        return doc.tobytes(garbage=3, deflate=True)


def repair_pdf(pdf_bytes: bytes) -> bytes:
    """Rebuild and clean PDF cross-reference table and streams."""
    with fitz.open(stream=pdf_bytes, filetype="pdf") as doc:
        return doc.tobytes(garbage=4, deflate=True, clean=True)


def compare_pdfs(pdf_a: bytes, pdf_b: bytes) -> dict[str, Any]:
    a = extract_text(pdf_a)
    b = extract_text(pdf_b)
    lines_a = a["full_text"].splitlines()
    lines_b = b["full_text"].splitlines()
    diff = list(difflib.unified_diff(lines_a, lines_b, fromfile="PDF A", tofile="PDF B", lineterm=""))
    return {
        "pages_a": a["page_count"],
        "pages_b": b["page_count"],
        "diff_lines": diff[:500],
        "diff_text": "\n".join(diff[:500]) if diff else "No text differences found.",
    }


def inspect_form_fields(pdf_bytes: bytes) -> list[dict[str, Any]]:
    fields: list[dict[str, Any]] = []
    with fitz.open(stream=pdf_bytes, filetype="pdf") as doc:
        for page_idx, page in enumerate(doc):
            for widget in page.widgets():
                fields.append(
                    {
                        "page": page_idx + 1,
                        "name": widget.field_name or f"field_{len(fields) + 1}",
                        "type": widget.field_type_string,
                        "value": widget.field_value or "",
                    }
                )
    return fields


def fill_form_fields(pdf_bytes: bytes, values: dict[str, str], flatten: bool = False) -> bytes:
    with fitz.open(stream=pdf_bytes, filetype="pdf") as doc:
        for page in doc:
            for widget in page.widgets():
                name = widget.field_name
                if name and name in values:
                    widget.field_value = values[name]
                    widget.update()
        if flatten:
            doc.bake(annots=True, widgets=True)
        return doc.tobytes(garbage=3, deflate=True)


def sign_pdf(
    pdf_bytes: bytes,
    signature_png_bytes: bytes,
    page_number: int = 1,
    x_percent: float = 0.6,
    y_percent: float = 0.8,
    width_percent: float = 0.28,
) -> bytes:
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


def images_to_pdf_pro(
    images: list[bytes],
    options: list[dict[str, Any]] | None = None,
    page_size: str = "a4",
    orientation: str = "auto",
    white_margins: bool = True,
    compression: str = "low",
    password: str = "",
) -> bytes:
    """
    Full-featured Images -> PDF matching mobile scanner/converter options:
    - per-image rotate (0/90/180/270) & filter ('original', 'docs', 'image', 'super', 'enhanced')
    - page_size ('a4', 'letter', 'legal', 'fit')
    - orientation ('auto', 'portrait', 'landscape')
    - white_margins (bool)
    - compression ('none', 'low', 'medium', 'high')
    - optional AES-256 password
    """
    if not images:
        raise ValueError("Provide at least one image.")

    opts = options or [{} for _ in images]
    out = fitz.open()
    try:
        for idx, raw in enumerate(images):
            opt = opts[idx] if idx < len(opts) else {}
            rot = int(opt.get("rotate", 0)) % 360
            flt = str(opt.get("filter", "original")).lower()

            with Image.open(io.BytesIO(raw)) as im:
                img = ImageOps.exif_transpose(im).convert("RGB")
                if rot:
                    # PIL rotate is counter-clockwise; negate for clockwise
                    img = img.rotate(-rot, expand=True)

                if flt == "docs":
                    img = ImageOps.grayscale(img).convert("RGB")
                    img = ImageEnhance.Contrast(img).enhance(1.65)
                    img = ImageEnhance.Brightness(img).enhance(1.08)
                elif flt == "enhanced":
                    img = ImageEnhance.Contrast(img).enhance(1.25)
                    img = ImageEnhance.Sharpness(img).enhance(1.4)
                elif flt == "super":
                    img = ImageEnhance.Contrast(img).enhance(1.45)
                    img = ImageEnhance.Color(img).enhance(1.2)
                    img = ImageEnhance.Sharpness(img).enhance(1.6)

                iw, ih = img.size
                q_map = {"none": 95, "low": 85, "medium": 68, "high": 45}
                jpeg_q = q_map.get(compression.lower(), 85)
                buf = io.BytesIO()
                img.save(buf, format="JPEG", quality=jpeg_q, optimize=True)
                img_stream = buf.getvalue()

            if page_size.lower() == "fit":
                pw, ph = float(iw), float(ih)
            else:
                paper = fitz.paper_rect(page_size.lower())
                pw, ph = paper.width, paper.height
                is_img_landscape = iw > ih
                if orientation == "landscape" or (orientation == "auto" and is_img_landscape):
                    pw, ph = max(pw, ph), min(pw, ph)
                elif orientation == "portrait":
                    pw, ph = min(pw, ph), max(pw, ph)

            margin = 24.0 if (white_margins and page_size.lower() != "fit") else 0.0
            target_rect = fitz.Rect(margin, margin, pw - margin, ph - margin)
            page = out.new_page(width=pw, height=ph)
            page.insert_image(target_rect, stream=img_stream, keep_proportion=True)

        if password:
            perm = (
                fitz.PDF_PERM_ACCESSIBILITY
                | fitz.PDF_PERM_PRINT
                | fitz.PDF_PERM_COPY
                | fitz.PDF_PERM_ANNOTATE
            )
            return out.tobytes(
                garbage=4,
                deflate=True,
                encryption=fitz.PDF_ENCRYPT_AES_256,
                user_pw=password,
                owner_pw=password,
                permissions=perm,
            )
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


def _simple_markdown_to_html(md: str) -> str:
    lines = []
    for raw_line in md.splitlines():
        line = html_lib.escape(raw_line)
        if line.startswith("### "):
            lines.append(f"<h3>{line[4:]}</h3>")
        elif line.startswith("## "):
            lines.append(f"<h2>{line[3:]}</h2>")
        elif line.startswith("# "):
            lines.append(f"<h1>{line[2:]}</h1>")
        elif line.startswith("- ") or line.startswith("* "):
            lines.append(f"<p>&bull; {line[2:]}</p>")
        elif line.strip() == "":
            lines.append("<br/>")
        else:
            line = re.sub(r"\*\*(.+?)\*\*", r"<b>\1</b>", line)
            line = re.sub(r"`(.+?)`", r"<code>\1</code>", line)
            lines.append(f"<p>{line}</p>")
    return "<html><body style='font-family: sans-serif;'>" + "\n".join(lines) + "</body></html>"


def html_or_text_to_pdf(content: str, is_html: bool = False, is_markdown: bool = False) -> bytes:
    if is_html:
        html_body = content
    elif is_markdown:
        html_body = _simple_markdown_to_html(content)
    else:
        html_body = f"<pre style='font-family: sans-serif; white-space: pre-wrap;'>{html_lib.escape(content)}</pre>"

    story = fitz.Story(html=html_body)
    buf = io.BytesIO()
    writer = fitz.DocumentWriter(buf)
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
    if shutil.which("ocrmypdf") is None:
        raise RuntimeError(
            "OCRmyPDF is not installed on this host. Run the backend locally with 'ocrmypdf' and 'tesseract' installed for OCR."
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
    soffice = shutil.which("soffice") or shutil.which("libreoffice")
    if soffice is None:
        raise RuntimeError(
            "LibreOffice is not installed on this host. Run the backend locally with LibreOffice installed to convert Office files."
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
