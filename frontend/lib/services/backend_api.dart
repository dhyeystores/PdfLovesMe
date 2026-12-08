import 'dart:convert';
import 'dart:typed_data';

import 'package:http/http.dart' as http;

class PdfDocumentItem {
  final String id;
  final String title;
  final String filename;
  final int sizeBytes;
  final int pageCount;
  final List<String> tags;
  final String? cloudUrl;
  final String notes;
  final String updatedAt;

  PdfDocumentItem({
    required this.id,
    required this.title,
    required this.filename,
    required this.sizeBytes,
    required this.pageCount,
    required this.tags,
    required this.cloudUrl,
    required this.notes,
    required this.updatedAt,
  });

  factory PdfDocumentItem.fromJson(Map<String, dynamic> json) {
    return PdfDocumentItem(
      id: json['id'] as String,
      title: (json['title'] ?? json['filename'] ?? 'Untitled') as String,
      filename: (json['filename'] ?? 'document.pdf') as String,
      sizeBytes: (json['size_bytes'] ?? 0) as int,
      pageCount: (json['page_count'] ?? 0) as int,
      tags: (json['tags'] as List<dynamic>? ?? const []).map((e) => e.toString()).toList(),
      cloudUrl: json['cloud_url'] as String?,
      notes: (json['notes'] ?? '') as String,
      updatedAt: (json['updated_at'] ?? '') as String,
    );
  }
}

class PickedFileBytes {
  final String name;
  final Uint8List bytes;

  PickedFileBytes({required this.name, required this.bytes});
}

class BackendApi {
  static const String defaultMediaApiUrl = 'https://media-hosting.dhyeyp254.workers.dev/api/upload';
  static const String defaultMediaApiKey = 'ct_dev_4317e486f8a24cd283dd65a5670aab84';
  static const int vercelSafeBodyLimitBytes = 3800000; // ~3.8 MB (under Vercel 4.5 MB limit)
  static const int mediaApiMaxBytes = 20 * 1024 * 1024; // 20 MB limit

  String baseUrl;
  String mediaApiUrl;
  String mediaApiKey;
  String ownerUsername;

  BackendApi({
    this.baseUrl = 'https://pdflovesme.dhyey.cc',
    this.mediaApiUrl = defaultMediaApiUrl,
    this.mediaApiKey = defaultMediaApiKey,
    this.ownerUsername = 'local',
  });

  Future<bool> checkUsernameAvailable(String username) async {
    final res = await http.get(_uri('/api/users/check', {'username': username.trim()}));
    _ensureSuccess(res);
    final body = jsonDecode(res.body) as Map<String, dynamic>;
    return (body['available'] ?? false) as bool;
  }

  Future<({String username, bool created})> setupOrVerifyUser(String username, String pin) async {
    final res = await http.post(
      _uri('/api/users/setup'),
      headers: {'Content-Type': 'application/json'},
      body: jsonEncode({'username': username.trim(), 'pin': pin.trim()}),
    );
    _ensureSuccess(res);
    final body = jsonDecode(res.body) as Map<String, dynamic>;
    return (
      username: (body['username'] ?? username.trim()) as String,
      created: (body['created'] ?? false) as bool,
    );
  }

  Uri _uri(String path, [Map<String, String>? query]) {
    final cleanBase = baseUrl.endsWith('/') ? baseUrl.substring(0, baseUrl.length - 1) : baseUrl;
    return Uri.parse('$cleanBase$path').replace(queryParameters: query);
  }

  Future<Map<String, dynamic>> getCapabilities() async {
    final res = await http.get(_uri('/api/capabilities'));
    _ensureSuccess(res);
    return jsonDecode(res.body) as Map<String, dynamic>;
  }

  Future<({String dbMode, List<PdfDocumentItem> documents})> listDocuments({
    String? tag,
    String? search,
  }) async {
    final query = <String, String>{'owner': ownerUsername};
    if (tag != null && tag.trim().isNotEmpty) query['tag'] = tag.trim();
    if (search != null && search.trim().isNotEmpty) query['search'] = search.trim();

    final res = await http.get(_uri('/api/documents', query.isEmpty ? null : query));
    _ensureSuccess(res);
    final body = jsonDecode(res.body) as Map<String, dynamic>;
    final docs = (body['documents'] as List<dynamic>)
        .map((e) => PdfDocumentItem.fromJson(e as Map<String, dynamic>))
        .toList();
    return (dbMode: (body['db_mode'] ?? 'local_json') as String, documents: docs);
  }

