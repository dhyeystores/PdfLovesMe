import 'dart:typed_data';

import 'package:flutter/material.dart';

import '../services/backend_api.dart';
import '../utils/file_helpers.dart';

class _MergeItem {
  final PickedFileBytes file;
  Uint8List? thumb;
  int? pageCount;

  _MergeItem({required this.file});
}

class MergePdfsScreen extends StatefulWidget {
  final BackendApi api;
  final List<PickedFileBytes> initialFiles;
  final VoidCallback onLibraryChanged;

  const MergePdfsScreen({
    super.key,
    required this.api,
    required this.initialFiles,
    required this.onLibraryChanged,
  });

  @override
  State<MergePdfsScreen> createState() => _MergePdfsScreenState();
}

class _MergePdfsScreenState extends State<MergePdfsScreen> {
  late List<_MergeItem> _items;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _items = widget.initialFiles.map((f) => _MergeItem(file: f)).toList();
    for (final item in _items) {
      _loadMeta(item);
    }
  }

  Future<void> _loadMeta(_MergeItem item) async {
    try {
      final info = await widget.api.inspectPdf(item.file);
      final thumb = await widget.api.renderUploadedPage(item.file, 1, zoom: 0.45);
      if (!mounted) return;
      setState(() {
        item.pageCount = info['page_count'] as int?;
        item.thumb = thumb;
      });
    } catch (_) {}
  }

  Future<void> _addPdfs() async {
    final picked = await pickMultipleFiles(extensions: const ['pdf']);
    if (picked.isEmpty) return;
    final added = picked.map((f) => _MergeItem(file: f)).toList();
    setState(() => _items.addAll(added));
    for (final item in added) {
      _loadMeta(item);
    }
  }

  void _move(int from, int to) {
    if (to < 0 || to >= _items.length) return;
    setState(() {
      final item = _items.removeAt(from);
      _items.insert(to, item);
    });
  }

  Future<void> _merge() async {
    if (_items.length < 2) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Add at least 2 PDFs to merge.')),
      );
      return;
    }
    setState(() => _busy = true);
    try {
      final out = await widget.api.mergePdfs(_items.map((e) => e.file).toList());
      if (!mounted) return;
      await showPdfResultSheet(
        context,
        pdfBytes: out,
        filename: 'merged.pdf',
        api: widget.api,
        onSavedToLibrary: widget.onLibraryChanged,
      );
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Merge failed: $e')));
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
        title: Text('Merge PDFs (${_items.length})'),
        actions: [
          IconButton(
            tooltip: 'Reverse Order',
            icon: const Icon(Icons.swap_vert),
            onPressed: () => setState(() => _items = _items.reversed.toList()),
          ),
        ],
      ),
      body: Stack(
        children: [
          GridView.builder(
            padding: const EdgeInsets.fromLTRB(12, 12, 12, 88),
            gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
              maxCrossAxisExtent: 200,
              mainAxisSpacing: 12,
              crossAxisSpacing: 12,
              childAspectRatio: 0.66,
            ),
            itemCount: _items.length + 1,
            itemBuilder: (ctx, index) {
              if (index == _items.length) {
                return Card(
                  color: cs.surfaceContainerHighest,
                  child: InkWell(
                    onTap: _addPdfs,
                    child: const Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Icon(Icons.add, size: 36),
                        SizedBox(height: 8),
                        Text('Add PDFs'),
                      ],
                    ),
                  ),
                );
              }
              final item = _items[index];
              return Card(
                clipBehavior: Clip.antiAlias,
                child: Column(
                  children: [
                    Expanded(
                      child: Stack(
                        fit: StackFit.expand,
                        children: [
                          Container(
                            color: cs.surfaceContainerHighest,
                            padding: const EdgeInsets.all(6),
                            child: item.thumb != null
                                ? Image.memory(item.thumb!, fit: BoxFit.contain)
                                : const Center(child: Icon(Icons.picture_as_pdf, size: 40)),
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
                                '#${index + 1}${item.pageCount != null ? ' • ${item.pageCount}p' : ''}',
                                style: const TextStyle(color: Colors.white, fontSize: 11),
                              ),
                            ),
                          ),
                          Positioned(
                            top: 4,
                            right: 4,
                            child: IconButton.filledTonal(
                              visualDensity: VisualDensity.compact,
                              style: IconButton.styleFrom(
                                backgroundColor: cs.errorContainer.withValues(alpha: 0.9),
                                padding: const EdgeInsets.all(4),
                                minimumSize: const Size(28, 28),
                              ),
                              icon: Icon(Icons.close, size: 16, color: cs.onErrorContainer),
                              onPressed: () => setState(() => _items.removeAt(index)),
                            ),
                          ),
                          Positioned(
                            left: 0,
                            right: 0,
                            bottom: 0,
                            child: Container(
                              color: Colors.black54,
                              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 3),
                              child: Text(
                                item.file.name,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(color: Colors.white, fontSize: 11),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                      children: [
                        IconButton(
                          visualDensity: VisualDensity.compact,
                          iconSize: 18,
                          onPressed: index > 0 ? () => _move(index, index - 1) : null,
                          icon: const Icon(Icons.chevron_left),
                        ),
                        IconButton(
                          visualDensity: VisualDensity.compact,
                          iconSize: 18,
                          onPressed: index < _items.length - 1 ? () => _move(index, index + 1) : null,
                          icon: const Icon(Icons.chevron_right),
                        ),
                      ],
                    ),
                  ],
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
          child: Row(
            children: [
              IconButton.filledTonal(onPressed: _addPdfs, icon: const Icon(Icons.add)),
              const SizedBox(width: 12),
              Expanded(
                child: FilledButton(
                  onPressed: _items.length < 2 || _busy ? null : _merge,
                  child: Text('Merge ${_items.length} PDFs'),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
