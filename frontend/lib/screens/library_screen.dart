import 'package:flutter/material.dart';
import 'package:printing/printing.dart';

import '../services/backend_api.dart';
import '../utils/file_helpers.dart';

class LibraryScreen extends StatefulWidget {
  final BackendApi api;

  const LibraryScreen({super.key, required this.api});

  @override
  State<LibraryScreen> createState() => LibraryScreenState();
}

class LibraryScreenState extends State<LibraryScreen> {
  final TextEditingController _searchCtrl = TextEditingController();
  bool _loading = true;
  String _dbMode = 'local_json';
  String? _error;
  List<PdfDocumentItem> _docs = const [];

  @override
  void initState() {
    super.initState();
    refresh();
  }

  @override
  void dispose() {
    _searchCtrl.dispose();
    super.dispose();
  }

  Future<void> refresh() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final res = await widget.api.listDocuments(search: _searchCtrl.text);
      if (!mounted) return;
      setState(() {
        _dbMode = res.dbMode;
        _docs = res.documents;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() => _error = e.toString());
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _importPdf() async {
    final picked = await pickSingleFile(extensions: const ['pdf']);
    if (picked == null || !mounted) return;

    final titleCtrl = TextEditingController(text: picked.name.replaceAll('.pdf', ''));
    final tagsCtrl = TextEditingController();

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Add PDF to Local Library'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              controller: titleCtrl,
              decoration: const InputDecoration(labelText: 'Title'),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: tagsCtrl,
              decoration: const InputDecoration(
                labelText: 'Tags (comma separated)',
                hintText: 'invoice, 2026, personal',
              ),
            ),
          ],
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Save Locally')),
        ],
      ),
    );

    if (confirmed != true) return;
    try {
      await widget.api.saveDocument(
        file: picked,
        title: titleCtrl.text,
        tags: tagsCtrl.text,
      );
      await refresh();
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Import failed: $e')));
      }
    }
  }

  Future<void> _uploadToCloud(PdfDocumentItem doc) async {
    try {
      final updated = await widget.api.uploadDocumentToCloud(doc.id);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            updated.cloudUrl != null
                ? 'Uploaded to cloud: ${updated.cloudUrl}'
                : 'Uploaded to cloud!',
          ),
        ),
      );
      await refresh();
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Cloud upload failed: $e')),
        );
      }
    }
  }

  void _openViewer(PdfDocumentItem doc) {
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => _DocumentViewerPage(api: widget.api, doc: doc),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Scaffold(
      appBar: AppBar(
        title: const Text('MyPDF Library'),
        actions: [
          Padding(
            padding: const EdgeInsets.only(right: 8),
            child: Chip(
              avatar: Icon(
                _dbMode == 'mongodb_atlas' ? Icons.cloud_done_outlined : Icons.storage_outlined,
                size: 16,
              ),
              label: Text(_dbMode == 'mongodb_atlas' ? 'MongoDB Atlas' : 'Local JSON'),
            ),
          ),
          IconButton(onPressed: refresh, icon: const Icon(Icons.refresh)),
        ],
      ),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: _importPdf,
        icon: const Icon(Icons.add),
        label: const Text('Add PDF'),
      ),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
            child: TextField(
              controller: _searchCtrl,
              onSubmitted: (_) => refresh(),
              decoration: InputDecoration(
                hintText: 'Search local & Atlas documents...',
                prefixIcon: const Icon(Icons.search),
                suffixIcon: IconButton(
                  icon: const Icon(Icons.clear),
                  onPressed: () {
                    _searchCtrl.clear();
                    refresh();
                  },
                ),
                border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
                isDense: true,
              ),
            ),
          ),
          Expanded(
            child: _loading
                ? const Center(child: CircularProgressIndicator())
                : _error != null
                    ? Center(
                        child: Padding(
                          padding: const EdgeInsets.all(24),
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(Icons.cloud_off, size: 48, color: cs.error),
                              const SizedBox(height: 12),
                              Text('Cannot reach local Python backend:\n$_error',
                                  textAlign: TextAlign.center),
                              const SizedBox(height: 12),
                              FilledButton(onPressed: refresh, child: const Text('Retry')),
                            ],
                          ),
                        ),
                      )
                    : _docs.isEmpty
                        ? const Center(
                            child: Text(
                              'No PDFs yet.\nTap "Add PDF" or create one in PDF Studio.',
                              textAlign: TextAlign.center,
                            ),
                          )
                        : ListView.separated(
                            padding: const EdgeInsets.fromLTRB(16, 8, 16, 88),
                            itemCount: _docs.length,
                            separatorBuilder: (_, __) => const SizedBox(height: 8),
                            itemBuilder: (ctx, i) {
                              final doc = _docs[i];
                              return Card(
                                child: ListTile(
                                  onTap: () => _openViewer(doc),
                                  leading: CircleAvatar(
                                    backgroundColor: cs.primaryContainer,
                                    child: Icon(Icons.picture_as_pdf, color: cs.onPrimaryContainer),
                                  ),
                                  title: Text(doc.title, maxLines: 1, overflow: TextOverflow.ellipsis),
                                  subtitle: Column(
                                    crossAxisAlignment: CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                        '${doc.pageCount} pages • ${(doc.sizeBytes / 1024).toStringAsFixed(1)} KB'
                                        '${doc.cloudUrl != null ? ' • Cloud Synced' : ''}',
                                      ),
                                      if (doc.tags.isNotEmpty) ...[
                                        const SizedBox(height: 4),
                                        Wrap(
                                          spacing: 6,
                                          children: doc.tags
                                              .map((t) => Chip(
                                                    label: Text(t, style: const TextStyle(fontSize: 11)),
                                                    visualDensity: VisualDensity.compact,
                                                    padding: EdgeInsets.zero,
                                                  ))
                                              .toList(),
                                        ),
                                      ],
                                    ],
                                  ),
                                  trailing: PopupMenuButton<String>(
                                    onSelected: (action) async {
                                      if (action == 'view') {
                                        _openViewer(doc);
                                      } else if (action == 'share') {
                                        final bytes = await widget.api.downloadDocument(doc.id);
                                        await Printing.sharePdf(bytes: bytes, filename: doc.filename);
                                      } else if (action == 'cloud') {
                                        await _uploadToCloud(doc);
                                      } else if (action == 'delete') {
                                        await widget.api.deleteDocument(doc.id);
                                        await refresh();
                                      }
                                    },
                                    itemBuilder: (_) => [
                                      const PopupMenuItem(value: 'view', child: Text('View Pages')),
                                      const PopupMenuItem(value: 'share', child: Text('Download / Share')),
                                      const PopupMenuItem(
                                          value: 'cloud', child: Text('Save to Cloud (Media API)')),
                                      const PopupMenuItem(value: 'delete', child: Text('Delete')),
                                    ],
                                  ),
                                ),
                              );
                            },
                          ),
          ),
        ],
      ),
    );
  }
}

