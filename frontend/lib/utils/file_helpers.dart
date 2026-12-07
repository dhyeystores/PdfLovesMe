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

/// Universal Export / Options Sheet for any generated PDF:
/// Editable PDF Name, Optional AES-256 Password, Compression (None/Low/Medium/High),
/// Page Size (Keep/A4/Letter/Legal), PREVIEW, Save/Share, Upload Cloud, and Save to Library.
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
  final pwCtrl = TextEditingController();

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
      bool processing = false;
      bool usePassword = false;
      String compression = 'none';
      String pageSize = 'keep';

      Future<Uint8List> applyOptions() async {
        Uint8List out = pdfBytes;
        final name = resolvedName();
        if (pageSize != 'keep') {
          out = await api.resizePdf(PickedFileBytes(name: name, bytes: out), paperSize: pageSize);
        }
        if (compression != 'none') {
          out = await api.compressPdf(PickedFileBytes(name: name, bytes: out), level: compression);
        }
        if (usePassword && pwCtrl.text.isNotEmpty) {
          out = await api.protectPdf(PickedFileBytes(name: name, bytes: out), pwCtrl.text);
        }
        return out;
      }

      return StatefulBuilder(
        builder: (ctx, setState) {
          return Padding(
            padding: EdgeInsets.fromLTRB(
              20,
              4,
              20,
              MediaQuery.viewInsetsOf(ctx).bottom + 24,
            ),
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  TextField(
                    controller: nameCtrl,
                    decoration: InputDecoration(
                      labelText: 'PDF Name (Rename before sharing)',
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
                    'Original Size: ${(pdfBytes.length / 1024).toStringAsFixed(1)} KB',
                    style: Theme.of(ctx).textTheme.bodySmall,
                  ),
                  const SizedBox(height: 8),
                  CheckboxListTile(
                    value: usePassword,
                    onChanged: (v) => setState(() => usePassword = v ?? false),
                    secondary: const Icon(Icons.lock_outline),
                    title: const Text('Password (AES-256)'),
                    contentPadding: EdgeInsets.zero,
                    dense: true,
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
                  Row(
                    children: [
                      Expanded(
                        child: DropdownButtonFormField<String>(
                          value: compression,
                          isDense: true,
                          decoration: const InputDecoration(
                            labelText: 'Compression',
                            border: OutlineInputBorder(),
                          ),
                          items: const [
                            DropdownMenuItem(value: 'none', child: Text('None')),
                            DropdownMenuItem(value: 'low', child: Text('Low')),
                            DropdownMenuItem(value: 'medium', child: Text('Medium')),
                            DropdownMenuItem(value: 'high', child: Text('High')),
                          ],
                          onChanged: (v) => setState(() => compression = v ?? 'none'),
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: DropdownButtonFormField<String>(
                          value: pageSize,
                          isDense: true,
                          decoration: const InputDecoration(
                            labelText: 'Page Size',
                            border: OutlineInputBorder(),
                          ),
                          items: const [
                            DropdownMenuItem(value: 'keep', child: Text('Keep Original')),
                            DropdownMenuItem(value: 'a4', child: Text('A4')),
                            DropdownMenuItem(value: 'letter', child: Text('Letter')),
                            DropdownMenuItem(value: 'legal', child: Text('Legal')),
                          ],
                          onChanged: (v) => setState(() => pageSize = v ?? 'keep'),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 14),
                  Row(
                    children: [
                      Expanded(
                        child: OutlinedButton.icon(
                          onPressed: processing
                              ? null
                              : () async {
                                  setState(() => processing = true);
                                  try {
                                    final out = await applyOptions();
                                    await Printing.layoutPdf(onLayout: (_) async => out);
                                  } catch (e) {
                                    if (ctx.mounted) {
                                      ScaffoldMessenger.of(context).showSnackBar(
                                        SnackBar(content: Text('Preview failed: $e')),
                                      );
                                    }
                                  } finally {
                                    if (ctx.mounted) setState(() => processing = false);
                                  }
                                },
                          icon: const Icon(Icons.preview_rounded),
                          label: const Text('PREVIEW'),
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: FilledButton.icon(
                          onPressed: processing
                              ? null
                              : () async {
                                  setState(() => processing = true);
                                  try {
                                    final out = await applyOptions();
                                    await Printing.sharePdf(bytes: out, filename: resolvedName());
                                  } catch (e) {
                                    if (ctx.mounted) {
                                      ScaffoldMessenger.of(context).showSnackBar(
                                        SnackBar(content: Text('Share failed: $e')),
                                      );
                                    }
                                  } finally {
                                    if (ctx.mounted) setState(() => processing = false);
                                  }
                                },
                          icon: const Icon(Icons.share_rounded),
                          label: const Text('SAVE / SHARE'),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  Row(
                    children: [
                      Expanded(
                        child: FilledButton.tonalIcon(
                          onPressed: uploading || processing
                              ? null
                              : () async {
                                  setState(() => uploading = true);
                                  try {
                                    final out = await applyOptions();
                                    final doc = await api.saveDocument(
                                      file: PickedFileBytes(name: resolvedName(), bytes: out),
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
                      const SizedBox(width: 10),
                      Expanded(
                        child: OutlinedButton.icon(
                          onPressed: saving || processing
                              ? null
                              : () async {
                                  setState(() => saving = true);
                                  try {
                                    final out = await applyOptions();
                                    final outName = resolvedName();
                                    await api.saveDocument(
                                      file: PickedFileBytes(name: outName, bytes: out),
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
                          label: Text(saving ? 'Saving...' : 'Save Library'),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          );
        },
      );
    },
  );
}
