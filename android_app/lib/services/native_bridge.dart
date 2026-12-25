import 'package:flutter/services.dart';

class NativeBridge {
  NativeBridge._();

  static const MethodChannel _channel = MethodChannel('com.videodownloader/native');

  static void listenForSharedText(void Function(String text) onShared) {
    _channel.setMethodCallHandler((call) async {
      if (call.method == 'onSharedText' && call.arguments is String) {
        final text = (call.arguments as String).trim();
        if (text.isNotEmpty) {
          onShared(text);
        }
      }
    });
  }

  static Future<String?> getInitialSharedText() async {
    try {
      final result = await _channel.invokeMethod<String>('getInitialSharedText');
      if (result != null && result.trim().isNotEmpty) {
        return result.trim();
      }
    } catch (_) {}
    return null;
  }

  static Future<Map<String, String>> saveToPublicStorage({
    required String tempPath,
    required String fileName,
    required String mimeType,
    required String kind,
  }) async {
    final result = await _channel.invokeMapMethod<String, dynamic>(
      'saveToPublicStorage',
      {
        'tempPath': tempPath,
        'fileName': fileName,
        'mimeType': mimeType,
        'kind': kind,
      },
    );
    return {
      'uri': (result?['uri'] ?? '').toString(),
      'displayPath': (result?['displayPath'] ?? fileName).toString(),
    };
  }

  static Future<void> openFile({
    required String uri,
    required String mimeType,
  }) async {
    await _channel.invokeMethod('openFile', {
      'uri': uri,
      'mimeType': mimeType,
    });
  }

  static Future<void> shareFile({
    required String uri,
    required String mimeType,
    String title = 'مشاركة الملف',
  }) async {
    await _channel.invokeMethod('shareFile', {
      'uri': uri,
      'mimeType': mimeType,
      'title': title,
    });
  }

  static Future<void> deleteMedia(String uri) async {
    try {
      await _channel.invokeMethod('deleteMedia', {'uri': uri});
    } catch (_) {}
  }
}
