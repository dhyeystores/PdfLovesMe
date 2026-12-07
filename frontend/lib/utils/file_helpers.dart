import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:printing/printing.dart';

import '../services/backend_api.dart';

Future<PickedFileBytes?> pickSingleFile({
  List<String> extensions = const ['pdf'],
}) async {
  final file = await FilePicker.pickFile(
    type: FileType.custom,
    allowedExtensions: extensions,
  );
  if (file == null) return null;
  final bytes = await file.xFile.readAsBytes();
  return PickedFileBytes(name: file.name, bytes: bytes);
}

Future<List<PickedFileBytes>> pickMultipleFiles({
  List<String> extensions = const ['pdf'],
}) async {
  final files = await FilePicker.pickFiles(
    type: FileType.custom,
    allowedExtensions: extensions,
  );
  final out = <PickedFileBytes>[];
  for (final f in files) {
    final bytes = await f.xFile.readAsBytes();
    out.add(PickedFileBytes(name: f.name, bytes: bytes));
  }
  return out;
}

Future<void> showPdfResultSheet(
  BuildContext context, {
  required Uint8List pdfBytes,
  required String filename,
  required BackendApi api,
  VoidCallback? onSavedToLibrary,
}) async {
  final nameCtrl = TextEditingController(
    text: filename.toLowerCase().endsWith('.pdf')
        ? filename.substring(0, filename.length - 4)
        : filename,
  );

  String resolvedName() {
    final raw = nameCtrl.text.trim();
    final base = raw.isEmpty ? 'document' : raw;
    return base.toLowerCase().endsWith('.pdf') ? base : '$base.pdf';
  }

  await showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    builder: (ctx) {
      bool saving = false;
      bool uploading = false;
      return StatefulBuilder(
        builder: (ctx, setState) {
          return Padding(
            padding: EdgeInsets.fromLTRB(
              20,
              8,
              20,
              MediaQuery.viewInsetsOf(ctx).bottom + 24,
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                TextField(
                  controller: nameCtrl,
                  decoration: InputDecoration(
                    labelText: 'Rename PDF before sharing / saving',
                    prefixIcon: const Icon(Icons.edit_outlined),
                    suffixText: '.pdf',
                    suffixIcon: IconButton(
                      icon: const Icon(Icons.clear),
                      onPressed: nameCtrl.clear,
                    ),
                    border: const OutlineInputBorder(),
                    isDense: true,
                  ),
                ),
                const SizedBox(height: 6),
                Text(
                  'Size: ${(pdfBytes.length / 1024).toStringAsFixed(1)} KB',
                  style: Theme.of(ctx).textTheme.bodySmall,
                ),
                const SizedBox(height: 14),
                Row(
                  children: [
                    Expanded(
                      child: FilledButton.icon(
                        onPressed: () async {
                          await Printing.sharePdf(bytes: pdfBytes, filename: resolvedName());
                        },
                        icon: const Icon(Icons.share_rounded),
                        label: const Text('Save / Share'),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: FilledButton.tonalIcon(
                        onPressed: uploading
                            ? null
                            : () async {
                                setState(() => uploading = true);
                                try {
                                  final doc = await api.saveDocument(
                                    file: PickedFileBytes(name: resolvedName(), bytes: pdfBytes),
                                    forceDirectCloud: true,
                                  );
                                  onSavedToLibrary?.call();
                                  if (ctx.mounted) {
                                    Navigator.pop(ctx);
                                    ScaffoldMessenger.of(context).showSnackBar(
                                      SnackBar(
                                        content: Text('Uploaded to Cloud: ${doc.cloudUrl ?? "Done"}'),
                                        action: doc.cloudUrl != null
                                            ? SnackBarAction(
                                                label: 'Copy URL',
                                                onPressed: () {
                                                  Clipboard.setData(ClipboardData(text: doc.cloudUrl!));
                                                },
                                              )
                                            : null,
                                      ),
                                    );
                                  }
                                } catch (e) {
                                  if (ctx.mounted) {
                                    ScaffoldMessenger.of(context).showSnackBar(
                                      SnackBar(content: Text('Upload failed: $e')),
                                    );
                                  }
                                } finally {
                                  if (ctx.mounted) setState(() => uploading = false);
                                }
                              },
                        icon: const Icon(Icons.cloud_upload_outlined),
                        label: Text(uploading ? 'Uploading...' : 'Upload Cloud'),
                      ),
                    ),
                  ],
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
                            final outName = resolvedName();
                            await api.saveDocument(
                              file: PickedFileBytes(name: outName, bytes: pdfBytes),
                            );
                            if (ctx.mounted) {
                              Navigator.pop(ctx);
                              ScaffoldMessenger.of(context).showSnackBar(
                                SnackBar(content: Text('Saved "$outName" to library.')),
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
                  label: Text(saving ? 'Saving...' : 'Save to Library'),
                ),
              ],
            ),
          );
        },
      );
    },
  );
}
