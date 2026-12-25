import 'dart:io';

import 'package:dio/dio.dart';
import 'package:path_provider/path_provider.dart';

import '../models/media_models.dart';
import 'native_bridge.dart';

class ApiService {
  ApiService()
      : _dio = Dio(
          BaseOptions(
            connectTimeout: const Duration(seconds: 25),
            receiveTimeout: const Duration(minutes: 10),
            sendTimeout: const Duration(seconds: 30),
          ),
        );

  final Dio _dio;

  Future<ServerStatus> checkHealth(String serverUrl) async {
    final res = await _dio.get<Map<String, dynamic>>(
      '$serverUrl/',
      options: Options(receiveTimeout: const Duration(seconds: 20)),
    );
    final data = res.data;
    if (data == null) {
      throw Exception('رد غير صالح من السيرفر');
    }
    return ServerStatus.fromJson(data);
  }

  Future<MediaInfo> fetchInfo(String serverUrl, String rawUrl) async {
    final cleanUrl = extractFirstUrl(rawUrl);
    if (cleanUrl.isEmpty || !cleanUrl.startsWith('http')) {
      throw Exception('يرجى لصق رابط فيديو صحيح يبدأ بـ http أو https');
    }

    try {
      final res = await _dio.post<Map<String, dynamic>>(
        '$serverUrl/info',
        data: {'url': cleanUrl},
        options: Options(receiveTimeout: const Duration(seconds: 60)),
      );
      final data = res.data;
      if (data == null) {
        throw Exception('لم يُرجع السيرفر بيانات للفيديو');
      }
      return MediaInfo.fromJson(data);
    } on DioException catch (e) {
      if (e.response?.statusCode == 404) {
        // Backwards compatibility with older v1 video-server deployments
        return _fetchInfoLegacy(serverUrl, cleanUrl);
      }
      throw Exception(_extractErrorMessage(e));
    }
  }

  Future<MediaInfo> _fetchInfoLegacy(String serverUrl, String cleanUrl) async {
    final res = await _dio.post<Map<String, dynamic>>(
      '$serverUrl/download',
      data: {'url': cleanUrl, 'quality': 'best'},
      options: Options(receiveTimeout: const Duration(seconds: 60)),
    );
    final data = res.data;
    if (data == null) {
      throw Exception('لم يُرجع السيرفر بيانات للفيديو');
    }
    final title = (data['title'] ?? 'فيديو').toString();
    final type = (data['type'] ?? 'video').toString();
    final images = (data['images'] as List<dynamic>? ?? [])
        .map((e) => e.toString())
        .toList();
    final encoded = Uri.encodeQueryComponent(cleanUrl);
    return MediaInfo(
      platform: MediaPlatform.detectFromUrl(cleanUrl),
      type: type,
      title: title,
      sourceUrl: cleanUrl,
      watermarkFree: true,
      images: images,
      audioUrl: data['audioUrl']?.toString(),
      videoUrl: data['videoUrl']?.toString(),
      downloadUrl: data['downloadUrl']?.toString(),
      qualities: type == 'photos'
          ? []
          : [
              QualityOption(
                id: 'best',
                label: 'أعلى جودة متاحة',
                sublabel: 'فيديو MP4',
                ext: 'mp4',
                kind: 'video',
                downloadUrl: (data['downloadUrl'] ??
                        '$serverUrl/file?url=$encoded&quality=best')
                    .toString(),
              ),
              QualityOption(
                id: 'hd',
                label: '720p HD',
                sublabel: 'جودة عالية متوسطة الحجم',
                ext: 'mp4',
                kind: 'video',
                height: 720,
                downloadUrl: '$serverUrl/file?url=$encoded&quality=hd',
              ),
              QualityOption(
                id: 'audio',
                label: 'صوت فقط (MP3)',
                sublabel: 'استخراج الصوت',
                ext: 'mp3',
                kind: 'audio',
                downloadUrl: '$serverUrl/file?url=$encoded&quality=audio',
              ),
            ],
    );
  }

  Future<HistoryItem> downloadAndSave({
    required String url,
    required String title,
    required String qualityLabel,
    required String kind,
    required String ext,
    required MediaPlatform platform,
    required CancelToken cancelToken,
    required void Function(int received, int total) onProgress,
    required void Function() onSaving,
    String? thumbnail,
    String fileSuffix = '',
  }) async {
    final tempDir = await getTemporaryDirectory();
    final tempFileName =
        'vdl_${DateTime.now().microsecondsSinceEpoch}.$ext';
    final tempPath = '${tempDir.path}/$tempFileName';
    final file = File(tempPath);

    try {
      await _dio.download(
        url,
        tempPath,
        cancelToken: cancelToken,
        onReceiveProgress: onProgress,
        options: Options(
          followRedirects: true,
          receiveTimeout: const Duration(minutes: 10),
        ),
      );

      if (!await file.exists() || await file.length() == 0) {
        throw Exception('فشل التحميل: الملف فارغ');
      }

      onSaving();
      final size = await file.length();
      final mimeType = kind == 'audio'
          ? 'audio/mpeg'
          : (kind == 'image' ? 'image/jpeg' : 'video/mp4');
      final finalName = buildSafeFileName(title, ext, suffix: fileSuffix);

      final saved = await NativeBridge.saveToPublicStorage(
        tempPath: tempPath,
        fileName: finalName,
        mimeType: mimeType,
        kind: kind,
      );

      return HistoryItem(
        id: '${DateTime.now().microsecondsSinceEpoch}',
        title: title,
        platform: platform,
        qualityLabel: qualityLabel,
        kind: kind,
        ext: ext,
        uri: saved['uri'] ?? '',
        displayPath: saved['displayPath'] ?? finalName,
        createdAtMs: DateTime.now().millisecondsSinceEpoch,
        thumbnail: thumbnail,
        filesize: size,
      );
    } on DioException catch (e) {
      if (await file.exists()) {
        await file.delete();
      }
      if (CancelToken.isCancel(e)) {
        rethrow;
      }
      throw Exception(_extractErrorMessage(e));
    } catch (_) {
      if (await file.exists()) {
        await file.delete();
      }
      rethrow;
    }
  }

  String _extractErrorMessage(DioException e) {
    final data = e.response?.data;
    if (data is Map && data['detail'] != null) {
      return data['detail'].toString();
    }
    if (e.type == DioExceptionType.connectionTimeout ||
        e.type == DioExceptionType.receiveTimeout ||
        e.type == DioExceptionType.sendTimeout) {
      return 'انتهت مهلة الاتصال بالسيرفر، تأكد من أن السيرفر يعمل وحاول مجدداً';
    }
    if (e.type == DioExceptionType.connectionError) {
      return 'تعذر الاتصال بالسيرفر، تحقق من الإنترنت ورابط السيرفر في الإعدادات';
    }
    return e.message ?? 'حدث خطأ غير متوقع';
  }
}
