# MyPDF (PdfLovesMe) — Local-First PDF Toolkit & Library

A local-first cross-platform **Flutter** app (Android, iOS, Windows Desktop, Web) paired with a **Python FastAPI** backend (deployable on **Vercel** or locally), **MongoDB Atlas** metadata store (with automatic local JSON fallback), and direct **Media Hosting API** cloud uploads (up to **20 MB**, bypassing Vercel's 4.5 MB request limit). No sign-in or login required.

---

## Features

### Visual Studios & Export Options
- **Image-to-PDF Studio**: Numbered image grid, Camera/Gallery picker, tap-to-edit **Rotate** & **Live Filters** (`Original`, `Docs`, `Image`, `Super`, `Enhanced`), White Margins, Compression, Page Size (`A4`, `Letter`, `Legal`, `Fit`), Orientation (`Auto`, `Portrait`, `Landscape`), Preview & Convert.
- **Visual Merge PDFs**: Numbered PDF cards with rendered page-1 thumbnails, page counts, reorder, reverse, delete, and `+ Add PDFs`.
- **Visual Split / Extract**: Tap-to-select page thumbnail grid with `All / Clear` selection.
- **Visual Page Organizer**: Drag/move, rotate `90°`, duplicate, delete, reverse order, and tap-to-zoom preview on any PDF or Library document.
- **Universal Export Options Sheet**: Every PDF tool finishes with **Rename PDF before sharing**, optional **AES-256 Password**, **Compression** (`None`, `Low`, `Medium`, `High`), **Page Size**, **PREVIEW**, **SAVE / SHARE**, **Upload Cloud**, and **Save Library**.

### 30+ PDF Tools (PDF Studio)
- **Organize**: Merge PDFs, Split / Extract, Burst PDF → ZIP, Organize Pages, N-Up (`2` or `4` pages per sheet).
- **Edit & Sign**: Sign PDF (draw & place signature), Fill PDF Forms (AcroForm + flatten), Watermark, Page Numbers, Header & Footer, Crop Margins, Resize Pages, Compress PDF, Grayscale PDF, Dark Mode PDF (invert colors), Flatten PDF, Repair / Clean PDF.
- **Security & Privacy**: Protect PDF (AES-256), Unlock PDF, Redact Text (permanent black-out), Edit / Strip Metadata.
- **Convert & Extract**: Camera Scan → PDF, Images → PDF, PDF → Images (ZIP), Markdown / HTML / Text → PDF, Extract Text / Markdown / HTML, **On-Device OCR** (Google ML Kit on Android/iOS, or local `ocrmypdf`), Office → PDF (local LibreOffice).
- **Inspect**: Compare 2 PDFs (text diff), Inspect Structure (page sizes, rotation, encryption, metadata).

### Convenience & Offline-First
- **Starred & Most Used / Recents Quick-Launch Widget**: Star (`★`) any tool and launch your pinned or most-used tools in 1 tap from Library or PDF Studio.
- **On-Device OCR (Install / Uninstall)**: Runs offline on Android/iOS via Google ML Kit; can be enabled/uninstalled in **Settings & Models**.
- **Offline PDF Cache**: Caches downloaded PDFs on-device for offline viewing/sharing, with cache size & **Clear** button in Settings.
- **Open With / Share to MyPDF**: Open or share PDFs directly from WhatsApp, Gmail, or Files into MyPDF.
- **Paperless-ngx-Style Library**: Search, tag filter chips, edit title/tags/notes, page viewer with pinch-to-zoom & text extraction, and 1-tap **Save to Cloud** (auto-compresses PDFs over 20 MB).

---

## 1. Run the Python Backend Locally

```powershell
cd backend
copy .env.example .env
# (Optional) Edit .env to add MONGODB_ATLAS_URL
.\.venv\Scripts\python.exe run.py
```

Backend runs at `http://127.0.0.1:8000` (Swagger docs at `http://127.0.0.1:8000/docs`).

Run tests:
```powershell
cd backend
.\.venv\Scripts\python.exe -m pytest -v
```

---

## 2. Deploy the Python Backend on Vercel

The `backend/` directory is pre-configured for **Vercel Serverless Python** ([vercel.json](backend/vercel.json) + [api/index.py](backend/api/index.py)):

1. Import the GitHub repo in Vercel and set **Root Directory** to `backend`.
2. Set **Environment Variables**:
   - `MONGODB_ATLAS_URL` — your MongoDB Atlas connection string
   - `MONGODB_DB_NAME` — `mypdf`
   - `MEDIA_HOSTING_API_URL` — your Media Hosting `/api/upload` URL
   - `MEDIA_HOSTING_API_KEY` — your `X-API-Key`
3. Deploy. Make sure **Vercel Authentication / Deployment Protection** is disabled so the mobile app can reach the API.

> **Note:** Files larger than `3.8 MB` (up to `20 MB`) are uploaded directly from the Flutter app to the Media Hosting API and registered via `/api/documents/register-cloud`, bypassing Vercel's `4.5 MB` serverless payload limit.

---

## 3. Build & Run the Flutter App

```powershell
cd frontend
flutter pub get
flutter run                 # or: flutter run -d windows / -d chrome
flutter build apk --release # outputs build/app/outputs/flutter-apk/app-release.apk
```

A GitHub Actions workflow ([build-apk.yml](.github/workflows/build-apk.yml)) also builds `app-release.apk` automatically on pushes to `main`.
