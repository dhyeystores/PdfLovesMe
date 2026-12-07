import 'dart:typed_data';

import 'package:flutter/material.dart';

import '../services/backend_api.dart';

class _PageOp {
  final int page;
  int rotate;
  _PageOp({required this.page, this.rotate = 0});
}

class OrganizePagesScreen extends StatefulWidget {
  final BackendApi api;
  final PickedFileBytes file;
  final int pageCount;

  const OrganizePagesScreen({
    super.key,
    required this.api,
    required this.file,
    required this.pageCount,
  });

  @override
  State<OrganizePagesScreen> createState() => _OrganizePagesScreenState();
}

class _OrganizePagesScreenState extends State<OrganizePagesScreen> {
  late List<_PageOp> _ops;
  final Map<int, Uint8List> _thumbs = {};

  @override
  void initState() {
    super.initState();
    _ops = List.generate(widget.pageCount, (i) => _PageOp(page: i + 1));
    _loadThumbnails();
  }

  Future<void> _loadThumbnails() async {
    for (int p = 1; p <= widget.pageCount; p++) {
      if (!mounted) return;
      try {
        final png = await widget.api.renderUploadedPage(widget.file, p, zoom: 0.45);
        if (!mounted) return;
        setState(() => _thumbs[p] = png);
      } catch (_) {}
    }
  }

  void _move(int from, int to) {
    if (to < 0 || to >= _ops.length) return;
    setState(() {
      final item = _ops.removeAt(from);
      _ops.insert(to, item);
    });
  }

  void _previewPage(_PageOp op) {
    final thumb = _thumbs[op.page];
    if (thumb == null) return;
    showDialog<void>(
      context: context,
      builder: (ctx) => Dialog(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            AppBar(
              title: Text('Page ${op.page} (${op.rotate}°)'),
              automaticallyImplyLeading: false,
              actions: [
                IconButton(onPressed: () => Navigator.pop(ctx), icon: const Icon(Icons.close)),
              ],
            ),
            Flexible(
              child: InteractiveViewer(
                child: Padding(
                  padding: const EdgeInsets.all(12),
                  child: RotatedBox(
                    quarterTurns: op.rotate ~/ 90,
                    child: Image.memory(thumb, fit: BoxFit.contain),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Scaffold(
      appBar: AppBar(
        title: Text('Organize Pages (${_ops.length})'),
        actions: [
          IconButton(
            tooltip: 'Reverse Order',
            icon: const Icon(Icons.swap_vert),
            onPressed: () => setState(() => _ops = _ops.reversed.toList()),
          ),
          IconButton(
            tooltip: 'Rotate All 90°',
            icon: const Icon(Icons.rotate_90_degrees_cw),
            onPressed: () => setState(() {
              for (final o in _ops) {
                o.rotate = (o.rotate + 90) % 360;
              }
            }),
          ),
          Padding(
            padding: const EdgeInsets.only(right: 8),
            child: FilledButton(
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
          ),
        ],
      ),
      body: GridView.builder(
        padding: const EdgeInsets.all(12),
        gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
          maxCrossAxisExtent: 195,
          mainAxisSpacing: 12,
          crossAxisSpacing: 12,
          childAspectRatio: 0.64,
        ),
        itemCount: _ops.length,
        itemBuilder: (ctx, index) {
          final op = _ops[index];
          final thumb = _thumbs[op.page];
          return Card(
            clipBehavior: Clip.antiAlias,
            elevation: 2,
            child: Column(
              children: [
                Expanded(
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      InkWell(
                        onTap: () => _previewPage(op),
                        child: Container(
                          color: cs.surfaceContainerHighest,
                          padding: const EdgeInsets.all(8),
                          child: thumb != null
                              ? Center(
                                  child: RotatedBox(
                                    quarterTurns: op.rotate ~/ 90,
                                    child: Image.memory(thumb, fit: BoxFit.contain),
                                  ),
                                )
                              : const Center(child: CircularProgressIndicator(strokeWidth: 2)),
                        ),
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
                            '#${index + 1}${op.page != index + 1 ? ' (p.${op.page})' : ''}',
                            style: const TextStyle(color: Colors.white, fontSize: 11, fontWeight: FontWeight.w600),
                          ),
                        ),
                      ),
                      Positioned(
                        top: 4,
                        right: 4,
                        child: IconButton.filledTonal(
                          visualDensity: VisualDensity.compact,
                          style: IconButton.styleFrom(
                            backgroundColor: cs.errorContainer.withOpacity(0.9),
                            padding: const EdgeInsets.all(4),
                            minimumSize: const Size(28, 28),
                          ),
                          icon: Icon(Icons.close, size: 16, color: cs.onErrorContainer),
                          tooltip: 'Remove page',
                          onPressed: () => setState(() => _ops.removeAt(index)),
                        ),
                      ),
                    ],
                  ),
                ),
                Container(
                  color: cs.surfaceContainerLow,
                  padding: const EdgeInsets.symmetric(horizontal: 2, vertical: 2),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                    children: [
                      IconButton(
                        visualDensity: VisualDensity.compact,
                        iconSize: 18,
                        tooltip: 'Move earlier',
                        onPressed: index > 0 ? () => _move(index, index - 1) : null,
                        icon: const Icon(Icons.chevron_left),
                      ),
                      IconButton(
                        visualDensity: VisualDensity.compact,
                        iconSize: 18,
                        tooltip: 'Rotate 90°',
                        onPressed: () => setState(() => op.rotate = (op.rotate + 90) % 360),
                        icon: const Icon(Icons.rotate_right),
                      ),
                      IconButton(
                        visualDensity: VisualDensity.compact,
                        iconSize: 18,
                        tooltip: 'Duplicate page',
                        onPressed: () => setState(
                          () => _ops.insert(index + 1, _PageOp(page: op.page, rotate: op.rotate)),
                        ),
                        icon: const Icon(Icons.copy),
                      ),
                      IconButton(
                        visualDensity: VisualDensity.compact,
                        iconSize: 18,
                        tooltip: 'Move later',
                        onPressed: index < _ops.length - 1 ? () => _move(index, index + 1) : null,
                        icon: const Icon(Icons.chevron_right),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          );
        },
      ),
    );
  }
}
