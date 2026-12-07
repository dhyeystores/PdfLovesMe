import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:google_mlkit_text_recognition/google_mlkit_text_recognition.dart';
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

class OfflineCacheService {
  static Future<Directory?> _cacheDir() async {
    if (kIsWeb) return null;
    final dir = await getApplicationDocumentsDirectory();
    final cache = Directory('${dir.path}/offline_pdfs');
    if (!await cache.exists()) {
      await cache.create(recursive: true);
    }
    return cache;
  }

  static Future<void> savePdf(String docId, Uint8List bytes) async {
    final dir = await _cacheDir();
    if (dir == null) return;
    final f = File('${dir.path}/$docId.pdf');
    await f.writeAsBytes(bytes, flush: true);
  }

  static Future<Uint8List?> getPdf(String docId) async {
    final dir = await _cacheDir();
    if (dir == null) return null;
    final f = File('${dir.path}/$docId.pdf');
    if (!await f.exists()) return null;
    return f.readAsBytes();
  }

  static Future<bool> isCached(String docId) async {
    final dir = await _cacheDir();
    if (dir == null) return false;
    return File('${dir.path}/$docId.pdf').exists();
  }

  static Future<({int fileCount, int totalBytes})> getStats() async {
    final dir = await _cacheDir();
    if (dir == null || !await dir.exists()) return (fileCount: 0, totalBytes: 0);
    int count = 0;
    int total = 0;
    await for (final entity in dir.list()) {
      if (entity is File) {
        count++;
        total += await entity.length();
      }
    }
    return (fileCount: count, totalBytes: total);
  }

  static Future<void> clearAll() async {
    final dir = await _cacheDir();
    if (dir == null || !await dir.exists()) return;
    await for (final entity in dir.list()) {
      if (entity is File) {
        await entity.delete();
      }
    }
  }
}

class OnDeviceOcrService {
  static const _prefKey = 'on_device_ocr_enabled';

  static bool get isPlatformSupported => !kIsWeb && (Platform.isAndroid || Platform.isIOS);

  static Future<bool> isEnabled() async {
    if (!isPlatformSupported) return false;
    final prefs = await SharedPreferences.getInstance();
    return prefs.getBool(_prefKey) ?? true;
  }

  static Future<void> setEnabled(bool enabled) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_prefKey, enabled);
    if (!enabled) {
      await clearTempFiles();
    }
  }

  static Future<void> clearTempFiles() async {
    if (kIsWeb) return;
    final tmp = await getTemporaryDirectory();
    await for (final entity in tmp.list()) {
      if (entity is File && entity.path.contains('mypdf_ocr_')) {
        await entity.delete();
      }
    }
  }

  static Future<String> recognizePngBytes(Uint8List pngBytes) async {
    if (!isPlatformSupported) {
      throw UnsupportedError('On-device OCR is supported on Android & iOS.');
    }
    final enabled = await isEnabled();
    if (!enabled) {
      throw StateError('On-device OCR is currently disabled/uninstalled. Enable it in Settings.');
    }

    final tmp = await getTemporaryDirectory();
    final imgFile = File('${tmp.path}/mypdf_ocr_${DateTime.now().microsecondsSinceEpoch}.png');
    await imgFile.writeAsBytes(pngBytes, flush: true);

    final recognizer = TextRecognizer(script: TextRecognitionScript.latin);
    try {
      final inputImage = InputImage.fromFilePath(imgFile.path);
      final recognized = await recognizer.processImage(inputImage);
      return recognized.text;
    } finally {
      await recognizer.close();
      if (await imgFile.exists()) {
        await imgFile.delete();
      }
    }
  }
}
