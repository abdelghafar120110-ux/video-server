import 'package:material_ui/material_ui.dart';

enum MediaPlatform {
  youtube,
  tiktok,
  facebook,
  instagram,
  other;

  static MediaPlatform fromString(String? value) {
    switch ((value ?? '').toLowerCase()) {
      case 'youtube':
        return MediaPlatform.youtube;
      case 'tiktok':
        return MediaPlatform.tiktok;
      case 'facebook':
        return MediaPlatform.facebook;
      case 'instagram':
        return MediaPlatform.instagram;
      default:
        return MediaPlatform.other;
    }
  }

  static MediaPlatform detectFromUrl(String rawUrl) {
    final lower = rawUrl.toLowerCase();
    if (lower.contains('youtube.com') || lower.contains('youtu.be')) {
      return MediaPlatform.youtube;
    }
    if (lower.contains('tiktok.com')) {
      return MediaPlatform.tiktok;
    }
    if (lower.contains('facebook.com') ||
        lower.contains('fb.watch') ||
        lower.contains('fb.com')) {
      return MediaPlatform.facebook;
    }
    if (lower.contains('instagram.com') ||
        lower.contains('instagr.am') ||
        lower.contains('ig.me')) {
      return MediaPlatform.instagram;
    }
    return MediaPlatform.other;
  }

  String get arabicLabel {
    switch (this) {
      case MediaPlatform.youtube:
        return 'يوتيوب';
      case MediaPlatform.tiktok:
        return 'تيك توك';
      case MediaPlatform.facebook:
        return 'فيسبوك';
      case MediaPlatform.instagram:
        return 'إنستجرام';
      case MediaPlatform.other:
        return 'رابط فيديو';
    }
  }

  Color get color {
    switch (this) {
      case MediaPlatform.youtube:
        return const Color(0xFFFF3D57);
      case MediaPlatform.tiktok:
        return const Color(0xFF00F2EA);
      case MediaPlatform.facebook:
        return const Color(0xFF3B82F6);
      case MediaPlatform.instagram:
        return const Color(0xFFE1306C);
      case MediaPlatform.other:
        return const Color(0xFF8B5CF6);
    }
  }

  IconData get icon {
    switch (this) {
      case MediaPlatform.youtube:
        return Icons.play_circle_fill_rounded;
      case MediaPlatform.tiktok:
        return Icons.music_video_rounded;
      case MediaPlatform.facebook:
        return Icons.facebook_rounded;
      case MediaPlatform.instagram:
        return Icons.camera_alt_rounded;
      case MediaPlatform.other:
        return Icons.link_rounded;
    }
  }
}

class QualityOption {
  const QualityOption({
    required this.id,
    required this.label,
    required this.sublabel,
    required this.ext,
    required this.kind,
    required this.downloadUrl,
    this.height,
    this.filesize,
  });

  final String id;
  final String label;
  final String sublabel;
  final String ext;
  final String kind; // video | audio
  final String downloadUrl;
  final int? height;
  final int? filesize;

  bool get isAudio => kind == 'audio';

  factory QualityOption.fromJson(Map<String, dynamic> json) {
    return QualityOption(
      id: (json['id'] ?? 'best').toString(),
      label: (json['label'] ?? 'أفضل جودة').toString(),
      sublabel: (json['sublabel'] ?? '').toString(),
      ext: (json['ext'] ?? 'mp4').toString(),
      kind: (json['kind'] ?? 'video').toString(),
      downloadUrl: (json['downloadUrl'] ?? '').toString(),
      height: json['height'] is int
          ? json['height'] as int
          : int.tryParse('${json['height'] ?? ''}'),
      filesize: json['filesize'] is int
          ? json['filesize'] as int
          : int.tryParse('${json['filesize'] ?? ''}'),
    );
  }
}

class MediaInfo {
  const MediaInfo({
    required this.platform,
    required this.type,
    required this.title,
    required this.sourceUrl,
    required this.watermarkFree,
    required this.qualities,
    required this.images,
    this.author = '',
    this.thumbnail,
    this.duration,
    this.audioUrl,
    this.videoUrl,
    this.downloadUrl,
  });

  final MediaPlatform platform;
  final String type; // video | photos
  final String title;
  final String author;
  final String? thumbnail;
  final int? duration;
  final String sourceUrl;
  final bool watermarkFree;
  final List<QualityOption> qualities;
  final List<String> images;
  final String? audioUrl;
  final String? videoUrl;
  final String? downloadUrl;

  bool get isPhotos => type == 'photos' && images.isNotEmpty;

  factory MediaInfo.fromJson(Map<String, dynamic> json) {
    final rawQualities = (json['qualities'] as List<dynamic>? ?? [])
        .whereType<Map<String, dynamic>>()
        .map(QualityOption.fromJson)
        .toList();

    final rawImages = (json['images'] as List<dynamic>? ?? [])
        .map((e) => e.toString())
        .where((e) => e.isNotEmpty)
        .toList();

    final sourceUrl = (json['sourceUrl'] ?? '').toString();
    final detectedPlatform = json['platform'] != null
        ? MediaPlatform.fromString(json['platform'].toString())
        : MediaPlatform.detectFromUrl(sourceUrl);

    return MediaInfo(
      platform: detectedPlatform,
      type: (json['type'] ?? 'video').toString(),
      title: (json['title'] ?? 'فيديو').toString(),
      author: (json['author'] ?? '').toString(),
      thumbnail: json['thumbnail']?.toString(),
      duration: json['duration'] is int
          ? json['duration'] as int
          : int.tryParse('${json['duration'] ?? ''}'),
      sourceUrl: sourceUrl,
      watermarkFree: json['watermarkFree'] == true,
      qualities: rawQualities,
      images: rawImages,
      audioUrl: json['audioUrl']?.toString(),
      videoUrl: json['videoUrl']?.toString(),
      downloadUrl: json['downloadUrl']?.toString(),
    );
  }
}

