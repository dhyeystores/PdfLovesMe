import io
import json
import zipfile

import fitz
import pytest
from fastapi.testclient import TestClient
from PIL import Image

from app.main import app


def _make_sample_pdf(num_pages: int = 2, label: str = "MyPDF") -> bytes:
    doc = fitz.open()
    for i in range(num_pages):
        page = doc.new_page()
        page.insert_text((72, 72), f"{label} Page {i + 1}", fontsize=18)
    data = doc.tobytes()
    doc.close()
    return data


def _make_sample_png() -> bytes:
    img = Image.new("RGBA", (120, 40), (20, 40, 120, 255))
    buf = io.BytesIO()
    img.save(buf, format="PNG")
    return buf.getvalue()


@pytest.fixture
def client():
    with TestClient(app) as c:
        yield c


def test_health_and_capabilities(client: TestClient):
    res = client.get("/health")
    assert res.status_code == 200
    body = res.json()
    assert body["status"] == "ok"
    assert body["db_mode"] in ("local_json", "mongodb_atlas")

    cap = client.get("/api/capabilities")
    assert cap.status_code == 200
    assert cap.json()["engines"]["pymupdf"] is True


def test_document_library_lifecycle(client: TestClient):
    pdf_bytes = _make_sample_pdf(3, "Contract")
    create_res = client.post(
        "/api/documents",
        files={"file": ("contract.pdf", pdf_bytes, "application/pdf")},
        data={"title": "Test Contract", "tags": "legal,2026", "notes": "Local test"},
    )
    assert create_res.status_code == 200
    doc = create_res.json()["document"]
    doc_id = doc["id"]
    assert doc["page_count"] == 3
    assert doc["tags"] == ["legal", "2026"]

    list_res = client.get("/api/documents", params={"tag": "legal"})
    assert list_res.status_code == 200
    assert any(d["id"] == doc_id for d in list_res.json()["documents"])

    page_res = client.get(f"/api/documents/{doc_id}/page/1")
    assert page_res.status_code == 200
    assert page_res.headers["content-type"] == "image/png"

    patch_res = client.patch(f"/api/documents/{doc_id}", json={"tags": ["archived"]})
    assert patch_res.status_code == 200
    assert patch_res.json()["document"]["tags"] == ["archived"]

    # Cloud upload with empty override URL should return clean 400
    from app.config import settings
    prev_url = settings.media_hosting_api_url
    settings.media_hosting_api_url = ""
    try:
        cloud_res = client.post(f"/api/documents/{doc_id}/upload-cloud")
        assert cloud_res.status_code == 400
    finally:
        settings.media_hosting_api_url = prev_url

    del_res = client.delete(f"/api/documents/{doc_id}")
    assert del_res.status_code == 200
    assert del_res.json()["deleted"] is True


def test_merge_split_organize_compress(client: TestClient):
    pdf1 = _make_sample_pdf(2, "First")
    pdf2 = _make_sample_pdf(2, "Second")

    merge_res = client.post(
        "/api/tools/merge",
        files=[
            ("files", ("a.pdf", pdf1, "application/pdf")),
            ("files", ("b.pdf", pdf2, "application/pdf")),
        ],
    )
    assert merge_res.status_code == 200
    merged = merge_res.content

    inspect_res = client.post(
        "/api/tools/inspect",
        files={"file": ("merged.pdf", merged, "application/pdf")},
    )
    assert inspect_res.status_code == 200
    assert inspect_res.json()["page_count"] == 4

    split_res = client.post(
        "/api/tools/split",
        files={"file": ("merged.pdf", merged, "application/pdf")},
        data={"page_ranges": "2-3", "burst": "false"},
    )
    assert split_res.status_code == 200
    with fitz.open(stream=split_res.content, filetype="pdf") as d:
        assert d.page_count == 2

    burst_res = client.post(
        "/api/tools/split",
        files={"file": ("merged.pdf", merged, "application/pdf")},
        data={"burst": "true"},
    )
    assert burst_res.status_code == 200
    with zipfile.ZipFile(io.BytesIO(burst_res.content)) as zf:
        assert len(zf.namelist()) == 4

    ops = json.dumps([{"page": 4, "rotate": 90}, {"page": 1, "rotate": 0}])
    org_res = client.post(
        "/api/tools/organize",
        files={"file": ("merged.pdf", merged, "application/pdf")},
        data={"operations_json": ops},
    )
    assert org_res.status_code == 200
    with fitz.open(stream=org_res.content, filetype="pdf") as d:
        assert d.page_count == 2
        assert d[0].rotation == 90

    comp_res = client.post(
        "/api/tools/compress",
        files={"file": ("merged.pdf", merged, "application/pdf")},
        data={"level": "high"},
    )
    assert comp_res.status_code == 200


def test_protect_unlock_watermark_sign_convert(client: TestClient):
    pdf = _make_sample_pdf(1, "Secure")

    prot_res = client.post(
        "/api/tools/protect",
        files={"file": ("doc.pdf", pdf, "application/pdf")},
        data={"password": "secret123"},
    )
    assert prot_res.status_code == 200
    encrypted = prot_res.content

    unlock_res = client.post(
        "/api/tools/unlock",
        files={"file": ("enc.pdf", encrypted, "application/pdf")},
        data={"password": "secret123"},
    )
    assert unlock_res.status_code == 200

    wm_res = client.post(
        "/api/tools/watermark",
        files={"file": ("doc.pdf", pdf, "application/pdf")},
        data={"text": "CONFIDENTIAL", "opacity": "0.3"},
    )
    assert wm_res.status_code == 200

    sig_res = client.post(
        "/api/tools/sign",
        files={
            "file": ("doc.pdf", pdf, "application/pdf"),
            "signature": ("sig.png", _make_sample_png(), "image/png"),
        },
        data={"page_number": "1", "x_percent": "0.5", "y_percent": "0.7", "width_percent": "0.3"},
    )
    assert sig_res.status_code == 200

    img_to_pdf = client.post(
        "/api/tools/images-to-pdf",
        files=[("files", ("pic.png", _make_sample_png(), "image/png"))],
    )
    assert img_to_pdf.status_code == 200

    text_to_pdf = client.post(
        "/api/tools/text-to-pdf",
        json={"content": "Hello MyPDF Local!", "is_html": False, "filename": "note.pdf"},
    )
    assert text_to_pdf.status_code == 200

    extract_res = client.post(
        "/api/tools/extract-text",
        files={"file": ("doc.pdf", pdf, "application/pdf")},
    )
    assert extract_res.status_code == 200
    assert "Secure Page 1" in extract_res.json()["full_text"]
