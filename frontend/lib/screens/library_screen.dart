import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:printing/printing.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../services/backend_api.dart';
import '../services/local_services.dart';
import '../utils/file_helpers.dart';
import 'organize_pages_screen.dart';

class LibraryScreen extends StatefulWidget {
  final BackendApi api;
  final VoidCallback? onOpenQuickWidget;

  const LibraryScreen({super.key, required this.api, this.onOpenQuickWidget});

  @override
  State<LibraryScreen> createState() => LibraryScreenState();
}

class LibraryScreenState extends State<LibraryScreen> {
  final TextEditingController _searchCtrl = TextEditingController();
  bool _loading = true;
  String _dbMode = 'local_json';
  String? _selectedTag;
  String? _error;
  List<PdfDocumentItem> _docs = const [];
  List<String> _allTags = const [];
  bool _bannerDismissed = false;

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
      final res = await widget.api.listDocuments(
        tag: _selectedTag,
        search: _searchCtrl.text,
      );
      final tags = <String>{};
      for (final d in res.documents) {
        tags.addAll(d.tags);
      }
      if (!mounted) return;
      setState(() {
        _dbMode = res.dbMode;
        _docs = res.documents;
        if (_selectedTag == null) {
          _allTags = tags.toList()..sort();
        }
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
    final notesCtrl = TextEditingController();

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Add PDF to Library'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(controller: titleCtrl, decoration: const InputDecoration(labelText: 'Title')),
            const SizedBox(height: 10),
            TextField(
              controller: tagsCtrl,
              decoration: const InputDecoration(
                labelText: 'Tags (comma separated)',
                hintText: 'invoice, 2026, personal',
              ),
            ),
            const SizedBox(height: 10),
            TextField(
              controller: notesCtrl,
              maxLines: 2,
              decoration: const InputDecoration(labelText: 'Notes (optional)'),
            ),
          ],
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Save')),
        ],
      ),
    );

    if (confirmed != true) return;
    try {
      await widget.api.saveDocument(
        file: picked,
        title: titleCtrl.text,
        tags: tagsCtrl.text,
        notes: notesCtrl.text,
      );
      await refresh();
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Import failed: $e')));
      }
    }
  }

  Future<void> _editDocument(PdfDocumentItem doc) async {
    final titleCtrl = TextEditingController(text: doc.title);
    final tagsCtrl = TextEditingController(text: doc.tags.join(', '));
    final notesCtrl = TextEditingController(text: doc.notes);

    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Edit Document Details'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(controller: titleCtrl, decoration: const InputDecoration(labelText: 'Title')),
            const SizedBox(height: 10),
            TextField(controller: tagsCtrl, decoration: const InputDecoration(labelText: 'Tags (comma separated)')),
            const SizedBox(height: 10),
            TextField(controller: notesCtrl, maxLines: 2, decoration: const InputDecoration(labelText: 'Notes')),
          ],
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Save')),
        ],
      ),
    );
    if (ok != true) return;

    try {
      final tags = tagsCtrl.text.split(',').map((t) => t.trim()).where((t) => t.isNotEmpty).toList();
      await widget.api.updateDocument(
        doc.id,
        title: titleCtrl.text.trim(),
        tags: tags,
        notes: notesCtrl.text.trim(),
      );
      await refresh();
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Update failed: $e')));
      }
    }
  }

  Future<void> _openSyncProfileDialog() async {
    final userCtrl = TextEditingController(
      text: widget.api.ownerUsername == 'local' ? '' : widget.api.ownerUsername,
    );
    final pinCtrl = TextEditingController();
    String? statusMsg;
    bool busy = false;

    await showDialog<void>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setS) => AlertDialog(
          title: const Text('Cloud Sync Profile'),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'Create a unique username & PIN (or enter your existing ones) to access your cloud PDFs on any device.',
                  style: TextStyle(fontSize: 13),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: userCtrl,
                  decoration: InputDecoration(
                    labelText: 'Unique Username',
                    hintText: 'e.g. dhyey_pdf',
                    border: const OutlineInputBorder(),
                    suffixIcon: IconButton(
                      tooltip: 'Generate unique username',
                      icon: const Icon(Icons.casino_outlined),
                      onPressed: () {
                        final num = 1000 + Random().nextInt(9000);
                        userCtrl.text = 'pdf_user_$num';
                      },
                    ),
                  ),
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: pinCtrl,
                  decoration: const InputDecoration(
                    labelText: 'PIN (4+ chars: digits, letters, or both)',
                    hintText: 'e.g. 1234, 482910, abcd, A1b2',
                    border: OutlineInputBorder(),
                  ),
                ),
                if (statusMsg != null) ...[
                  const SizedBox(height: 8),
                  Text(statusMsg!, style: TextStyle(color: Theme.of(ctx).colorScheme.error, fontSize: 12)),
                ],
              ],
            ),
          ),
          actions: [
            if (widget.api.ownerUsername != 'local')
              TextButton(
                onPressed: busy
                    ? null
                    : () async {
                        final prefs = await SharedPreferences.getInstance();
                        await prefs.setString('owner_username', 'local');
                        widget.api.ownerUsername = 'local';
                        if (ctx.mounted) Navigator.pop(ctx);
                        await refresh();
                      },
                child: const Text('Use Local'),
              ),
            TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
            FilledButton(
              onPressed: busy
                  ? null
                  : () async {
                      setS(() {
                        busy = true;
                        statusMsg = null;
                      });
                      try {
                        final res = await widget.api.setupOrVerifyUser(
                          userCtrl.text,
                          pinCtrl.text,
                        );
                        final prefs = await SharedPreferences.getInstance();
                        await prefs.setString('owner_username', res.username.toLowerCase());
                        widget.api.ownerUsername = res.username.toLowerCase();
                        if (ctx.mounted) {
                          Navigator.pop(ctx);
                          ScaffoldMessenger.of(context).showSnackBar(
                            SnackBar(
                              content: Text(
                                res.created
                                    ? 'Created profile @${res.username}!'
                                    : 'Synced profile @${res.username}!',
                              ),
                            ),
                          );
                        }
                        await refresh();
                      } catch (e) {
                        setS(() {
                          busy = false;
                          statusMsg = e.toString().replaceFirst('Exception: ', '');
                        });
                      }
                    },
              child: Text(busy ? 'Syncing...' : 'Save / Sync'),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _uploadToCloud(PdfDocumentItem doc) async {
    try {
      final res = await widget.api.uploadDocumentToCloud(doc.id);
      if (!mounted) return;
      final origMb = (res.originalSizeBytes / (1024 * 1024)).toStringAsFixed(1);
      final finalMb = (res.finalSizeBytes / (1024 * 1024)).toStringAsFixed(1);
      final msg = res.wasCompressed
          ? 'Auto-compressed ($origMb MB → $finalMb MB) & uploaded to cloud!'
          : (res.document.cloudUrl != null
              ? 'Uploaded to cloud: ${res.document.cloudUrl}'
              : 'Uploaded to cloud!');
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg)));
      await refresh();
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Cloud upload failed: $e')));
      }
    }
  }

  Future<Uint8List> _getBytesWithOfflineCache(PdfDocumentItem doc) async {
    final cached = await OfflineCacheService.getPdf(doc.id);
    if (cached != null) return cached;
    final fresh = await widget.api.downloadDocument(doc.id);
    await OfflineCacheService.savePdf(doc.id, fresh);
    return fresh;
  }

  Future<void> _organizeDocument(PdfDocumentItem doc) async {
    try {
      final bytes = await _getBytesWithOfflineCache(doc);
      final file = PickedFileBytes(name: doc.filename, bytes: bytes);
      if (!mounted) return;
      final ops = await Navigator.of(context).push<List<Map<String, int>>>(
        MaterialPageRoute(
          builder: (_) => OrganizePagesScreen(
            api: widget.api,
            file: file,
            pageCount: doc.pageCount < 1 ? 1 : doc.pageCount,
          ),
        ),
      );
      if (ops == null || ops.isEmpty) return;
      final out = await widget.api.organizePages(file, ops);
      if (!mounted) return;
      await showPdfResultSheet(
        context,
        pdfBytes: out,
        filename: 'organized_${doc.filename}',
        api: widget.api,
        onSavedToLibrary: refresh,
      );
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Organize failed: $e')));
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
            padding: const EdgeInsets.only(right: 4),
            child: ActionChip(
              avatar: Icon(
                widget.api.ownerUsername == 'local'
                    ? Icons.person_outline
                    : Icons.verified_user_outlined,
                size: 16,
              ),
              label: Text(
                widget.api.ownerUsername == 'local'
                    ? 'Set PIN'
                    : '@${widget.api.ownerUsername}',
              ),
              onPressed: _openSyncProfileDialog,
            ),
          ),
          if (widget.onOpenQuickWidget != null)
            IconButton(
              tooltip: 'Starred Quick Launch',
              icon: const Icon(Icons.star_rounded),
              onPressed: widget.onOpenQuickWidget,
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
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 4),
            child: TextField(
              controller: _searchCtrl,
              onSubmitted: (_) => refresh(),
              decoration: InputDecoration(
                hintText: 'Search documents...',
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
          if (widget.api.ownerUsername == 'local' && !_bannerDismissed)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 4),
              child: Card(
                color: cs.primaryContainer.withValues(alpha: 0.45),
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                  child: Row(
                    children: [
                      const Icon(Icons.sync_outlined, size: 20),
                      const SizedBox(width: 10),
                      const Expanded(
                        child: Text(
                          'Set a Username & PIN to sync your cloud PDFs across devices.',
                          style: TextStyle(fontSize: 12),
                        ),
                      ),
                      TextButton(
                        onPressed: _openSyncProfileDialog,
                        child: const Text('Set Up'),
                      ),
                      IconButton(
                        visualDensity: VisualDensity.compact,
                        iconSize: 16,
                        icon: const Icon(Icons.close),
                        onPressed: () => setState(() => _bannerDismissed = true),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          if (_allTags.isNotEmpty)
            SizedBox(
              height: 44,
              child: ListView(
                scrollDirection: Axis.horizontal,
                padding: const EdgeInsets.symmetric(horizontal: 16),
                children: [
                  Padding(
                    padding: const EdgeInsets.only(right: 6),
                    child: FilterChip(
                      label: const Text('All'),
                      selected: _selectedTag == null,
                      onSelected: (_) {
                        setState(() => _selectedTag = null);
                        refresh();
                      },
                    ),
                  ),
                  ..._allTags.map(
                    (tag) => Padding(
                      padding: const EdgeInsets.only(right: 6),
                      child: FilterChip(
                        label: Text(tag),
                        selected: _selectedTag == tag,
                        onSelected: (selected) {
                          setState(() => _selectedTag = selected ? tag : null);
                          refresh();
                        },
                      ),
                    ),
                  ),
                ],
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
                              Text('Cannot reach backend:\n$_error', textAlign: TextAlign.center),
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
                                        '${doc.cloudUrl != null ? ' • Cloud Hosted' : ''}',
                                      ),
                                      if (doc.notes.isNotEmpty)
                                        Text(
                                          doc.notes,
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: Theme.of(ctx).textTheme.bodySmall,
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
                                      } else if (action == 'organize') {
                                        await _organizeDocument(doc);
                                      } else if (action == 'edit') {
                                        await _editDocument(doc);
                                      } else if (action == 'share') {
                                        final bytes = await _getBytesWithOfflineCache(doc);
                                        await Printing.sharePdf(bytes: bytes, filename: doc.filename);
                                      } else if (action == 'cloud') {
                                        await _uploadToCloud(doc);
                                      } else if (action == 'copy_url' && doc.cloudUrl != null) {
                                        await Clipboard.setData(ClipboardData(text: doc.cloudUrl!));
                                        if (mounted) {
                                          ScaffoldMessenger.of(context).showSnackBar(
                                            const SnackBar(content: Text('Cloud URL copied to clipboard.')),
                                          );
                                        }
                                      } else if (action == 'delete') {
                                        await widget.api.deleteDocument(doc.id);
                                        await refresh();
                                      }
                                    },
                                    itemBuilder: (_) => [
                                      const PopupMenuItem(value: 'view', child: Text('View Pages')),
                                      const PopupMenuItem(value: 'organize', child: Text('Organize Pages')),
                                      const PopupMenuItem(value: 'edit', child: Text('Edit Title / Tags / Notes')),
                                      const PopupMenuItem(value: 'share', child: Text('Download / Share')),
                                      const PopupMenuItem(value: 'cloud', child: Text('Save to Cloud (Media API)')),
                                      if (doc.cloudUrl != null)
                                        const PopupMenuItem(value: 'copy_url', child: Text('Copy Cloud URL')),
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

  Future<void> _jumpToPage(int total) async {
    final ctrl = TextEditingController(text: _page.toString());
    final target = await showDialog<int>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('Go to Page (1–$total)'),
        content: TextField(
          controller: ctrl,
          keyboardType: TextInputType.number,
          autofocus: true,
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, int.tryParse(ctrl.text.trim())),
            child: const Text('Go'),
          ),
        ],
      ),
    );
    if (target != null && target >= 1 && target <= total) {
      setState(() => _page = target);
    }
  }

  Future<void> _extractText() async {
    try {
      final bytes = await OfflineCacheService.getPdf(widget.doc.id) ??
          await widget.api.downloadDocument(widget.doc.id);
      await OfflineCacheService.savePdf(widget.doc.id, bytes);
      final text = await widget.api.extractText(
        PickedFileBytes(name: widget.doc.filename, bytes: bytes),
      );
      if (!mounted) return;
      await showDialog<void>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('Document Text'),
          content: SizedBox(
            width: 460,
            height: 360,
            child: SingleChildScrollView(
              child: SelectableText(text.isEmpty ? '(No embedded text found)' : text),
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
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Error: $e')));
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final total = widget.doc.pageCount < 1 ? 1 : widget.doc.pageCount;
    return Scaffold(
      appBar: AppBar(
        title: Text(widget.doc.title),
        actions: [
          IconButton(
            tooltip: 'Extract Text',
            icon: const Icon(Icons.subject_rounded),
            onPressed: _extractText,
          ),
          IconButton(
            tooltip: 'Download / Share',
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
              maxScale: 5.0,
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
                TextButton(
                  onPressed: () => _jumpToPage(total),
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
