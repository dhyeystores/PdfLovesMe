import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:image_picker/image_picker.dart';
import 'package:printing/printing.dart';
import 'package:signature/signature.dart';

import '../services/backend_api.dart';
import '../services/local_services.dart';
import '../utils/file_helpers.dart';
import 'organize_pages_screen.dart';

class ToolsScreen extends StatefulWidget {
  final BackendApi api;
  final VoidCallback onLibraryChanged;

  const ToolsScreen({
    super.key,
    required this.api,
    required this.onLibraryChanged,
  });

  @override
  State<ToolsScreen> createState() => _ToolsScreenState();
}

class _ToolsScreenState extends State<ToolsScreen> {
  bool _busy = false;
  String _category = 'All';
  String _query = '';

  Future<void> _runTool(Future<void> Function() action) async {
    setState(() => _busy = true);
    try {
      await action();
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Error: $e')));
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _showResult(Uint8List bytes, String filename) async {
    if (!mounted) return;
    await showPdfResultSheet(
      context,
      pdfBytes: bytes,
      filename: filename,
      api: widget.api,
      onSavedToLibrary: widget.onLibraryChanged,
    );
  }

  // ---- Organize & Merge/Split ----

  Future<void> _mergePdfs() async {
    final files = await pickMultipleFiles(extensions: const ['pdf']);
    if (files.length < 2) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Select at least 2 PDF files to merge.')),
        );
      }
      return;
    }
    await _runTool(() async {
      final out = await widget.api.mergePdfs(files);
      await _showResult(out, 'merged.pdf');
    });
  }

  Future<void> _splitPdf({bool burst = false}) async {
    final file = await pickSingleFile(extensions: const ['pdf']);
    if (file == null || !mounted) return;
    if (burst) {
      await _runTool(() async {
        final zipBytes = await widget.api.splitPdf(file, burst: true);
        await Printing.sharePdf(bytes: zipBytes, filename: 'split_pages.zip');
      });
      return;
    }
    final ctrl = TextEditingController(text: '1-2');
    final range = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Split / Extract Pages'),
        content: TextField(
          controller: ctrl,
          decoration: const InputDecoration(
            labelText: 'Page ranges (1-based)',
            hintText: 'e.g. 1-3, 5',
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(ctx, ctrl.text), child: const Text('Extract')),
        ],
      ),
    );
    if (range == null || range.trim().isEmpty) return;
    await _runTool(() async {
      final out = await widget.api.splitPdf(file, pageRanges: range);
      await _showResult(out, 'extracted.pdf');
    });
  }

  Future<void> _organizePages() async {
    final file = await pickSingleFile(extensions: const ['pdf']);
    if (file == null || !mounted) return;
    await _runTool(() async {
      final info = await widget.api.inspectPdf(file);
      final count = (info['page_count'] ?? 0) as int;
      if (!mounted) return;
      final ops = await Navigator.of(context).push<List<Map<String, int>>>(
        MaterialPageRoute(
          builder: (_) => OrganizePagesScreen(api: widget.api, file: file, pageCount: count),
        ),
      );
      if (ops == null || ops.isEmpty) return;
      final out = await widget.api.organizePages(file, ops);
      await _showResult(out, 'organized.pdf');
    });
  }

  Future<void> _nUpPdf() async {
    final file = await pickSingleFile(extensions: const ['pdf']);
    if (file == null || !mounted) return;
    final choice = await showDialog<int>(
      context: context,
      builder: (ctx) => SimpleDialog(
        title: const Text('Pages per Sheet (N-Up)'),
        children: [
          SimpleDialogOption(onPressed: () => Navigator.pop(ctx, 2), child: const Text('2 Pages per Sheet')),
          SimpleDialogOption(onPressed: () => Navigator.pop(ctx, 4), child: const Text('4 Pages per Sheet')),
        ],
      ),
    );
    if (choice == null) return;
    await _runTool(() async {
      final out = await widget.api.nUpPdf(file, pagesPerSheet: choice);
      await _showResult(out, '${choice}up.pdf');
    });
  }

  // ---- Edit & Sign ----

  Future<void> _signPdf() async {
    final file = await pickSingleFile(extensions: const ['pdf']);
    if (file == null || !mounted) return;

    final result = await showDialog<({Uint8List bytes, int page, double x, double y})>(
      context: context,
      builder: (_) => const _SignaturePadDialog(),
    );
    if (result == null) return;

    await _runTool(() async {
      final out = await widget.api.signPdf(
        file: file,
        signaturePng: result.bytes,
        pageNumber: result.page,
        xPercent: result.x,
        yPercent: result.y,
      );
      await _showResult(out, 'signed.pdf');
    });
  }

  Future<void> _fillForms() async {
    final file = await pickSingleFile(extensions: const ['pdf']);
    if (file == null || !mounted) return;

    await _runTool(() async {
      final fields = await widget.api.inspectFormFields(file);
      if (!mounted) return;
      if (fields.isEmpty) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('No fillable AcroForm fields found in this PDF.')),
        );
        return;
      }

      final controllers = <String, TextEditingController>{};
      for (final f in fields) {
        final name = f['name'] as String;
        controllers[name] = TextEditingController(text: (f['value'] ?? '').toString());
      }
      bool flatten = false;

      final ok = await showDialog<bool>(
        context: context,
        builder: (ctx) => StatefulBuilder(
          builder: (ctx, setS) => AlertDialog(
            title: Text('Fill PDF Form (${fields.length} fields)'),
            content: SizedBox(
              width: 400,
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    ...fields.map((f) {
                      final name = f['name'] as String;
                      return Padding(
                        padding: const EdgeInsets.only(bottom: 10),
                        child: TextField(
                          controller: controllers[name],
                          decoration: InputDecoration(
                            labelText: '$name (${f['type']}, p.${f['page']})',
                            border: const OutlineInputBorder(),
                          ),
                        ),
                      );
                    }),
                    CheckboxListTile(
                      value: flatten,
                      onChanged: (v) => setS(() => flatten = v ?? false),
                      title: const Text('Flatten form after filling'),
                      contentPadding: EdgeInsets.zero,
                    ),
                  ],
                ),
              ),
            ),
            actions: [
              TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
              FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Fill PDF')),
            ],
          ),
        ),
      );
      if (ok != true) return;

      final values = {for (final e in controllers.entries) e.key: e.value.text};
      final out = await widget.api.fillFormFields(file, values, flatten: flatten);
      await _showResult(out, 'filled_form.pdf');
    });
  }

  Future<void> _watermarkPdf() async {
    final file = await pickSingleFile(extensions: const ['pdf']);
    if (file == null || !mounted) return;
    final ctrl = TextEditingController(text: 'CONFIDENTIAL');
    double opacity = 0.25;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setS) => AlertDialog(
          title: const Text('Add Watermark'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(controller: ctrl, decoration: const InputDecoration(labelText: 'Watermark text')),
              const SizedBox(height: 12),
              Text('Opacity: ${(opacity * 100).round()}%'),
              Slider(value: opacity, min: 0.1, max: 0.9, onChanged: (v) => setS(() => opacity = v)),
            ],
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
            FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Apply')),
          ],
        ),
      ),
    );
    if (ok != true || ctrl.text.trim().isEmpty) return;
    await _runTool(() async {
      final out = await widget.api.addWatermark(file, text: ctrl.text.trim(), opacity: opacity);
      await _showResult(out, 'watermarked.pdf');
    });
  }

  Future<void> _pageNumbers() async {
    final file = await pickSingleFile(extensions: const ['pdf']);
    if (file == null || !mounted) return;
    String pos = 'bottom-center';
    final fmtCtrl = TextEditingController(text: 'Page {n} of {total}');
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setS) => AlertDialog(
          title: const Text('Add Page Numbers'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              DropdownButtonFormField<String>(
                value: pos,
                decoration: const InputDecoration(labelText: 'Position'),
                items: const [
                  DropdownMenuItem(value: 'bottom-center', child: Text('Bottom Center')),
                  DropdownMenuItem(value: 'bottom-right', child: Text('Bottom Right')),
                  DropdownMenuItem(value: 'bottom-left', child: Text('Bottom Left')),
                  DropdownMenuItem(value: 'top-center', child: Text('Top Center')),
                  DropdownMenuItem(value: 'top-right', child: Text('Top Right')),
                ],
                onChanged: (v) => setS(() => pos = v ?? 'bottom-center'),
              ),
              const SizedBox(height: 10),
              TextField(controller: fmtCtrl, decoration: const InputDecoration(labelText: 'Format')),
            ],
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
            FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Apply')),
          ],
        ),
      ),
    );
    if (ok != true) return;
    await _runTool(() async {
      final out = await widget.api.addPageNumbers(file, position: pos, formatStr: fmtCtrl.text);
      await _showResult(out, 'numbered.pdf');
    });
  }

  Future<void> _headerFooter() async {
    final file = await pickSingleFile(extensions: const ['pdf']);
    if (file == null || !mounted) return;
    final hCtrl = TextEditingController();
    final fCtrl = TextEditingController();
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Add Header & Footer'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(controller: hCtrl, decoration: const InputDecoration(labelText: 'Header text')),
            const SizedBox(height: 10),
            TextField(controller: fCtrl, decoration: const InputDecoration(labelText: 'Footer text')),
          ],
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Apply')),
        ],
      ),
    );
    if (ok != true) return;
    await _runTool(() async {
      final out = await widget.api.addHeaderFooter(file, header: hCtrl.text, footer: fCtrl.text);
      await _showResult(out, 'header_footer.pdf');
    });
  }

  Future<void> _cropPdf() async {
    final file = await pickSingleFile(extensions: const ['pdf']);
    if (file == null || !mounted) return;
    double top = 0.05, bottom = 0.05, left = 0.05, right = 0.05;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setS) => AlertDialog(
          title: const Text('Crop Page Margins (%)'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text('Top: ${(top * 100).round()}%'),
              Slider(value: top, min: 0, max: 0.4, onChanged: (v) => setS(() => top = v)),
              Text('Bottom: ${(bottom * 100).round()}%'),
              Slider(value: bottom, min: 0, max: 0.4, onChanged: (v) => setS(() => bottom = v)),
              Text('Left: ${(left * 100).round()}%'),
              Slider(value: left, min: 0, max: 0.4, onChanged: (v) => setS(() => left = v)),
              Text('Right: ${(right * 100).round()}%'),
              Slider(value: right, min: 0, max: 0.4, onChanged: (v) => setS(() => right = v)),
            ],
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
            FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Crop')),
          ],
        ),
      ),
    );
    if (ok != true) return;
    await _runTool(() async {
      final out = await widget.api.cropPdf(
        file,
        topPct: top,
        bottomPct: bottom,
        leftPct: left,
        rightPct: right,
      );
      await _showResult(out, 'cropped.pdf');
    });
  }

  Future<void> _resizePdf() async {
    final file = await pickSingleFile(extensions: const ['pdf']);
    if (file == null || !mounted) return;
    final size = await showDialog<String>(
      context: context,
      builder: (ctx) => SimpleDialog(
        title: const Text('Resize PDF Pages'),
        children: ['a4', 'letter', 'legal', 'a3']
            .map((s) => SimpleDialogOption(
                  onPressed: () => Navigator.pop(ctx, s),
                  child: Text(s.toUpperCase()),
                ))
            .toList(),
      ),
    );
    if (size == null) return;
    await _runTool(() async {
      final out = await widget.api.resizePdf(file, paperSize: size);
      await _showResult(out, 'resized_$size.pdf');
    });
  }

  Future<void> _compressPdf() async {
    final file = await pickSingleFile(extensions: const ['pdf']);
    if (file == null || !mounted) return;
    final level = await showDialog<String>(
      context: context,
      builder: (ctx) => SimpleDialog(
        title: const Text('Compression Level'),
        children: [
          SimpleDialogOption(onPressed: () => Navigator.pop(ctx, 'low'), child: const Text('Low (Lossless cleanup)')),
          SimpleDialogOption(onPressed: () => Navigator.pop(ctx, 'medium'), child: const Text('Medium (Balanced)')),
          SimpleDialogOption(onPressed: () => Navigator.pop(ctx, 'high'), child: const Text('High (Smallest size)')),
        ],
      ),
    );
    if (level == null) return;
    await _runTool(() async {
      final out = await widget.api.compressPdf(file, level: level);
      await _showResult(out, 'compressed.pdf');
    });
  }

  Future<void> _grayscaleOrDark({required bool invert}) async {
    final file = await pickSingleFile(extensions: const ['pdf']);
    if (file == null) return;
    await _runTool(() async {
      final out = await widget.api.grayscaleOrInvert(file, invert: invert);
      await _showResult(out, invert ? 'dark_mode.pdf' : 'grayscale.pdf');
    });
  }

  Future<void> _flattenOrRepair({required bool flatten}) async {
    final file = await pickSingleFile(extensions: const ['pdf']);
    if (file == null) return;
    await _runTool(() async {
      final out = flatten ? await widget.api.flattenPdf(file) : await widget.api.repairPdf(file);
      await _showResult(out, flatten ? 'flattened.pdf' : 'repaired.pdf');
    });
  }

  // ---- Security & Privacy ----

  Future<void> _protectOrUnlock({required bool protect}) async {
    final file = await pickSingleFile(extensions: const ['pdf']);
    if (file == null || !mounted) return;
    final ctrl = TextEditingController();
    final pw = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(protect ? 'Protect PDF (AES-256)' : 'Unlock PDF'),
        content: TextField(
          controller: ctrl,
          obscureText: true,
          decoration: const InputDecoration(labelText: 'Password'),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, ctrl.text),
            child: Text(protect ? 'Encrypt' : 'Unlock'),
          ),
        ],
      ),
    );
    if (pw == null || pw.isEmpty) return;
    await _runTool(() async {
      final out = protect ? await widget.api.protectPdf(file, pw) : await widget.api.unlockPdf(file, pw);
      await _showResult(out, protect ? 'protected.pdf' : 'unlocked.pdf');
    });
  }

  Future<void> _redactPdf() async {
    final file = await pickSingleFile(extensions: const ['pdf']);
    if (file == null || !mounted) return;
    final ctrl = TextEditingController();
    final terms = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Redact Sensitive Text'),
        content: TextField(
          controller: ctrl,
          decoration: const InputDecoration(
            labelText: 'Words/phrases (comma separated)',
            hintText: 'SSN, Confidential, 123-45-6789',
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(ctx, ctrl.text), child: const Text('Redact')),
        ],
      ),
    );
    if (terms == null || terms.trim().isEmpty) return;
    await _runTool(() async {
      final out = await widget.api.redactPdf(file, terms.trim());
      await _showResult(out, 'redacted.pdf');
    });
  }

  Future<void> _editMetadata() async {
    final file = await pickSingleFile(extensions: const ['pdf']);
    if (file == null || !mounted) return;
    await _runTool(() async {
      final info = await widget.api.inspectPdf(file);
      final meta = (info['metadata'] as Map<String, dynamic>?) ?? {};
      if (!mounted) return;

      final titleCtrl = TextEditingController(text: (meta['title'] ?? '').toString());
      final authorCtrl = TextEditingController(text: (meta['author'] ?? '').toString());
      final subjectCtrl = TextEditingController(text: (meta['subject'] ?? '').toString());
      bool strip = false;

      final ok = await showDialog<bool>(
        context: context,
        builder: (ctx) => StatefulBuilder(
          builder: (ctx, setS) => AlertDialog(
            title: const Text('Edit / Strip Metadata'),
            content: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                CheckboxListTile(
                  value: strip,
                  onChanged: (v) => setS(() => strip = v ?? false),
                  title: const Text('Strip all metadata (Privacy)'),
                  contentPadding: EdgeInsets.zero,
                ),
                if (!strip) ...[
                  TextField(controller: titleCtrl, decoration: const InputDecoration(labelText: 'Title')),
                  TextField(controller: authorCtrl, decoration: const InputDecoration(labelText: 'Author')),
                  TextField(controller: subjectCtrl, decoration: const InputDecoration(labelText: 'Subject')),
                ],
              ],
            ),
            actions: [
              TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
              FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Save')),
            ],
          ),
        ),
      );
      if (ok != true) return;
      final out = await widget.api.updateMetadata(
        file,
        strip: strip,
        metadata: {
          'title': titleCtrl.text,
          'author': authorCtrl.text,
          'subject': subjectCtrl.text,
        },
      );
      await _showResult(out, 'metadata_updated.pdf');
    });
  }

  // ---- Convert & Extract ----

  Future<void> _imagesToPdf() async {
    final images = await pickMultipleFiles(extensions: const ['png', 'jpg', 'jpeg', 'webp']);
    if (images.isEmpty) return;
    await _runTool(() async {
      final out = await widget.api.imagesToPdf(images);
      await _showResult(out, 'images.pdf');
    });
  }

  Future<void> _pdfToImages() async {
    final file = await pickSingleFile(extensions: const ['pdf']);
    if (file == null) return;
    await _runTool(() async {
      final zipBytes = await widget.api.pdfToImagesZip(file, dpi: 150);
      await Printing.sharePdf(bytes: zipBytes, filename: 'pages_images.zip');
    });
  }

  Future<void> _textMarkdownHtmlToPdf() async {
    final ctrl = TextEditingController();
    String mode = 'markdown';
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setS) => AlertDialog(
          title: const Text('Text / Markdown / HTML → PDF'),
          content: SizedBox(
            width: 420,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                SegmentedButton<String>(
                  segments: const [
                    ButtonSegment(value: 'markdown', label: Text('Markdown')),
                    ButtonSegment(value: 'html', label: Text('HTML')),
                    ButtonSegment(value: 'text', label: Text('Plain')),
                  ],
                  selected: {mode},
                  onSelectionChanged: (s) => setS(() => mode = s.first),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: ctrl,
                  maxLines: 8,
                  decoration: const InputDecoration(
                    hintText: '# Title\n\nWrite Markdown, HTML, or text...',
                    border: OutlineInputBorder(),
                  ),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
            FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Create PDF')),
          ],
        ),
      ),
    );
    if (ok != true || ctrl.text.trim().isEmpty) return;
    await _runTool(() async {
      final out = await widget.api.textToPdf(
        ctrl.text,
        isHtml: mode == 'html',
        isMarkdown: mode == 'markdown',
      );
      await _showResult(out, 'document.pdf');
    });
  }

  Future<void> _extractText() async {
    final file = await pickSingleFile(extensions: const ['pdf']);
    if (file == null || !mounted) return;
    final fmt = await showDialog<String>(
      context: context,
      builder: (ctx) => SimpleDialog(
        title: const Text('Export Format'),
        children: [
          SimpleDialogOption(onPressed: () => Navigator.pop(ctx, 'text'), child: const Text('Plain Text')),
          SimpleDialogOption(onPressed: () => Navigator.pop(ctx, 'markdown'), child: const Text('Markdown')),
          SimpleDialogOption(onPressed: () => Navigator.pop(ctx, 'html'), child: const Text('HTML')),
        ],
      ),
    );
    if (fmt == null) return;
    await _runTool(() async {
      final text = await widget.api.extractText(file, outputFormat: fmt);
      if (!mounted) return;
      await showDialog<void>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: Text('Extracted ($fmt) — ${file.name}'),
          content: SizedBox(
            width: 460,
            height: 360,
            child: SingleChildScrollView(
              child: SelectableText(text.isEmpty ? '(No embedded text found — try OCR)' : text),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () async {
                await Clipboard.setData(ClipboardData(text: text));
                if (ctx.mounted) Navigator.pop(ctx);
              },
              child: const Text('Copy All'),
            ),
            FilledButton(onPressed: () => Navigator.pop(ctx), child: const Text('Close')),
          ],
        ),
      );
    });
  }

  Future<void> _cameraScanToPdf() async {
    final picker = ImagePicker();
    final pages = <PickedFileBytes>[];

    while (true) {
      final photo = await picker.pickImage(source: ImageSource.camera, imageQuality: 85);
      if (photo == null) break;
      final bytes = await photo.readAsBytes();
      pages.add(PickedFileBytes(name: photo.name, bytes: bytes));
      if (!mounted) break;

      final addMore = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: Text('Scanned ${pages.length} page(s)'),
          content: const Text('Do you want to scan another page?'),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Finish & Create PDF')),
            FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Scan Next Page')),
          ],
        ),
      );
      if (addMore != true) break;
    }

    if (pages.isEmpty) return;
    await _runTool(() async {
      final out = await widget.api.imagesToPdf(pages);
      await _showResult(out, 'scanned_document.pdf');
    });
  }

  Future<void> _ocrPdf() async {
    final file = await pickSingleFile(extensions: const ['pdf']);
    if (file == null) return;

    final useLocalOcr = await OnDeviceOcrService.isEnabled();
    if (!useLocalOcr) {
      await _runTool(() async {
        final out = await widget.api.ocrPdf(file);
        await _showResult(out, 'ocr_${file.name}');
      });
      return;
    }

    await _runTool(() async {
      final info = await widget.api.inspectPdf(file);
      final count = (info['page_count'] ?? 1) as int;
      final buffer = StringBuffer();
      final limit = count > 15 ? 15 : count;
      for (int p = 1; p <= limit; p++) {
        final png = await widget.api.renderUploadedPage(file, p, zoom: 1.5);
        final pageText = await OnDeviceOcrService.recognizePngBytes(png);
        if (pageText.trim().isNotEmpty) {
          buffer.writeln('--- Page $p ---');
          buffer.writeln(pageText.trim());
          buffer.writeln();
        }
      }
      final resultText = buffer.toString().trim();
      if (!mounted) return;
      await showDialog<void>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: Text('On-Device OCR ($limit page${limit == 1 ? '' : 's'})'),
          content: SizedBox(
            width: 460,
            height: 360,
            child: SingleChildScrollView(
              child: SelectableText(resultText.isEmpty ? '(No text detected)' : resultText),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () async {
                await Clipboard.setData(ClipboardData(text: resultText));
                if (ctx.mounted) Navigator.pop(ctx);
              },
              child: const Text('Copy Text'),
            ),
            if (resultText.isNotEmpty)
              FilledButton.tonal(
                onPressed: () async {
                  Navigator.pop(ctx);
                  final pdfOut = await widget.api.textToPdf(resultText);
                  await _showResult(pdfOut, 'ocr_text_${file.name}');
                },
                child: const Text('Save as Text PDF'),
              ),
            FilledButton(onPressed: () => Navigator.pop(ctx), child: const Text('Close')),
          ],
        ),
      );
    });
  }

  Future<void> _officeToPdf() async {
    final file = await pickSingleFile(extensions: const ['docx', 'xlsx', 'pptx', 'odt']);
    if (file == null) return;
    await _runTool(() async {
      final out = await widget.api.officeToPdf(file);
      await _showResult(out, '${file.name}.pdf');
    });
  }

  // ---- Inspect & Compare ----

  Future<void> _comparePdfs() async {
    final files = await pickMultipleFiles(extensions: const ['pdf']);
    if (files.length < 2) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Select 2 PDF files to compare.')),
        );
      }
      return;
    }
    await _runTool(() async {
      final res = await widget.api.comparePdfs(files[0], files[1]);
      if (!mounted) return;
      await showDialog<void>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: Text('Compare: ${files[0].name} vs ${files[1].name}'),
          content: SizedBox(
            width: 480,
            height: 360,
            child: SingleChildScrollView(
              child: SelectableText(
                (res['diff_text'] ?? '').toString(),
                style: const TextStyle(fontFamily: 'monospace', fontSize: 12),
              ),
            ),
          ),
          actions: [
            FilledButton(onPressed: () => Navigator.pop(ctx), child: const Text('Close')),
          ],
        ),
      );
    });
  }

  Future<void> _inspectPdf() async {
    final file = await pickSingleFile(extensions: const ['pdf']);
    if (file == null) return;
    await _runTool(() async {
      final info = await widget.api.inspectPdf(file);
      final meta = (info['metadata'] as Map<String, dynamic>?) ?? {};
      final pages = (info['pages'] as List<dynamic>?) ?? [];
      if (!mounted) return;
      await showDialog<void>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: Text('Inspect — ${file.name}'),
          content: SizedBox(
            width: 420,
            height: 320,
            child: ListView(
              children: [
                Text('Pages: ${info['page_count']}'),
                Text('Size: ${((info['size_bytes'] as int) / 1024).toStringAsFixed(1)} KB'),
                Text('Encrypted: ${info['is_encrypted']}'),
                const Divider(),
                const Text('Metadata:', style: TextStyle(fontWeight: FontWeight.bold)),
                ...meta.entries.map((e) => Text('${e.key}: ${e.value}')),
                const Divider(),
                const Text('Page Dimensions (pt):', style: TextStyle(fontWeight: FontWeight.bold)),
                ...pages.take(20).map((p) => Text('Page ${p['page']}: ${p['width']} × ${p['height']} (rot ${p['rotation']}°)')),
              ],
            ),
          ),
          actions: [
            FilledButton(onPressed: () => Navigator.pop(ctx), child: const Text('Close')),
          ],
        ),
      );
    });
  }

  @override
  Widget build(BuildContext context) {
    final allTools = [
      _ToolSpec('Merge PDFs', 'Combine multiple PDFs', Icons.call_merge, 'Organize', _mergePdfs),
      _ToolSpec('Split / Extract', 'Extract page ranges', Icons.content_cut, 'Organize', () => _splitPdf()),
      _ToolSpec('Burst PDF → ZIP', 'Every page as a separate PDF', Icons.burst_mode_outlined, 'Organize', () => _splitPdf(burst: true)),
      _ToolSpec('Organize Pages', 'Visual thumbnails, reorder & rotate', Icons.grid_view_rounded, 'Organize', _organizePages),
      _ToolSpec('N-Up (2/4 per Sheet)', 'Combine pages onto one sheet', Icons.view_quilt_outlined, 'Organize', _nUpPdf),
      _ToolSpec('Sign PDF', 'Draw & place signature on any page', Icons.draw_outlined, 'Edit & Sign', _signPdf),
      _ToolSpec('Fill PDF Forms', 'Fill AcroForm fields & flatten', Icons.assignment_outlined, 'Edit & Sign', _fillForms),
      _ToolSpec('Watermark', 'Stamp text with custom opacity', Icons.branding_watermark_outlined, 'Edit & Sign', _watermarkPdf),
      _ToolSpec('Page Numbers', 'Add customizable page numbers', Icons.format_list_numbered, 'Edit & Sign', _pageNumbers),
      _ToolSpec('Header & Footer', 'Stamp header/footer on all pages', Icons.vertical_align_center, 'Edit & Sign', _headerFooter),
      _ToolSpec('Crop Pages', 'Trim page margins (%)', Icons.crop, 'Edit & Sign', _cropPdf),
      _ToolSpec('Resize Pages', 'Scale to A4, Letter, Legal, A3', Icons.aspect_ratio, 'Edit & Sign', _resizePdf),
      _ToolSpec('Compress PDF', 'Low / Medium / High optimization', Icons.compress, 'Edit & Sign', _compressPdf),
      _ToolSpec('Grayscale PDF', 'Convert pages to grayscale', Icons.filter_b_and_w, 'Edit & Sign', () => _grayscaleOrDark(invert: false)),
      _ToolSpec('Dark Mode PDF', 'Invert colors for night reading', Icons.dark_mode_outlined, 'Edit & Sign', () => _grayscaleOrDark(invert: true)),
      _ToolSpec('Flatten PDF', 'Bake annotations & forms', Icons.layers_clear_outlined, 'Edit & Sign', () => _flattenOrRepair(flatten: true)),
      _ToolSpec('Repair / Clean PDF', 'Rebuild cross-ref & clean streams', Icons.build_circle_outlined, 'Edit & Sign', () => _flattenOrRepair(flatten: false)),
      _ToolSpec('Protect PDF', 'AES-256 password encryption', Icons.lock_outline, 'Security', () => _protectOrUnlock(protect: true)),
      _ToolSpec('Unlock PDF', 'Remove password protection', Icons.lock_open_outlined, 'Security', () => _protectOrUnlock(protect: false)),
      _ToolSpec('Redact Text', 'Black out sensitive words permanently', Icons.visibility_off_outlined, 'Security', _redactPdf),
      _ToolSpec('Edit / Strip Metadata', 'Modify or wipe PDF metadata', Icons.privacy_tip_outlined, 'Security', _editMetadata),
      _ToolSpec('Camera Scan → PDF', 'Snap paper pages into a PDF', Icons.camera_alt_outlined, 'Convert', _cameraScanToPdf),
      _ToolSpec('Images → PDF', 'Convert PNG/JPG/WebP to PDF', Icons.image_outlined, 'Convert', _imagesToPdf),
      _ToolSpec('PDF → Images (ZIP)', 'Export all pages as PNGs', Icons.photo_library_outlined, 'Convert', _pdfToImages),
      _ToolSpec('Markdown/HTML → PDF', 'Render Markdown, HTML, or text', Icons.code, 'Convert', _textMarkdownHtmlToPdf),
      _ToolSpec('Extract Text / MD', 'Export text, Markdown, or HTML', Icons.subject_rounded, 'Convert', _extractText),
      _ToolSpec('OCR PDF', 'On-device ML Kit / local OCR', Icons.document_scanner_outlined, 'Convert', _ocrPdf),
      _ToolSpec('Office → PDF', 'DOCX/XLSX/PPTX (local)', Icons.description_outlined, 'Convert', _officeToPdf),
      _ToolSpec('Compare 2 PDFs', 'Text diff between two PDFs', Icons.compare_arrows, 'Inspect', _comparePdfs),
      _ToolSpec('Inspect Structure', 'Page sizes, rotation & metadata', Icons.info_outline, 'Inspect', _inspectPdf),
    ];

    final categories = ['All', 'Organize', 'Edit & Sign', 'Security', 'Convert', 'Inspect'];
    final filtered = allTools.where((t) {
      final matchesCat = _category == 'All' || t.category == _category;
      final q = _query.trim().toLowerCase();
      final matchesQuery = q.isEmpty || t.title.toLowerCase().contains(q) || t.subtitle.toLowerCase().contains(q);
      return matchesCat && matchesQuery;
    }).toList();

    return Scaffold(
      appBar: AppBar(title: Text('PDF Studio (${allTools.length} Tools)')),
      body: Stack(
        children: [
          Column(
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 4),
                child: TextField(
                  onChanged: (v) => setState(() => _query = v),
                  decoration: InputDecoration(
                    hintText: 'Filter tools (merge, sign, redact, ocr...)',
                    prefixIcon: const Icon(Icons.search),
                    border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
                    isDense: true,
                  ),
                ),
              ),
              SizedBox(
                height: 44,
                child: ListView(
                  scrollDirection: Axis.horizontal,
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  children: categories
                      .map((c) => Padding(
                            padding: const EdgeInsets.only(right: 6),
                            child: ChoiceChip(
                              label: Text(c),
                              selected: _category == c,
                              onSelected: (_) => setState(() => _category = c),
                            ),
                          ))
                      .toList(),
                ),
              ),
              Expanded(
                child: GridView.builder(
                  padding: const EdgeInsets.all(16),
                  gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
                    maxCrossAxisExtent: 210,
                    mainAxisSpacing: 12,
                    crossAxisSpacing: 12,
                    childAspectRatio: 1.12,
                  ),
                  itemCount: filtered.length,
                  itemBuilder: (ctx, i) {
                    final t = filtered[i];
                    return Card(
                      clipBehavior: Clip.antiAlias,
                      child: InkWell(
                        onTap: _busy ? null : t.onTap,
                        child: Padding(
                          padding: const EdgeInsets.all(14),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: [
                              Icon(t.icon, size: 26, color: Theme.of(ctx).colorScheme.primary),
                              const SizedBox(height: 10),
                              Text(t.title, style: Theme.of(ctx).textTheme.titleSmall, maxLines: 1, overflow: TextOverflow.ellipsis),
                              const SizedBox(height: 4),
                              Text(
                                t.subtitle,
                                style: Theme.of(ctx).textTheme.bodySmall,
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                              ),
                            ],
                          ),
                        ),
                      ),
                    );
                  },
                ),
              ),
            ],
          ),
          if (_busy)
            Container(
              color: Colors.black26,
              child: const Center(child: CircularProgressIndicator()),
            ),
        ],
      ),
    );
  }
}