  /// Upload directly to the Media Hosting API (bypasses Vercel's 4.5 MB limit, up to 20 MB).
  Future<String> uploadBytesDirectToMediaApi(PickedFileBytes file) async {
    if (file.bytes.length > mediaApiMaxBytes) {
      throw Exception(
        'File is ${(file.bytes.length / (1024 * 1024)).toStringAsFixed(1)} MB (limit: 20 MB). Compress it first.',
      );
    }
    final target = mediaApiUrl.trim().isNotEmpty ? mediaApiUrl.trim() : defaultMediaApiUrl;
    final key = mediaApiKey.trim().isNotEmpty ? mediaApiKey.trim() : defaultMediaApiKey;

    final req = http.MultipartRequest('POST', Uri.parse(target));
    if (key.isNotEmpty) {
      req.headers['X-API-Key'] = key;
    }
    req.files.add(http.MultipartFile.fromBytes('file', file.bytes, filename: file.name));

    final res = await http.Response.fromStream(await req.send());
    _ensureSuccess(res);
    final body = jsonDecode(res.body) as Map<String, dynamic>;
    final url = (body['url'] ?? '') as String;
    if (url.isEmpty) {
      throw Exception('Media Hosting API did not return a URL.');
    }
    return url;
  }

  Future<PdfDocumentItem> registerCloudDocument({
    required String title,
    required String filename,
    required String cloudUrl,
    required int sizeBytes,
    int pageCount = 0,
    List<String> tags = const [],
    String notes = '',
  }) async {
    final res = await http.post(
      _uri('/api/documents/register-cloud'),
      headers: {'Content-Type': 'application/json'},
      body: jsonEncode({
        'title': title,
        'filename': filename,
        'cloud_url': cloudUrl,
        'size_bytes': sizeBytes,
        'page_count': pageCount,
        'tags': tags,
        'notes': notes,
        'owner_username': ownerUsername,
      }),
    );
    _ensureSuccess(res);
    final body = jsonDecode(res.body) as Map<String, dynamic>;
    return PdfDocumentItem.fromJson(body['document'] as Map<String, dynamic>);
  }

  Future<PdfDocumentItem> saveDocument({
    required PickedFileBytes file,
    String? title,
    String tags = '',
    String notes = '',
    bool forceDirectCloud = false,
  }) async {
    // Bypass Vercel's 4.5 MB limit automatically for larger PDFs
    if (forceDirectCloud || file.bytes.length > vercelSafeBodyLimitBytes) {
      final cloudUrl = await uploadBytesDirectToMediaApi(file);
      final tagList = tags.split(',').map((t) => t.trim()).where((t) => t.isNotEmpty).toList();
      return registerCloudDocument(
        title: (title != null && title.trim().isNotEmpty) ? title.trim() : file.name.replaceAll('.pdf', ''),
        filename: file.name,
        cloudUrl: cloudUrl,
        sizeBytes: file.bytes.length,
        tags: tagList,
        notes: notes.trim(),
      );
    }

    final req = http.MultipartRequest('POST', _uri('/api/documents'));
    req.files.add(http.MultipartFile.fromBytes('file', file.bytes, filename: file.name));
    req.fields['owner_username'] = ownerUsername;
    if (title != null && title.trim().isNotEmpty) req.fields['title'] = title.trim();
    if (tags.trim().isNotEmpty) req.fields['tags'] = tags.trim();
    if (notes.trim().isNotEmpty) req.fields['notes'] = notes.trim();

    final res = await http.Response.fromStream(await req.send());
    _ensureSuccess(res);
    final body = jsonDecode(res.body) as Map<String, dynamic>;
    return PdfDocumentItem.fromJson(body['document'] as Map<String, dynamic>);
  }

  Future<PdfDocumentItem> updateDocument(
    String docId, {
    String? title,
    List<String>? tags,
    String? notes,
  }) async {
    final payload = <String, dynamic>{};
    if (title != null) payload['title'] = title;
    if (tags != null) payload['tags'] = tags;
    if (notes != null) payload['notes'] = notes;

    final res = await http.patch(
      _uri('/api/documents/$docId'),
      headers: {'Content-Type': 'application/json'},
      body: jsonEncode(payload),
    );
    _ensureSuccess(res);
    final body = jsonDecode(res.body) as Map<String, dynamic>;
    return PdfDocumentItem.fromJson(body['document'] as Map<String, dynamic>);
  }

