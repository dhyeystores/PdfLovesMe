# MyPDF — Local-First PDF Toolkit & Library

A local-first cross-platform **Flutter** app (Android, iOS, Windows Desktop, Web) paired with a **Python FastAPI** backend, **MongoDB Atlas** metadata store (with automatic local JSON fallback), and an optional **Media Hosting API** uploader for saving PDFs to the cloud when requested. No sign-in or login required.

## Architecture

- **Backend (`backend/`)**: FastAPI + PyMuPDF (`fitz`) + `pypdf` + `Pillow` + `Motor` (MongoDB Atlas).
  - Works offline out of the box using `storage/files/` and `storage/library.json`.
  - Switches to **MongoDB Atlas** automatically when `MONGODB_ATLAS_URL` is set in `backend/.env`.
  - Uploads PDFs to your **Media Hosting API** only when you click **Save to Cloud (Media API)** on a document.
  - Optional local binaries (`ocrmypdf` + `tesseract` for OCR, `libreoffice`/`soffice` for Office → PDF) are auto-detected via `/api/capabilities`.
- **Frontend (`frontend/`)**: Flutter 3 Material 3 app with 3 tabs:
  - **Library**: Search, tag, view pages, download/share, or upload to your Media Hosting API.
  - **PDF Studio**: Merge, Split/Extract, Organize Pages (reorder/rotate/delete), Compress, Protect/Unlock (AES-256), Watermark, Sign PDF (interactive signature pad), Images → PDF, Text → PDF, Extract Text, OCR PDF, and Office → PDF.
  - **Settings**: Configure backend URL, inspect engine capabilities, and set/override Media Hosting API URL & Key.

## 1. Run the Python Backend Locally

```powershell
cd backend
copy .env.example .env
# (Optional) Edit .env to add MONGODB_ATLAS_URL and MEDIA_HOSTING_API_KEY
.\.venv\Scripts\python.exe run.py
```

Backend runs at `http://127.0.0.1:8000` (Swagger docs at `http://127.0.0.1:8000/docs`).

Run tests:
```powershell
cd backend
.\.venv\Scripts\python.exe -m pytest -v
```

## 2. Deploy the Python Backend on Vercel

The `backend/` folder is pre-configured for **Vercel Serverless Python** (`backend/vercel.json` + `backend/api/index.py`, automatic `/tmp/mypdf_storage` when `VERCEL=1`, and `cloud_url` fallback when `/tmp` is cold-started):

```powershell
cd backend
vercel --prod
```

In your Vercel Project **Environment Variables**, set:
- `MONGODB_ATLAS_URL` = your MongoDB Atlas connection string (required on Vercel for persistent document metadata)
- `MONGODB_DB_NAME` = `mypdf`
- `MEDIA_HOSTING_API_URL` = `https://media-hosting.dhyeyp254.workers.dev/api/upload`
- `MEDIA_HOSTING_API_KEY` = your API key (`X-API-Key`)

> **Note on Vercel limits:** Vercel serverless functions have a 4.5 MB request/response payload limit, and `/tmp` is ephemeral. Use **Save to Cloud (Media API)** so PDFs are stored on your Media Hosting worker and automatically fetched back on cold starts. Also note that `ocrmypdf` and `libreoffice` require a local/Docker host and are not available inside Vercel's Python runtime.

Then in the Flutter app's **Settings** tab, set **Backend URL** to your deployed Vercel URL (e.g., `https://your-mypdf-backend.vercel.app`).

## 2. Run the Flutter Frontend

> Note: Flutter SDK is required to build/run the frontend (`flutter --version`).

```powershell
cd frontend
flutter create .   # generates android/, ios/, windows/, web/ runner folders if not present
flutter pub get
flutter run        # or: flutter run -d windows / -d chrome
```

- On **Android Emulator**, set Backend URL in Settings to `http://10.0.2.2:8000`.
- On **Windows Desktop / Web**, use `http://127.0.0.1:8000`.