class _ToolSpec {
  final String title;
  final String subtitle;
  final IconData icon;
  final String category;
  final VoidCallback onTap;

  _ToolSpec(this.title, this.subtitle, this.icon, this.category, this.onTap);
}

class _SignaturePadDialog extends StatefulWidget {
  const _SignaturePadDialog();

  @override
  State<_SignaturePadDialog> createState() => _SignaturePadDialogState();
}

class _SignaturePadDialogState extends State<_SignaturePadDialog> {
  final SignatureController _controller = SignatureController(
    penStrokeWidth: 3,
    penColor: Colors.indigo.shade900,
    exportBackgroundColor: Colors.transparent,
  );
  final TextEditingController _pageCtrl = TextEditingController(text: '1');
  String _corner = 'bottom-right';

  @override
  void dispose() {
    _controller.dispose();
    _pageCtrl.dispose();
    super.dispose();
  }

  (double, double) _coordsForCorner(String c) {
    switch (c) {
      case 'bottom-left':
        return (0.08, 0.80);
      case 'center':
        return (0.36, 0.45);
      case 'top-right':
        return (0.62, 0.08);
      default:
        return (0.62, 0.80);
    }
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('Draw & Place Signature'),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            SizedBox(
              width: 340,
              height: 160,
              child: DecoratedBox(
                decoration: BoxDecoration(
                  border: Border.all(color: Theme.of(context).colorScheme.outline),
                  borderRadius: BorderRadius.circular(12),
                  color: Colors.white,
                ),
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(12),
                  child: Signature(controller: _controller, backgroundColor: Colors.white),
                ),
              ),
            ),
            const SizedBox(height: 12),
            Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: _pageCtrl,
                    keyboardType: TextInputType.number,
                    decoration: const InputDecoration(labelText: 'Page #', isDense: true),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  flex: 2,
                  child: DropdownButtonFormField<String>(
                    value: _corner,
                    isDense: true,
                    decoration: const InputDecoration(labelText: 'Placement'),
                    items: const [
                      DropdownMenuItem(value: 'bottom-right', child: Text('Bottom Right')),
                      DropdownMenuItem(value: 'bottom-left', child: Text('Bottom Left')),
                      DropdownMenuItem(value: 'center', child: Text('Center')),
                      DropdownMenuItem(value: 'top-right', child: Text('Top Right')),
                    ],
                    onChanged: (v) => setState(() => _corner = v ?? 'bottom-right'),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
      actions: [
        TextButton(onPressed: _controller.clear, child: const Text('Clear')),
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
        FilledButton(
          onPressed: () async {
            if (_controller.isEmpty) return;
            final bytes = await _controller.toPngBytes();
            if (context.mounted && bytes != null) {
              final (x, y) = _coordsForCorner(_corner);
              final page = int.tryParse(_pageCtrl.text.trim()) ?? 1;
              Navigator.pop(context, (bytes: bytes, page: page < 1 ? 1 : page, x: x, y: y));
            }
          },
          child: const Text('Apply'),
        ),
      ],
    );
  }
}
