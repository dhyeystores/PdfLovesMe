import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:signature/signature.dart';

import '../services/backend_api.dart';
import '../utils/file_helpers.dart';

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
      if (mounted) {
        await showPdfResultSheet(
          context,
          pdfBytes: out,
          filename: 'merged.pdf',
          api: widget.api,
          onSavedToLibrary: widget.onLibraryChanged,
        );
      }
    });
  }

  Future<void> _splitPdf() async {
    final file = await pickSingleFile(extensions: const ['pdf']);
    if (file == null || !mounted) return;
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
      if (mounted) {
        await showPdfResultSheet(
          context,
          pdfBytes: out,
          filename: 'extracted.pdf',
          api: widget.api,
          onSavedToLibrary: widget.onLibraryChanged,
        );
      }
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
          builder: (_) => _OrganizePagesScreen(
            api: widget.api,
            file: file,
            pageCount: count,
          ),
        ),
      );
      if (ops == null || ops.isEmpty) return;

      final out = await widget.api.organizePages(file, ops);
      if (mounted) {
        await showPdfResultSheet(
          context,
          pdfBytes: out,
          filename: 'organized.pdf',
          api: widget.api,
          onSavedToLibrary: widget.onLibraryChanged,
        );
      }
    });
  }

  Future<void> _compressPdf() async {
    final file = await pickSingleFile(extensions: const ['pdf']);
    if (file == null || !mounted) return;
    await _runTool(() async {
      final out = await widget.api.compressPdf(file, level: 'medium');
      if (mounted) {
        await showPdfResultSheet(
          context,
          pdfBytes: out,
          filename: 'compressed.pdf',
          api: widget.api,
          onSavedToLibrary: widget.onLibraryChanged,
        );
      }
    });
  }

  Future<void> _protectOrUnlock({required bool protect}) async {
    final file = await pickSingleFile(extensions: const ['pdf']);
    if (file == null || !mounted) return;
    final ctrl = TextEditingController();
    final pw = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(protect ? 'Protect PDF with Password' : 'Unlock PDF'),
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
      final out = protect
          ? await widget.api.protectPdf(file, pw)
          : await widget.api.unlockPdf(file, pw);
      if (mounted) {
        await showPdfResultSheet(
          context,
          pdfBytes: out,
          filename: protect ? 'protected.pdf' : 'unlocked.pdf',
          api: widget.api,
          onSavedToLibrary: widget.onLibraryChanged,
        );
      }
    });
  }

  Future<void> _watermarkPdf() async {
    final file = await pickSingleFile(extensions: const ['pdf']);
    if (file == null || !mounted) return;
    final ctrl = TextEditingController(text: 'CONFIDENTIAL');
    final text = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Add Watermark'),
        content: TextField(
          controller: ctrl,
          decoration: const InputDecoration(labelText: 'Watermark text'),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(ctx, ctrl.text), child: const Text('Apply')),
        ],
      ),
    );
    if (text == null || text.trim().isEmpty) return;

    await _runTool(() async {
      final out = await widget.api.addWatermark(file, text: text.trim());
      if (mounted) {
        await showPdfResultSheet(
          context,
          pdfBytes: out,
          filename: 'watermarked.pdf',
          api: widget.api,
          onSavedToLibrary: widget.onLibraryChanged,
        );
      }
    });
  }

  Future<void> _signPdf() async {
    final file = await pickSingleFile(extensions: const ['pdf']);
    if (file == null || !mounted) return;

    final sigBytes = await showDialog<Uint8List>(
      context: context,
      builder: (_) => const _SignaturePadDialog(),
    );
    if (sigBytes == null) return;

    await _runTool(() async {
      final out = await widget.api.signPdf(file: file, signaturePng: sigBytes);
      if (mounted) {
        await showPdfResultSheet(
          context,
          pdfBytes: out,
          filename: 'signed.pdf',
          api: widget.api,
          onSavedToLibrary: widget.onLibraryChanged,
        );
      }
    });
  }

  Future<void> _imagesToPdf() async {
    final images = await pickMultipleFiles(extensions: const ['png', 'jpg', 'jpeg', 'webp']);
    if (images.isEmpty) return;
    await _runTool(() async {
      final out = await widget.api.imagesToPdf(images);
      if (mounted) {
        await showPdfResultSheet(
          context,
          pdfBytes: out,
          filename: 'images.pdf',
          api: widget.api,
          onSavedToLibrary: widget.onLibraryChanged,
        );
      }
    });
  }

  Future<void> _textToPdf() async {
    final ctrl = TextEditingController();
    final content = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Text / Note to PDF'),
        content: SizedBox(
          width: 400,
          child: TextField(
            controller: ctrl,
            maxLines: 8,
            decoration: const InputDecoration(
              hintText: 'Write or paste text here...',
              border: OutlineInputBorder(),
            ),
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(ctx, ctrl.text), child: const Text('Create PDF')),
        ],
      ),
    );
    if (content == null || content.trim().isEmpty) return;

    await _runTool(() async {
      final out = await widget.api.textToPdf(content);
      if (mounted) {
        await showPdfResultSheet(
          context,
          pdfBytes: out,
          filename: 'note.pdf',
          api: widget.api,
          onSavedToLibrary: widget.onLibraryChanged,
        );
      }
    });
  }

  Future<void> _extractText() async {
    final file = await pickSingleFile(extensions: const ['pdf']);
    if (file == null) return;
    await _runTool(() async {
      final text = await widget.api.extractText(file);
      if (!mounted) return;
      await showDialog<void>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: Text('Extracted Text — ${file.name}'),
          content: SizedBox(
            width: 460,
            height: 360,
            child: SingleChildScrollView(
              child: SelectableText(text.isEmpty ? '(No embedded text found — try OCR)' : text),
            ),
          ),
          actions: [
            FilledButton(onPressed: () => Navigator.pop(ctx), child: const Text('Close')),
          ],
        ),
      );
    });
  }

  Future<void> _ocrPdf() async {
    final file = await pickSingleFile(extensions: const ['pdf']);
    if (file == null) return;
    await _runTool(() async {
      final out = await widget.api.ocrPdf(file);
      if (mounted) {
        await showPdfResultSheet(
          context,
          pdfBytes: out,
          filename: 'ocr_${file.name}',
          api: widget.api,
          onSavedToLibrary: widget.onLibraryChanged,
        );
      }
    });
  }

  Future<void> _officeToPdf() async {
    final file = await pickSingleFile(extensions: const ['docx', 'xlsx', 'pptx', 'odt']);
    if (file == null) return;
    await _runTool(() async {
      final out = await widget.api.officeToPdf(file);
      if (mounted) {
        await showPdfResultSheet(
          context,
          pdfBytes: out,
          filename: '${file.name}.pdf',
          api: widget.api,
          onSavedToLibrary: widget.onLibraryChanged,
        );
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final tools = [
      _ToolSpec('Merge PDFs', 'Combine multiple PDFs', Icons.call_merge, _mergePdfs),
      _ToolSpec('Split / Extract', 'Extract page ranges', Icons.content_cut, _splitPdf),
      _ToolSpec('Organize Pages', 'Reorder, rotate & delete', Icons.grid_view_rounded, _organizePages),
      _ToolSpec('Compress PDF', 'Reduce file size locally', Icons.compress, _compressPdf),
      _ToolSpec('Sign PDF', 'Draw & place signature', Icons.draw_outlined, _signPdf),
      _ToolSpec('Watermark', 'Stamp text across pages', Icons.branding_watermark_outlined, _watermarkPdf),
      _ToolSpec('Protect PDF', 'AES-256 encryption', Icons.lock_outline, () => _protectOrUnlock(protect: true)),
      _ToolSpec('Unlock PDF', 'Remove password', Icons.lock_open_outlined, () => _protectOrUnlock(protect: false)),
      _ToolSpec('Images → PDF', 'Convert PNG/JPG to PDF', Icons.image_outlined, _imagesToPdf),
      _ToolSpec('Text → PDF', 'Create PDF from text', Icons.text_snippet_outlined, _textToPdf),
      _ToolSpec('Extract Text', 'Copy text from PDF', Icons.subject_rounded, _extractText),
      _ToolSpec('OCR PDF', 'Make scans searchable', Icons.document_scanner_outlined, _ocrPdf),
      _ToolSpec('Office → PDF', 'DOCX/XLSX/PPTX via LibreOffice', Icons.description_outlined, _officeToPdf),
    ];

    return Scaffold(
      appBar: AppBar(title: const Text('PDF Studio (Local)')),
      body: Stack(
        children: [
          GridView.builder(
            padding: const EdgeInsets.all(16),
            gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
              maxCrossAxisExtent: 220,
              mainAxisSpacing: 12,
              crossAxisSpacing: 12,
              childAspectRatio: 1.15,
            ),
            itemCount: tools.length,
            itemBuilder: (ctx, i) {
              final t = tools[i];
              return Card(
                clipBehavior: Clip.antiAlias,
                child: InkWell(
                  onTap: _busy ? null : t.onTap,
                  child: Padding(
                    padding: const EdgeInsets.all(16),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Icon(t.icon, size: 28, color: Theme.of(ctx).colorScheme.primary),
                        const SizedBox(height: 12),
                        Text(t.title, style: Theme.of(ctx).textTheme.titleSmall),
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
  final VoidCallback onTap;

  _ToolSpec(this.title, this.subtitle, this.icon, this.onTap);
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

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('Draw Your Signature'),
      content: SizedBox(
        width: 360,
        height: 180,
        child: DecoratedBox(
          decoration: BoxDecoration(
            border: Border.all(color: Theme.of(context).colorScheme.outline),
            borderRadius: BorderRadius.circular(12),
            color: Colors.white,
          ),
          child: ClipRRect(
            borderRadius: BorderRadius.circular(12),
            child: Signature(
              controller: _controller,
              backgroundColor: Colors.white,
            ),
          ),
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
              Navigator.pop(context, bytes);
            }
          },
          child: const Text('Apply Signature'),
        ),
      ],
    );
  }
}

class _PageOp {
  final int page;
  int rotate;
  _PageOp({required this.page, this.rotate = 0});
}

class _OrganizePagesScreen extends StatefulWidget {
  final BackendApi api;
  final PickedFileBytes file;
  final int pageCount;

  const _OrganizePagesScreen({
    required this.api,
    required this.file,
    required this.pageCount,
  });

  @override
  State<_OrganizePagesScreen> createState() => _OrganizePagesScreenState();
}

class _OrganizePagesScreenState extends State<_OrganizePagesScreen> {
  late List<_PageOp> _ops;

  @override
  void initState() {
    super.initState();
    _ops = List.generate(widget.pageCount, (i) => _PageOp(page: i + 1));
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Text('Organize Pages (${_ops.length})'),
        actions: [
          FilledButton(
            onPressed: _ops.isEmpty
                ? null
                : () {
                    Navigator.pop(
                      context,
                      _ops.map((o) => {'page': o.page, 'rotate': o.rotate}).toList(),
                    );
                  },
            child: const Text('Apply'),
          ),
          const SizedBox(width: 12),
        ],
      ),
      body: ReorderableListView.builder(
        padding: const EdgeInsets.all(16),
        itemCount: _ops.length,
        onReorder: (oldIndex, newIndex) {
          setState(() {
            if (newIndex > oldIndex) newIndex -= 1;
            final item = _ops.removeAt(oldIndex);
            _ops.insert(newIndex, item);
          });
        },
        itemBuilder: (ctx, index) {
          final op = _ops[index];
          return Card(
            key: ValueKey('${op.page}_$index'),
            child: ListTile(
              leading: const Icon(Icons.drag_handle),
              title: Text('Original Page ${op.page}'),
              subtitle: Text('Rotation: ${op.rotate}°'),
              trailing: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  IconButton(
                    tooltip: 'Rotate 90°',
                    icon: const Icon(Icons.rotate_right),
                    onPressed: () {
                      setState(() => op.rotate = (op.rotate + 90) % 360);
                    },
                  ),
                  IconButton(
                    tooltip: 'Remove page',
                    icon: const Icon(Icons.delete_outline),
                    onPressed: () {
                      setState(() => _ops.removeAt(index));
                    },
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }
}