  Future<Uint8List> downloadDocument(String docId) async {
    final res = await http.get(_uri('/api/documents/$docId/download'));
    _ensureSuccess(res);
    return res.bodyBytes;
  }

  String pageImageUrl(String docId, int pageNumber, {double zoom = 1.5}) {
    return _uri('/api/documents/$docId/page/$pageNumber', {'zoom': zoom.toString()}).toString();
  }

  Future<void> deleteDocument(String docId) async {
    final res = await http.delete(_uri('/api/documents/$docId'));
    _ensureSuccess(res);
  }

  Future<({PdfDocumentItem document, bool wasCompressed, int originalSizeBytes, int finalSizeBytes})>
      uploadDocumentToCloud(String docId) async {
    final payload = <String, dynamic>{};
    if (mediaApiUrl.trim().isNotEmpty) payload['api_url'] = mediaApiUrl.trim();
    if (mediaApiKey.trim().isNotEmpty) payload['api_key'] = mediaApiKey.trim();

    final res = await http.post(
      _uri('/api/documents/$docId/upload-cloud'),
      headers: {'Content-Type': 'application/json'},
      body: jsonEncode(payload),
    );
    _ensureSuccess(res);
    final body = jsonDecode(res.body) as Map<String, dynamic>;
    return (
      document: PdfDocumentItem.fromJson(body['document'] as Map<String, dynamic>),
      wasCompressed: (body['was_compressed'] ?? false) as bool,
      originalSizeBytes: (body['original_size_bytes'] ?? 0) as int,
      finalSizeBytes: (body['final_size_bytes'] ?? 0) as int,
    );
  }

  Future<Map<String, dynamic>> inspectPdf(PickedFileBytes file) async {
    final req = http.MultipartRequest('POST', _uri('/api/tools/inspect'));
    req.files.add(http.MultipartFile.fromBytes('file', file.bytes, filename: file.name));
    final res = await http.Response.fromStream(await req.send());
    _ensureSuccess(res);
    return jsonDecode(res.body) as Map<String, dynamic>;
  }

  Future<Uint8List> renderUploadedPage(PickedFileBytes file, int pageNumber, {double zoom = 0.6}) async {
    final req = http.MultipartRequest('POST', _uri('/api/tools/render-page'));
    req.files.add(http.MultipartFile.fromBytes('file', file.bytes, filename: file.name));
    req.fields['page_number'] = pageNumber.toString();
    req.fields['zoom'] = zoom.toString();
    final res = await http.Response.fromStream(await req.send());
    _ensureSuccess(res);
    return res.bodyBytes;
  }

  Future<String> extractText(PickedFileBytes file, {String outputFormat = 'text'}) async {
    final req = http.MultipartRequest('POST', _uri('/api/tools/extract-text'));
    req.files.add(http.MultipartFile.fromBytes('file', file.bytes, filename: file.name));
    req.fields['output_format'] = outputFormat;
    final res = await http.Response.fromStream(await req.send());
    _ensureSuccess(res);
    final body = jsonDecode(res.body) as Map<String, dynamic>;
    return (body['full_text'] ?? '') as String;
  }

  Future<Uint8List> mergePdfs(List<PickedFileBytes> files) async {
    final req = http.MultipartRequest('POST', _uri('/api/tools/merge'));
    for (final f in files) {
      req.files.add(http.MultipartFile.fromBytes('files', f.bytes, filename: f.name));
    }
    final res = await http.Response.fromStream(await req.send());
    _ensureSuccess(res);
    return res.bodyBytes;
  }

  Future<Uint8List> splitPdf(PickedFileBytes file, {String? pageRanges, bool burst = false}) async {
    final req = http.MultipartRequest('POST', _uri('/api/tools/split'));
    req.files.add(http.MultipartFile.fromBytes('file', file.bytes, filename: file.name));
    if (pageRanges != null && pageRanges.trim().isNotEmpty) {
      req.fields['page_ranges'] = pageRanges.trim();
    }
    req.fields['burst'] = burst.toString();
    final res = await http.Response.fromStream(await req.send());
    _ensureSuccess(res);
    return res.bodyBytes;
  }

