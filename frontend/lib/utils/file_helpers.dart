import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:printing/printing.dart';

import '../services/backend_api.dart';

Future<PickedFileBytes?> pickSingleFile({
  List<String> extensions = const ['pdf'],
}) async {
  final result = await FilePicker.platform.pickFiles(
    type: FileType.custom,
    allowedExtensions: extensions,
    withData: true,
  );
  if (result == null || result.files.isEmpty) return null;
  final f = result.files.first;
  if (f.bytes == null) return null;
  return PickedFileBytes(name: f.name, bytes: f.bytes!);
}

Future<List<PickedFileBytes>> pickMultipleFiles({
  List<String> extensions = const ['pdf'],
}) async {
  final result = await FilePicker.platform.pickFiles(
    allowMultiple: true,
    type: FileType.custom,
    allowedExtensions: extensions,
    withData: true,
  );
  if (result == null) return const [];
  return result.files
      .where((f) => f.bytes != null)
      .map((f) => PickedFileBytes(name: f.name, bytes: f.bytes!))
      .toList();
}

Future<void> showPdfResultSheet(
  BuildContext context, {
  required Uint8List pdfBytes,
  required String filename,
  required BackendApi api,
  VoidCallback? onSavedToLibrary,
}) async {
  await showModalBottomSheet<void>(
    context: context,
    showDragHandle: true,
    builder: (ctx) {
      bool saving = false;
      return StatefulBuilder(
        builder: (ctx, setState) {
          return Padding(
            padding: const EdgeInsets.fromLTRB(20, 8, 20, 24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  'Ready: $filename',
                  style: Theme.of(ctx).textTheme.titleMedium,
                ),
                const SizedBox(height: 4),
                Text(
                  '${(pdfBytes.length / 1024).toStringAsFixed(1)} KB',
                  style: Theme.of(ctx).textTheme.bodySmall,
                ),
                const SizedBox(height: 16),
                FilledButton.icon(
                  onPressed: () async {
                    await Printing.sharePdf(bytes: pdfBytes, filename: filename);
                  },
                  icon: const Icon(Icons.download_rounded),
                  label: const Text('Save / Share PDF'),
                ),
                const SizedBox(height: 8),
                OutlinedButton.icon(
                  onPressed: () async {
                    await Printing.layoutPdf(onLayout: (_) async => pdfBytes);
                  },
                  icon: const Icon(Icons.preview_rounded),
                  label: const Text('Preview / Print'),
                ),
                const SizedBox(height: 8),
                OutlinedButton.icon(
                  onPressed: saving
                      ? null
                      : () async {
                          setState(() => saving = true);
                          try {
                            await api.saveDocument(
                              file: PickedFileBytes(name: filename, bytes: pdfBytes),
                            );
                            if (ctx.mounted) {
                              Navigator.pop(ctx);
                              ScaffoldMessenger.of(context).showSnackBar(
                                SnackBar(content: Text('Saved "$filename" to local library.')),
                              );
                            }
                            onSavedToLibrary?.call();
                          } catch (e) {
                            if (ctx.mounted) {
                              ScaffoldMessenger.of(context).showSnackBar(
                                SnackBar(content: Text('Save failed: $e')),
                              );
                            }
                          } finally {
                            if (ctx.mounted) setState(() => saving = false);
                          }
                        },
                  icon: const Icon(Icons.folder_copy_outlined),
                  label: Text(saving ? 'Saving...' : 'Save to Local Library'),
                ),
              ],
            ),
          );
        },
      );
    },
  );
}