class ServerStatus {
  const ServerStatus({
    required this.ok,
    required this.version,
    required this.ffmpeg,
    required this.cookiesConfigured,
    required this.features,
  });

  final bool ok;
  final String version;
  final bool ffmpeg;
  final bool cookiesConfigured;
  final List<String> features;

  factory ServerStatus.fromJson(Map<String, dynamic> json) {
    return ServerStatus(
      ok: json['status'] == 'ok',
      version: (json['version'] ?? '1.0').toString(),
      ffmpeg: json['ffmpeg'] == true,
      cookiesConfigured: json['cookiesConfigured'] == true,
      features: (json['features'] as List<dynamic>? ?? [])
          .map((e) => e.toString())
          .toList(),
    );
  }
}

class HistoryItem {
  const HistoryItem({
    required this.id,
    required this.title,
    required this.platform,
    required this.qualityLabel,
    required this.kind,
    required this.ext,
    required this.uri,
    required this.displayPath,
    required this.createdAtMs,
    this.thumbnail,
    this.filesize,
  });

  final String id;
  final String title;
  final MediaPlatform platform;
  final String qualityLabel;
  final String kind; // video | audio | image
  final String ext;
  final String uri;
  final String displayPath;
  final int createdAtMs;
  final String? thumbnail;
  final int? filesize;

  String get mimeType {
    switch (kind) {
      case 'audio':
        return 'audio/mpeg';
      case 'image':
        return 'image/jpeg';
      default:
        return 'video/mp4';
    }
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'title': title,
        'platform': platform.name,
        'qualityLabel': qualityLabel,
        'kind': kind,
        'ext': ext,
        'uri': uri,
        'displayPath': displayPath,
        'createdAtMs': createdAtMs,
        'thumbnail': thumbnail,
        'filesize': filesize,
      };

  factory HistoryItem.fromJson(Map<String, dynamic> json) {
    return HistoryItem(
      id: (json['id'] ?? '').toString(),
      title: (json['title'] ?? 'ملف').toString(),
      platform: MediaPlatform.fromString(json['platform']?.toString()),
      qualityLabel: (json['qualityLabel'] ?? '').toString(),
      kind: (json['kind'] ?? 'video').toString(),
      ext: (json['ext'] ?? 'mp4').toString(),
      uri: (json['uri'] ?? '').toString(),
      displayPath: (json['displayPath'] ?? '').toString(),
      createdAtMs: (json['createdAtMs'] is int)
          ? json['createdAtMs'] as int
          : DateTime.now().millisecondsSinceEpoch,
      thumbnail: json['thumbnail']?.toString(),
      filesize: json['filesize'] is int
          ? json['filesize'] as int
          : int.tryParse('${json['filesize'] ?? ''}'),
    );
  }
}

enum DownloadState { downloading, saving, completed, failed, cancelled }

class ActiveDownload {
  ActiveDownload({
    required this.id,
    required this.title,
    required this.qualityLabel,
    required this.kind,
    required this.ext,
    required this.platform,
    this.thumbnail,
    this.progress = 0,
    this.receivedBytes = 0,
    this.totalBytes = -1,
    this.state = DownloadState.downloading,
    this.errorMessage,
    this.savedItem,
  });

  final String id;
  final String title;
  final String qualityLabel;
  final String kind;
  final String ext;
  final MediaPlatform platform;
  final String? thumbnail;
  double progress;
  int receivedBytes;
  int totalBytes;
  DownloadState state;
  String? errorMessage;
  HistoryItem? savedItem;
}

String extractFirstUrl(String input) {
  final trimmed = input.trim();
  final match = RegExp(r'https?://[^\s<>"]+').firstMatch(trimmed);
  if (match != null) {
    return match.group(0)!.replaceAll(RegExp(r'[.,);!]+$'), '');
  }
  return trimmed;
}

String formatBytes(int? bytes) {
  if (bytes == null || bytes <= 0) return '';
  if (bytes < 1024) return '$bytes B';
  final kb = bytes / 1024;
  if (kb < 1024) return '${kb.toStringAsFixed(0)} KB';
  final mb = kb / 1024;
  if (mb < 1024) return '${mb.toStringAsFixed(1)} MB';
  final gb = mb / 1024;
  return '${gb.toStringAsFixed(2)} GB';
}

String formatDuration(int? seconds) {
  if (seconds == null || seconds <= 0) return '';
  final h = seconds ~/ 3600;
  final m = (seconds % 3600) ~/ 60;
  final s = seconds % 60;
  final mm = m.toString().padLeft(h > 0 ? 2 : 1, '0');
  final ss = s.toString().padLeft(2, '0');
  if (h > 0) return '$h:$mm:$ss';
  return '$mm:$ss';
}

String buildSafeFileName(String title, String ext, {String suffix = ''}) {
  final cleaned = title
      .replaceAll(RegExp(r'[\\/:*?"<>|\r\n\t]+'), ' ')
      .replaceAll(RegExp(r'\s+'), ' ')
      .trim();
  final truncated = cleaned.length > 60 ? cleaned.substring(0, 60).trim() : cleaned;
  final base = truncated.isEmpty ? 'video_${DateTime.now().millisecondsSinceEpoch}' : truncated;
  final fullSuffix = suffix.isEmpty ? '' : '_$suffix';
  return '$base$fullSuffix.$ext';
}