  Future<Uint8List> organizePages(PickedFileBytes file, List<Map<String, int>> operations) async {
    final req = http.MultipartRequest('POST', _uri('/api/tools/organize'));
    req.files.add(http.MultipartFile.fromBytes('file', file.bytes, filename: file.name));
    req.fields['operations_json'] = jsonEncode(operations);
    final res = await http.Response.fromStream(await req.send());
    _ensureSuccess(res);
    return res.bodyBytes;
  }

  Future<Uint8List> compressPdf(PickedFileBytes file, {String level = 'medium'}) async {
    final req = http.MultipartRequest('POST', _uri('/api/tools/compress'));
    req.files.add(http.MultipartFile.fromBytes('file', file.bytes, filename: file.name));
    req.fields['level'] = level;
    final res = await http.Response.fromStream(await req.send());
    _ensureSuccess(res);
    return res.bodyBytes;
  }

  Future<Uint8List> protectPdf(PickedFileBytes file, String password) async {
    final req = http.MultipartRequest('POST', _uri('/api/tools/protect'));
    req.files.add(http.MultipartFile.fromBytes('file', file.bytes, filename: file.name));
    req.fields['password'] = password;
    final res = await http.Response.fromStream(await req.send());
    _ensureSuccess(res);
    return res.bodyBytes;
  }

  Future<Uint8List> unlockPdf(PickedFileBytes file, String password) async {
    final req = http.MultipartRequest('POST', _uri('/api/tools/unlock'));
    req.files.add(http.MultipartFile.fromBytes('file', file.bytes, filename: file.name));
    req.fields['password'] = password;
    final res = await http.Response.fromStream(await req.send());
    _ensureSuccess(res);
    return res.bodyBytes;
  }

  Future<Uint8List> addWatermark(PickedFileBytes file, {required String text, double opacity = 0.25}) async {
    final req = http.MultipartRequest('POST', _uri('/api/tools/watermark'));
    req.files.add(http.MultipartFile.fromBytes('file', file.bytes, filename: file.name));
    req.fields['text'] = text;
    req.fields['opacity'] = opacity.toString();
    final res = await http.Response.fromStream(await req.send());
    _ensureSuccess(res);
    return res.bodyBytes;
  }

  Future<Uint8List> addPageNumbers(
    PickedFileBytes file, {
    String position = 'bottom-center',
    int startNumber = 1,
    String formatStr = 'Page {n} of {total}',
  }) async {
    final req = http.MultipartRequest('POST', _uri('/api/tools/page-numbers'));
    req.files.add(http.MultipartFile.fromBytes('file', file.bytes, filename: file.name));
    req.fields['position'] = position;
    req.fields['start_number'] = startNumber.toString();
    req.fields['format_str'] = formatStr;
    final res = await http.Response.fromStream(await req.send());
    _ensureSuccess(res);
    return res.bodyBytes;
  }

  Future<Uint8List> addHeaderFooter(PickedFileBytes file, {String header = '', String footer = ''}) async {
    final req = http.MultipartRequest('POST', _uri('/api/tools/header-footer'));
    req.files.add(http.MultipartFile.fromBytes('file', file.bytes, filename: file.name));
    req.fields['header'] = header;
    req.fields['footer'] = footer;
    final res = await http.Response.fromStream(await req.send());
    _ensureSuccess(res);
    return res.bodyBytes;
  }

  Future<Uint8List> cropPdf(
    PickedFileBytes file, {
    double topPct = 0.0,
    double bottomPct = 0.0,
    double leftPct = 0.0,
    double rightPct = 0.0,
  }) async {
    final req = http.MultipartRequest('POST', _uri('/api/tools/crop'));
    req.files.add(http.MultipartFile.fromBytes('file', file.bytes, filename: file.name));
    req.fields['top_pct'] = topPct.toString();
    req.fields['bottom_pct'] = bottomPct.toString();
    req.fields['left_pct'] = leftPct.toString();
    req.fields['right_pct'] = rightPct.toString();
    final res = await http.Response.fromStream(await req.send());
    _ensureSuccess(res);
    return res.bodyBytes;
  }

  Future<Uint8List> resizePdf(PickedFileBytes file, {String paperSize = 'a4'}) async {
    final req = http.MultipartRequest('POST', _uri('/api/tools/resize'));
    req.files.add(http.MultipartFile.fromBytes('file', file.bytes, filename: file.name));
    req.fields['paper_size'] = paperSize;
    final res = await http.Response.fromStream(await req.send());
    _ensureSuccess(res);
    return res.bodyBytes;
  }

