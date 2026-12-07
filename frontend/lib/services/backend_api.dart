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
  String baseUrl;
  String mediaApiUrl;
  String mediaApiKey;

  BackendApi({
    this.baseUrl = 'https://pdflovesme.dhyey.cc',
    this.mediaApiUrl = '',
    this.mediaApiKey = '',
  });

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
    final query = <String, String>{};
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

  Future<PdfDocumentItem> saveDocument({
    required PickedFileBytes file,
    String? title,
    String tags = '',
    String notes = '',
  }) async {
    final req = http.MultipartRequest('POST', _uri('/api/documents'));
    req.files.add(http.MultipartFile.fromBytes('file', file.bytes, filename: file.name));
    if (title != null && title.trim().isNotEmpty) req.fields['title'] = title.trim();
    if (tags.trim().isNotEmpty) req.fields['tags'] = tags.trim();
    if (notes.trim().isNotEmpty) req.fields['notes'] = notes.trim();

    final streamed = await req.send();
    final res = await http.Response.fromStream(streamed);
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

  Future<PdfDocumentItem> uploadDocumentToCloud(String docId) async {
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
    return PdfDocumentItem.fromJson(body['document'] as Map<String, dynamic>);
  }

  Future<Map<String, dynamic>> inspectPdf(PickedFileBytes file) async {
    final req = http.MultipartRequest('POST', _uri('/api/tools/inspect'));
    req.files.add(http.MultipartFile.fromBytes('file', file.bytes, filename: file.name));
    final res = await http.Response.fromStream(await req.send());
    _ensureSuccess(res);
    return jsonDecode(res.body) as Map<String, dynamic>;
  }

  Future<Uint8List> renderUploadedPage(PickedFileBytes file, int pageNumber, {double zoom = 1.0}) async {
    final req = http.MultipartRequest('POST', _uri('/api/tools/render-page'));
    req.files.add(http.MultipartFile.fromBytes('file', file.bytes, filename: file.name));
    req.fields['page_number'] = pageNumber.toString();
    req.fields['zoom'] = zoom.toString();
    final res = await http.Response.fromStream(await req.send());
    _ensureSuccess(res);
    return res.bodyBytes;
  }

  Future<String> extractText(PickedFileBytes file) async {
    final req = http.MultipartRequest('POST', _uri('/api/tools/extract-text'));
    req.files.add(http.MultipartFile.fromBytes('file', file.bytes, filename: file.name));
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

  Future<Uint8List> organizePages(
    PickedFileBytes file,
    List<Map<String, int>> operations,
  ) async {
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

  Future<Uint8List> addWatermark(
    PickedFileBytes file, {
    required String text,
    double opacity = 0.25,
  }) async {
    final req = http.MultipartRequest('POST', _uri('/api/tools/watermark'));
    req.files.add(http.MultipartFile.fromBytes('file', file.bytes, filename: file.name));
    req.fields['text'] = text;
    req.fields['opacity'] = opacity.toString();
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

  Future<Uint8List> textToPdf(String content, {bool isHtml = false}) async {
    final res = await http.post(
      _uri('/api/tools/text-to-pdf'),
      headers: {'Content-Type': 'application/json'},
      body: jsonEncode({
        'content': content,
        'is_html': isHtml,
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
