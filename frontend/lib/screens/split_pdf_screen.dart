import 'dart:typed_data';

import 'package:flutter/material.dart';

import '../services/backend_api.dart';
import '../utils/file_helpers.dart';

class SplitPdfScreen extends StatefulWidget {
  final BackendApi api;
  final PickedFileBytes file;
  final int pageCount;
  final VoidCallback onLibraryChanged;

  const SplitPdfScreen({
    super.key,
    required this.api,
    required this.file,
    required this.pageCount,
    required this.onLibraryChanged,
  });

  @override
  State<SplitPdfScreen> createState() => _SplitPdfScreenState();
}

class _SplitPdfScreenState extends State<SplitPdfScreen> {
  final Set<int> _selected = {};
  final Map<int, Uint8List> _thumbs = {};
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    for (int i = 1; i <= widget.pageCount; i++) {
      _selected.add(i);
    }
    _loadThumbnails();
  }

  Future<void> _loadThumbnails() async {
    for (int p = 1; p <= widget.pageCount; p++) {
      if (!mounted) return;
      try {
        final png = await widget.api.renderUploadedPage(widget.file, p, zoom: 0.4);
        if (!mounted) return;
        setState(() => _thumbs[p] = png);
      } catch (_) {}
    }
  }

  Future<void> _extractSelected() async {
    if (_selected.isEmpty) return;
    setState(() => _busy = true);
    try {
      final sorted = _selected.toList()..sort();
      final range = sorted.join(',');
      final out = await widget.api.splitPdf(widget.file, pageRanges: range);
      if (!mounted) return;
      await showPdfResultSheet(
        context,
        pdfBytes: out,
        filename: 'extracted_${widget.file.name}',
        api: widget.api,
        onSavedToLibrary: widget.onLibraryChanged,
      );
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Split failed: $e')));
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Scaffold(
      appBar: AppBar(
        title: Text('Split / Extract (${_selected.length}/${widget.pageCount})'),
        actions: [
          TextButton(
            onPressed: () {
              setState(() {
                if (_selected.length == widget.pageCount) {
                  _selected.clear();
                } else {
                  _selected.addAll(List.generate(widget.pageCount, (i) => i + 1));
                }
              });
            },
            child: Text(_selected.length == widget.pageCount ? 'Clear' : 'All'),
          ),
        ],
      ),
      body: Stack(
        children: [
          GridView.builder(
            padding: const EdgeInsets.fromLTRB(12, 12, 12, 88),
            gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
              maxCrossAxisExtent: 185,
              mainAxisSpacing: 12,
              crossAxisSpacing: 12,
              childAspectRatio: 0.72,
            ),
            itemCount: widget.pageCount,
            itemBuilder: (ctx, i) {
              final page = i + 1;
              final isSel = _selected.contains(page);
              final thumb = _thumbs[page];
              return Card(
                clipBehavior: Clip.antiAlias,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(12),
                  side: BorderSide(
                    color: isSel ? cs.primary : Colors.transparent,
                    width: isSel ? 2.5 : 0,
                  ),
                ),
                child: InkWell(
                  onTap: () {
                    setState(() {
                      if (isSel) {
                        _selected.remove(page);
                      } else {
                        _selected.add(page);
                      }
                    });
                  },
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      Container(
                        color: cs.surfaceContainerHighest,
                        padding: const EdgeInsets.all(6),
                        child: thumb != null
                            ? Image.memory(thumb, fit: BoxFit.contain)
                            : const Center(child: CircularProgressIndicator(strokeWidth: 2)),
                      ),
                      Positioned(
                        top: 6,
                        left: 6,
                        child: Container(
                          padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
                          decoration: BoxDecoration(
                            color: Colors.black87,
                            borderRadius: BorderRadius.circular(8),
                          ),
                          child: Text(
                            'Page $page',
                            style: const TextStyle(color: Colors.white, fontSize: 11),
                          ),
                        ),
                      ),
                      Positioned(
                        top: 6,
                        right: 6,
                        child: Icon(
                          isSel ? Icons.check_circle : Icons.radio_button_unchecked,
                          color: isSel ? cs.primary : Colors.grey,
                        ),
                      ),
                    ],
                  ),
                ),
              );
            },
          ),
          if (_busy)
            Container(
              color: Colors.black38,
              child: const Center(child: CircularProgressIndicator()),
            ),
        ],
      ),
      bottomNavigationBar: SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
          child: FilledButton(
            onPressed: _selected.isEmpty || _busy ? null : _extractSelected,
            child: Text('Extract ${_selected.length} Page(s)'),
          ),
        ),
      ),
    );
  }
}