  Future<Uint8List> nUpPdf(PickedFileBytes file, {int pagesPerSheet = 2}) async {
    final req = http.MultipartRequest('POST', _uri('/api/tools/n-up'));
    req.files.add(http.MultipartFile.fromBytes('file', file.bytes, filename: file.name));
    req.fields['pages_per_sheet'] = pagesPerSheet.toString();
    final res = await http.Response.fromStream(await req.send());
    _ensureSuccess(res);
    return res.bodyBytes;
  }

  Future<Uint8List> grayscaleOrInvert(PickedFileBytes file, {bool invert = false}) async {
    final req = http.MultipartRequest('POST', _uri('/api/tools/grayscale'));
    req.files.add(http.MultipartFile.fromBytes('file', file.bytes, filename: file.name));
    req.fields['invert'] = invert.toString();
    final res = await http.Response.fromStream(await req.send());
    _ensureSuccess(res);
    return res.bodyBytes;
  }

  Future<Uint8List> redactPdf(PickedFileBytes file, String terms) async {
    final req = http.MultipartRequest('POST', _uri('/api/tools/redact'));
    req.files.add(http.MultipartFile.fromBytes('file', file.bytes, filename: file.name));
    req.fields['terms'] = terms;
    final res = await http.Response.fromStream(await req.send());
    _ensureSuccess(res);
    return res.bodyBytes;
  }

  Future<Uint8List> updateMetadata(
    PickedFileBytes file, {
    Map<String, String> metadata = const {},
    bool strip = false,
  }) async {
    final req = http.MultipartRequest('POST', _uri('/api/tools/metadata'));
    req.files.add(http.MultipartFile.fromBytes('file', file.bytes, filename: file.name));
    req.fields['strip'] = strip.toString();
    req.fields['metadata_json'] = jsonEncode(metadata);
    final res = await http.Response.fromStream(await req.send());
    _ensureSuccess(res);
    return res.bodyBytes;
  }

  Future<Uint8List> flattenPdf(PickedFileBytes file) async {
    final req = http.MultipartRequest('POST', _uri('/api/tools/flatten'));
    req.files.add(http.MultipartFile.fromBytes('file', file.bytes, filename: file.name));
    final res = await http.Response.fromStream(await req.send());
    _ensureSuccess(res);
    return res.bodyBytes;
  }

  Future<Uint8List> repairPdf(PickedFileBytes file) async {
    final req = http.MultipartRequest('POST', _uri('/api/tools/repair'));
    req.files.add(http.MultipartFile.fromBytes('file', file.bytes, filename: file.name));
    final res = await http.Response.fromStream(await req.send());
    _ensureSuccess(res);
    return res.bodyBytes;
  }

  Future<Map<String, dynamic>> comparePdfs(PickedFileBytes fileA, PickedFileBytes fileB) async {
    final req = http.MultipartRequest('POST', _uri('/api/tools/compare'));
    req.files.add(http.MultipartFile.fromBytes('file_a', fileA.bytes, filename: fileA.name));
    req.files.add(http.MultipartFile.fromBytes('file_b', fileB.bytes, filename: fileB.name));
    final res = await http.Response.fromStream(await req.send());
    _ensureSuccess(res);
    return jsonDecode(res.body) as Map<String, dynamic>;
  }

  Future<List<Map<String, dynamic>>> inspectFormFields(PickedFileBytes file) async {
    final req = http.MultipartRequest('POST', _uri('/api/tools/forms/inspect'));
    req.files.add(http.MultipartFile.fromBytes('file', file.bytes, filename: file.name));
    final res = await http.Response.fromStream(await req.send());
    _ensureSuccess(res);
    final body = jsonDecode(res.body) as Map<String, dynamic>;
    return (body['fields'] as List<dynamic>).cast<Map<String, dynamic>>();
  }

  Future<Uint8List> fillFormFields(
    PickedFileBytes file,
    Map<String, String> values, {
    bool flatten = false,
  }) async {
    final req = http.MultipartRequest('POST', _uri('/api/tools/forms/fill'));
    req.files.add(http.MultipartFile.fromBytes('file', file.bytes, filename: file.name));
    req.fields['values_json'] = jsonEncode(values);
    req.fields['flatten'] = flatten.toString();
    final res = await http.Response.fromStream(await req.send());
    _ensureSuccess(res);
    return res.bodyBytes;
  }

