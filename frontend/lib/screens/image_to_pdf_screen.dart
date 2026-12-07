import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:printing/printing.dart';

import '../services/backend_api.dart';
import '../utils/file_helpers.dart';

class _ImageItem {
  final PickedFileBytes file;
  int rotate;
  String filter; // original, docs, image, super, enhanced

  _ImageItem({
    required this.file,
    this.rotate = 0,
    this.filter = 'original',
  });
}

class ImageToPdfScreen extends StatefulWidget {
  final BackendApi api;
  final List<PickedFileBytes> initialImages;
  final VoidCallback onLibraryChanged;

  const ImageToPdfScreen({
    super.key,
    required this.api,
    required this.initialImages,
    required this.onLibraryChanged,
  });

  @override
  State<ImageToPdfScreen> createState() => _ImageToPdfScreenState();
}

class _ImageToPdfScreenState extends State<ImageToPdfScreen> {
  late List<_ImageItem> _items;
  bool _busy = false;
  late String _defaultName;

  @override
  void initState() {
    super.initState();
    _items = widget.initialImages.map((f) => _ImageItem(file: f)).toList();
    final now = DateTime.now();
    _defaultName =
        'Image to PDF ${now.year}${now.month.toString().padLeft(2, '0')}${now.day.toString().padLeft(2, '0')}_${now.hour.toString().padLeft(2, '0')}${now.minute.toString().padLeft(2, '0')}';
  }

  Future<void> _addFromGallery() async {
    final picked = await pickMultipleFiles(extensions: const ['png', 'jpg', 'jpeg', 'webp']);
    if (picked.isEmpty) return;
    setState(() {
      _items.addAll(picked.map((f) => _ImageItem(file: f)));
    });
  }

  Future<void> _addFromCamera() async {
    final photo = await ImagePicker().pickImage(source: ImageSource.camera, imageQuality: 85);
    if (photo == null) return;
    final bytes = await photo.readAsBytes();
    setState(() {
      _items.add(_ImageItem(file: PickedFileBytes(name: photo.name, bytes: bytes)));
    });
  }