class _DocumentViewerPage extends StatefulWidget {
  final BackendApi api;
  final PdfDocumentItem doc;

  const _DocumentViewerPage({required this.api, required this.doc});

  @override
  State<_DocumentViewerPage> createState() => _DocumentViewerPageState();
}

class _DocumentViewerPageState extends State<_DocumentViewerPage> {
  int _page = 1;

  @override
  Widget build(BuildContext context) {
    final total = widget.doc.pageCount < 1 ? 1 : widget.doc.pageCount;
    return Scaffold(
      appBar: AppBar(
        title: Text(widget.doc.title),
        actions: [
          IconButton(
            icon: const Icon(Icons.share),
            onPressed: () async {
              final bytes = await widget.api.downloadDocument(widget.doc.id);
              await Printing.sharePdf(bytes: bytes, filename: widget.doc.filename);
            },
          ),
        ],
      ),
      body: Column(
        children: [
          Expanded(
            child: InteractiveViewer(
              minScale: 0.5,
              maxScale: 4.0,
              child: Center(
                child: Image.network(
                  widget.api.pageImageUrl(widget.doc.id, _page, zoom: 1.8),
                  fit: BoxFit.contain,
                  loadingBuilder: (_, child, progress) =>
                      progress == null ? child : const CircularProgressIndicator(),
                ),
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 20),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                IconButton.filledTonal(
                  onPressed: _page > 1 ? () => setState(() => _page--) : null,
                  icon: const Icon(Icons.chevron_left),
                ),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  child: Text('Page $_page of $total'),
                ),
                IconButton.filledTonal(
                  onPressed: _page < total ? () => setState(() => _page++) : null,
                  icon: const Icon(Icons.chevron_right),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