  Future<Uint8List> signPdf({
    required PickedFileBytes file,
    required Uint8List signaturePng,
    int pageNumber = 1,
    double xPercent = 0.6,
    double yPercent = 0.78,
    double widthPercent = 0.28,
  }) async {
    final req = http.MultipartRequest('POST', _uri('/api/tools/sign'));
    req.files.add(http.MultipartFile.fromBytes('file', file.bytes, filename: file.name));
    req.files.add(http.MultipartFile.fromBytes('signature', signaturePng, filename: 'signature.png'));
    req.fields['page_number'] = pageNumber.toString();
    req.fields['x_percent'] = xPercent.toString();
    req.fields['y_percent'] = yPercent.toString();
    req.fields['width_percent'] = widthPercent.toString();
    final res = await http.Response.fromStream(await req.send());
    _ensureSuccess(res);
    return res.bodyBytes;
  }

  Future<Uint8List> imagesToPdf(List<PickedFileBytes> images) async {
    final req = http.MultipartRequest('POST', _uri('/api/tools/images-to-pdf'));
    for (final img in images) {
      req.files.add(http.MultipartFile.fromBytes('files', img.bytes, filename: img.name));
    }
    final res = await http.Response.fromStream(await req.send());
    _ensureSuccess(res);
    return res.bodyBytes;
  }

  Future<Uint8List> imagesToPdfPro(
    List<PickedFileBytes> images, {
    required List<Map<String, dynamic>> options,
    String pageSize = 'a4',
    String orientation = 'auto',
    bool whiteMargins = true,
    String compression = 'low',
    String password = '',
    String filename = 'images.pdf',
  }) async {
    final req = http.MultipartRequest('POST', _uri('/api/tools/images-to-pdf-pro'));
    for (final img in images) {
      req.files.add(http.MultipartFile.fromBytes('files', img.bytes, filename: img.name));
    }
    req.fields['options_json'] = jsonEncode(options);
    req.fields['page_size'] = pageSize;
    req.fields['orientation'] = orientation;
    req.fields['white_margins'] = whiteMargins.toString();
    req.fields['compression'] = compression;
    req.fields['password'] = password;
    req.fields['filename'] = filename;
    final res = await http.Response.fromStream(await req.send());
    _ensureSuccess(res);
    return res.bodyBytes;
  }

  Future<Uint8List> pdfToImagesZip(PickedFileBytes file, {int dpi = 150}) async {
    final req = http.MultipartRequest('POST', _uri('/api/tools/pdf-to-images'));
    req.files.add(http.MultipartFile.fromBytes('file', file.bytes, filename: file.name));
    req.fields['dpi'] = dpi.toString();
    final res = await http.Response.fromStream(await req.send());
    _ensureSuccess(res);
    return res.bodyBytes;
  }

  Future<Uint8List> textToPdf(
    String content, {
    bool isHtml = false,
    bool isMarkdown = false,
  }) async {
    final res = await http.post(
      _uri('/api/tools/text-to-pdf'),
      headers: {'Content-Type': 'application/json'},
      body: jsonEncode({
        'content': content,
        'is_html': isHtml,
        'is_markdown': isMarkdown,
        'filename': 'note.pdf',
      }),
    );
    _ensureSuccess(res);
    return res.bodyBytes;
  }

  Future<Uint8List> ocrPdf(PickedFileBytes file, {String language = 'eng'}) async {
    final req = http.MultipartRequest('POST', _uri('/api/tools/ocr'));
    req.files.add(http.MultipartFile.fromBytes('file', file.bytes, filename: file.name));
    req.fields['language'] = language;
    final res = await http.Response.fromStream(await req.send());
    _ensureSuccess(res);
    return res.bodyBytes;
  }

  Future<Uint8List> officeToPdf(PickedFileBytes file) async {
    final req = http.MultipartRequest('POST', _uri('/api/tools/office-to-pdf'));
    req.files.add(http.MultipartFile.fromBytes('file', file.bytes, filename: file.name));
    final res = await http.Response.fromStream(await req.send());
    _ensureSuccess(res);
    return res.bodyBytes;
  }

  void _ensureSuccess(http.Response res) {
    if (res.statusCode >= 400) {
      String msg = 'HTTP ${res.statusCode}';
      try {
        final decoded = jsonDecode(res.body);
        if (decoded is Map && decoded['detail'] != null) {
          msg = decoded['detail'].toString();
        }
      } catch (_) {
        if (res.body.isNotEmpty) msg = res.body;
      }
      throw Exception(msg);
    }
  }
}