  Future<void> _showAddPicker() async {
    await showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              leading: const Icon(Icons.photo_library_outlined),
              title: const Text('Pick from Gallery / Files'),
              onTap: () {
                Navigator.pop(ctx);
                _addFromGallery();
              },
            ),
            ListTile(
              leading: const Icon(Icons.camera_alt_outlined),
              title: const Text('Take Photo with Camera'),
              onTap: () {
                Navigator.pop(ctx);
                _addFromCamera();
              },
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _editImage(int index) async {
    await Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (_) => _ImageFilterEditorScreen(
          item: _items[index],
          index: index,
          total: _items.length,
          onDelete: () {
            setState(() => _items.removeAt(index));
          },
        ),
      ),
    );
    if (mounted) setState(() {});
  }

  Future<void> _openConvertOptions() async {
    if (_items.isEmpty) return;
    final nameCtrl = TextEditingController(text: _defaultName);
    final pwCtrl = TextEditingController();
    bool usePassword = false;
    bool whiteMargins = true;
    String compression = 'low';
    String pageSize = 'a4';
    String orientation = 'auto';

    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setS) => Padding(
          padding: EdgeInsets.fromLTRB(
            20,
            4,
            20,
            MediaQuery.viewInsetsOf(ctx).bottom + 20,
          ),
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text('Convert to PDF', style: Theme.of(ctx).textTheme.titleLarge),
                const SizedBox(height: 12),
                TextField(
                  controller: nameCtrl,
                  decoration: InputDecoration(
                    prefixIcon: const Icon(Icons.edit_outlined),
                    suffixIcon: IconButton(
                      icon: const Icon(Icons.clear),
                      onPressed: nameCtrl.clear,
                    ),
                    labelText: 'PDF Name',
                  ),
                ),
                const SizedBox(height: 8),
                CheckboxListTile(
                  value: usePassword,
                  onChanged: (v) => setS(() => usePassword = v ?? false),
                  secondary: const Icon(Icons.lock_outline),
                  title: const Text('Password'),
                  contentPadding: EdgeInsets.zero,
                ),
                if (usePassword)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 8),
                    child: TextField(
                      controller: pwCtrl,
                      obscureText: true,
                      decoration: const InputDecoration(
                        labelText: 'Enter PDF Password',
                        border: OutlineInputBorder(),
                        isDense: true,
                      ),
                    ),
                  ),
                CheckboxListTile(
                  value: whiteMargins,
                  onChanged: (v) => setS(() => whiteMargins = v ?? true),
                  secondary: const Icon(Icons.crop_free),
                  title: const Text('White Margins'),
                  contentPadding: EdgeInsets.zero,
                ),
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: const Icon(Icons.compress),
                  title: const Text('Compression Settings'),
                  subtitle: Text('${compression[0].toUpperCase()}${compression.substring(1)} Compression'),
                  trailing: DropdownButton<String>(
                    value: compression,
                    items: const [
                      DropdownMenuItem(value: 'none', child: Text('None')),
                      DropdownMenuItem(value: 'low', child: Text('Low')),
                      DropdownMenuItem(value: 'medium', child: Text('Medium')),
                      DropdownMenuItem(value: 'high', child: Text('High')),
                    ],
                    onChanged: (v) => setS(() => compression = v ?? 'low'),
                  ),
                ),
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: const Icon(Icons.description_outlined),
                  title: const Text('PDF Page Size'),
                  subtitle: Text(pageSize.toUpperCase()),
                  trailing: DropdownButton<String>(
                    value: pageSize,
                    items: const [
                      DropdownMenuItem(value: 'a4', child: Text('A4')),
                      DropdownMenuItem(value: 'letter', child: Text('Letter')),
                      DropdownMenuItem(value: 'legal', child: Text('Legal')),
                      DropdownMenuItem(value: 'fit', child: Text('Fit Image')),
                    ],
                    onChanged: (v) => setS(() => pageSize = v ?? 'a4'),
                  ),
                ),
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: const Icon(Icons.screen_rotation_alt),
                  title: const Text('Orientation'),
                  subtitle: Text('${orientation[0].toUpperCase()}${orientation.substring(1)}'),
                  trailing: DropdownButton<String>(
                    value: orientation,
                    items: const [
                      DropdownMenuItem(value: 'auto', child: Text('Auto')),
                      DropdownMenuItem(value: 'portrait', child: Text('Portrait')),
                      DropdownMenuItem(value: 'landscape', child: Text('Landscape')),
                    ],
                    onChanged: (v) => setS(() => orientation = v ?? 'auto'),
                  ),
                ),
                const SizedBox(height: 16),
                Row(
                  children: [
                    Expanded(
                      child: OutlinedButton(
                        onPressed: () async {
                          Navigator.pop(ctx);
                          await _runConvert(
                            filename: nameCtrl.text.trim().isEmpty ? _defaultName : nameCtrl.text.trim(),
                            pageSize: pageSize,
                            orientation: orientation,
                            whiteMargins: whiteMargins,
                            compression: compression,
                            password: usePassword ? pwCtrl.text : '',
                            previewOnly: true,
                          );
                        },
                        child: const Text('PREVIEW'),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: FilledButton(
                        onPressed: () async {
                          Navigator.pop(ctx);
                          await _runConvert(
                            filename: nameCtrl.text.trim().isEmpty ? _defaultName : nameCtrl.text.trim(),
                            pageSize: pageSize,
                            orientation: orientation,
                            whiteMargins: whiteMargins,
                            compression: compression,
                            password: usePassword ? pwCtrl.text : '',
                            previewOnly: false,
                          );
                        },
                        child: const Text('CONVERT'),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Future<void> _runConvert({
    required String filename,
    required String pageSize,
    required String orientation,
    required bool whiteMargins,
    required String compression,
    required String password,
    required bool previewOnly,
  }) async {
    setState(() => _busy = true);
    try {
      final cleanName = filename.toLowerCase().endsWith('.pdf') ? filename : '$filename.pdf';
      final pdfBytes = await widget.api.imagesToPdfPro(
        _items.map((e) => e.file).toList(),
        options: _items.map((e) => {'rotate': e.rotate, 'filter': e.filter}).toList(),
        pageSize: pageSize,
        orientation: orientation,
        whiteMargins: whiteMargins,
        compression: compression,
        password: password,
        filename: cleanName,
      );
      if (!mounted) return;
      if (previewOnly) {
        await Printing.layoutPdf(onLayout: (_) async => pdfBytes);
      } else {
        await showPdfResultSheet(
          context,
          pdfBytes: pdfBytes,
          filename: cleanName,
          api: widget.api,
          onSavedToLibrary: widget.onLibraryChanged,
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Convert failed: $e')));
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
        title: Text(_defaultName, overflow: TextOverflow.ellipsis),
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
              childAspectRatio: 0.76,
            ),
            itemCount: _items.length + 1,
            itemBuilder: (ctx, index) {
              if (index == _items.length) {
                return Card(
                  color: cs.surfaceContainerHighest,
                  child: InkWell(
                    onTap: _showAddPicker,
                    child: const Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Icon(Icons.add, size: 36),
                        SizedBox(height: 8),
                        Text('Add Images'),
                      ],
                    ),
                  ),
                );
              }
              final item = _items[index];
              return Card(
                clipBehavior: Clip.antiAlias,
                child: InkWell(
                  onTap: () => _editImage(index),
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      RotatedBox(
                        quarterTurns: item.rotate ~/ 90,
                        child: _FilteredImagePreview(bytes: item.file.bytes, filter: item.filter),
                      ),
                      Positioned(
                        left: 0,
                        right: 0,
                        bottom: 0,
                        child: Container(
                          color: Colors.black54,
                          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                          child: Text(
                            '${index + 1}  ${item.file.name}',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(color: Colors.white, fontSize: 12),
                          ),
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
          child: Row(
            children: [
              IconButton.filledTonal(
                onPressed: _showAddPicker,
                icon: const Icon(Icons.add),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: FilledButton(
                  onPressed: _items.isEmpty || _busy ? null : _openConvertOptions,
                  child: const Text('Convert to PDF'),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _FilteredImagePreview extends StatelessWidget {
  final Uint8List bytes;
  final String filter;

  const _FilteredImagePreview({required this.bytes, required this.filter});

  @override
  Widget build(BuildContext context) {
    final img = Image.memory(bytes, fit: BoxFit.cover);
    if (filter == 'docs') {
      return ColorFiltered(
        colorFilter: const ColorFilter.matrix([
          0.35, 0.35, 0.35, 0, -25,
          0.35, 0.35, 0.35, 0, -25,
          0.35, 0.35, 0.35, 0, -25,
          0, 0, 0, 1, 0,
        ]),
        child: img,
      );
    }
    if (filter == 'enhanced' || filter == 'super') {
      return ColorFiltered(
        colorFilter: const ColorFilter.matrix([
          1.2, 0, 0, 0, -15,
          0, 1.2, 0, 0, -15,
          0, 0, 1.2, 0, -15,
          0, 0, 0, 1, 0,
        ]),
        child: img,
      );
    }
    return img;
  }
}

class _ImageFilterEditorScreen extends StatefulWidget {
  final _ImageItem item;
  final int index;
  final int total;
  final VoidCallback onDelete;

  const _ImageFilterEditorScreen({
    required this.item,
    required this.index,
    required this.total,
    required this.onDelete,
  });

  @override
  State<_ImageFilterEditorScreen> createState() => _ImageFilterEditorScreenState();
}

class _ImageFilterEditorScreenState extends State<_ImageFilterEditorScreen> {
  static const _filters = [
    ('original', 'Original'),
    ('docs', 'Docs'),
    ('image', 'Image'),
    ('super', 'Super'),
    ('enhanced', 'Enhanced'),
  ];

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Text(widget.item.file.name),
        actions: [
          IconButton(
            tooltip: 'Delete image',
            icon: const Icon(Icons.delete_outline),
            onPressed: () {
              widget.onDelete();
              Navigator.pop(context);
            },
          ),
        ],
      ),
      body: Column(
        children: [
          Expanded(
            child: Center(
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: RotatedBox(
                  quarterTurns: widget.item.rotate ~/ 90,
                  child: _FilteredImagePreview(
                    bytes: widget.item.file.bytes,
                    filter: widget.item.filter,
                  ),
                ),
              ),
            ),
          ),
          Text('${widget.index + 1}/${widget.total}'),
          const SizedBox(height: 8),
          SizedBox(
            height: 84,
            child: ListView(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: 12),
              children: _filters.map((f) {
                final selected = widget.item.filter == f.$1;
                return Padding(
                  padding: const EdgeInsets.only(right: 10),
                  child: InkWell(
                    onTap: () => setState(() => widget.item.filter = f.$1),
                    child: Container(
                      width: 68,
                      decoration: BoxDecoration(
                        border: Border.all(
                          color: selected ? Theme.of(context).colorScheme.primary : Colors.grey.shade600,
                          width: selected ? 2.5 : 1,
                        ),
                        borderRadius: BorderRadius.circular(10),
                      ),
                      clipBehavior: Clip.antiAlias,
                      child: Column(
                        children: [
                          Expanded(
                            child: _FilteredImagePreview(bytes: widget.item.file.bytes, filter: f.$1),
                          ),
                          Container(
                            width: double.infinity,
                            color: selected ? Theme.of(context).colorScheme.primary : Colors.black87,
                            padding: const EdgeInsets.symmetric(vertical: 2),
                            child: Text(
                              f.$2,
                              textAlign: TextAlign.center,
                              style: const TextStyle(color: Colors.white, fontSize: 10),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                );
              }).toList(),
            ),
          ),
          SafeArea(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  TextButton.icon(
                    onPressed: () => setState(() => widget.item.rotate = (widget.item.rotate + 270) % 360),
                    icon: const Icon(Icons.rotate_left),
                    label: const Text('Left'),
                  ),
                  TextButton.icon(
                    onPressed: () => setState(() => widget.item.rotate = (widget.item.rotate + 90) % 360),
                    icon: const Icon(Icons.rotate_right),
                    label: const Text('Right'),
                  ),
                  FilledButton(
                    onPressed: () => Navigator.pop(context),
                    child: const Text('DONE'),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}
