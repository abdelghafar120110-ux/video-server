import 'package:dio/dio.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../models/media_models.dart';
import '../services/api_service.dart';
import '../services/native_bridge.dart';

class HomeScreen extends StatefulWidget {
  const HomeScreen({
    super.key,
    required this.serverUrl,
    required this.apiService,
    required this.onDownloadSaved,
    required this.onOpenSettings,
    this.incomingSharedText,
    this.onSharedTextConsumed,
  });

  final String serverUrl;
  final ApiService apiService;
  final Future<void> Function(HistoryItem item) onDownloadSaved;
  final VoidCallback onOpenSettings;
  final String? incomingSharedText;
  final VoidCallback? onSharedTextConsumed;

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  final TextEditingController _urlController = TextEditingController();
  final Map<String, CancelToken> _cancelTokens = {};
  final List<ActiveDownload> _activeDownloads = [];

  MediaPlatform _detectedPlatform = MediaPlatform.other;
  bool _loadingInfo = false;
  String? _error;
  MediaInfo? _mediaInfo;
  bool _showAudioTab = false;

  @override
  void initState() {
    super.initState();
    _urlController.addListener(_onUrlChanged);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _consumeIncomingShare();
    });
  }

  @override
  void didUpdateWidget(covariant HomeScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.incomingSharedText != null &&
        widget.incomingSharedText != oldWidget.incomingSharedText) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        _consumeIncomingShare();
      });
    }
  }

  void _consumeIncomingShare() {
    final shared = widget.incomingSharedText;
    if (shared == null || shared.isEmpty) return;
    final extracted = extractFirstUrl(shared);
    _urlController.text = extracted;
    widget.onSharedTextConsumed?.call();
    if (extracted.startsWith('http')) {
      _fetchInfo();
    }
  }

  void _onUrlChanged() {
    final next = MediaPlatform.detectFromUrl(_urlController.text);
    if (next != _detectedPlatform && mounted) {
      setState(() => _detectedPlatform = next);
    }
  }

  @override
  void dispose() {
    for (final token in _cancelTokens.values) {
      token.cancel();
    }
    _urlController.dispose();
    super.dispose();
  }

  Future<void> _pasteFromClipboard() async {
    final data = await Clipboard.getData(Clipboard.kTextPlain);
    final raw = (data?.text ?? '').trim();
    if (raw.isEmpty) {
      _showSnack('الحافظة فارغة — انسخ رابط الفيديو أولاً');
      return;
    }
    final clean = extractFirstUrl(raw);
    _urlController.text = clean;
    if (clean.startsWith('http')) {
      await _fetchInfo();
    }
  }

  Future<void> _fetchInfo() async {
    FocusScope.of(context).unfocus();
    final raw = _urlController.text.trim();
    if (raw.isEmpty) {
      setState(() => _error = 'يرجى لصق رابط الفيديو أولاً');
      return;
    }
    setState(() {
      _loadingInfo = true;
      _error = null;
      _mediaInfo = null;
      _showAudioTab = false;
    });
    try {
      final info = await widget.apiService.fetchInfo(widget.serverUrl, raw);
      if (mounted) {
        setState(() {
          _mediaInfo = info;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _error = e.toString().replaceFirst('Exception: ', '');
        });
      }
    } finally {
      if (mounted) {
        setState(() => _loadingInfo = false);
      }
    }
  }

  Future<void> _startDownload({
    required String url,
    required String title,
    required String qualityLabel,
    required String kind,
    required String ext,
    required MediaPlatform platform,
    String? thumbnail,
    String fileSuffix = '',
  }) async {
    final id = '${DateTime.now().microsecondsSinceEpoch}';
    final cancelToken = CancelToken();
    final task = ActiveDownload(
      id: id,
      title: title,
      qualityLabel: qualityLabel,
      kind: kind,
      ext: ext,
      platform: platform,
      thumbnail: thumbnail,
    );

    setState(() {
      _cancelTokens[id] = cancelToken;
      _activeDownloads.insert(0, task);
    });

    try {
      final saved = await widget.apiService.downloadAndSave(
        url: url,
        title: title,
        qualityLabel: qualityLabel,
        kind: kind,
        ext: ext,
        platform: platform,
        thumbnail: thumbnail,
        fileSuffix: fileSuffix,
        cancelToken: cancelToken,
        onProgress: (received, total) {
          if (!mounted) return;
          setState(() {
            task.receivedBytes = received;
            task.totalBytes = total;
            task.progress = total > 0 ? (received / total).clamp(0.0, 1.0) : 0.0;
          });
        },
        onSaving: () {
          if (!mounted) return;
          setState(() {
            task.state = DownloadState.saving;
            task.progress = 1.0;
          });
        },
      );
      await widget.onDownloadSaved(saved);
      if (mounted) {
        setState(() {
          task.state = DownloadState.completed;
          task.savedItem = saved;
        });
        _showSnack('تم الحفظ في ${saved.displayPath}');
      }
    } on DioException catch (e) {
      if (CancelToken.isCancel(e)) {
        if (mounted) {
          setState(() => task.state = DownloadState.cancelled);
        }
      } else if (mounted) {
        setState(() {
          task.state = DownloadState.failed;
          task.errorMessage = e.message ?? 'فشل التحميل';
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          task.state = DownloadState.failed;
          task.errorMessage = e.toString().replaceFirst('Exception: ', '');
        });
      }
    } finally {
      _cancelTokens.remove(id);
    }
  }

  Future<void> _downloadAllImages(MediaInfo info) async {
    for (var i = 0; i < info.images.length; i++) {
      final encoded = Uri.encodeQueryComponent(info.images[i]);
      final proxyUrl =
          '${widget.serverUrl}/proxy-image?url=$encoded&name=image_${i + 1}.jpg';
      await _startDownload(
        url: proxyUrl,
        title: info.title,
        qualityLabel: 'صورة ${i + 1} من ${info.images.length}',
        kind: 'image',
        ext: 'jpg',
        platform: info.platform,
        thumbnail: info.images[i],
        fileSuffix: 'img_${i + 1}',
      );
    }
  }

  void _showSnack(String msg) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(msg), behavior: SnackBarBehavior.floating),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Row(
          children: [
            Container(
              width: 34,
              height: 34,
              decoration: BoxDecoration(
                gradient: const LinearGradient(
                  colors: [Color(0xFF7C3AED), Color(0xFF06B6D4)],
                  begin: Alignment.topRight,
                  end: Alignment.bottomLeft,
                ),
                borderRadius: BorderRadius.circular(10),
              ),
              child: const Icon(
                Icons.download_rounded,
                size: 20,
                color: Colors.white,
              ),
            ),
            const SizedBox(width: 10),
            const Text(
              'محمل الفيديوهات',
              style: TextStyle(fontWeight: FontWeight.w800),
            ),
          ],
        ),
        actions: [
          IconButton(
            tooltip: 'إعدادات السيرفر',
            onPressed: widget.onOpenSettings,
            icon: const Icon(Icons.tune_rounded),
          ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
        children: [
          _buildHeroInputCard(),
          const SizedBox(height: 14),
          _buildSupportedPlatformsRow(),
          if (_error != null) ...[
            const SizedBox(height: 16),
            _buildErrorCard(_error!),
          ],
          if (_loadingInfo) ...[
            const SizedBox(height: 28),
            const Center(
              child: Column(
                children: [
                  CircularProgressIndicator(),
                  SizedBox(height: 12),
                  Text(
                    'جاري تحليل الرابط وجلب الجودات المتاحة...',
                    style: TextStyle(color: Colors.white70, fontSize: 13.5),
                  ),
                ],
              ),
            ),
          ],
          if (_mediaInfo != null) ...[
            const SizedBox(height: 18),
            _buildMediaResultCard(_mediaInfo!),
          ],
          if (_activeDownloads.isNotEmpty) ...[
            const SizedBox(height: 22),
            Row(
              children: [
                const Icon(
                  Icons.downloading_rounded,
                  color: Color(0xFF22D3EE),
                  size: 20,
                ),
                const SizedBox(width: 8),
                const Text(
                  'التنزيلات النشطة',
                  style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
                ),
                const Spacer(),
                TextButton(
                  onPressed: () {
                    setState(() {
                      _activeDownloads.removeWhere(
                        (d) =>
                            d.state == DownloadState.completed ||
                            d.state == DownloadState.failed ||
                            d.state == DownloadState.cancelled,
                      );
                    });
                  },
                  child: const Text('إخفاء المكتملة'),
                ),
              ],
            ),
            const SizedBox(height: 8),
            ..._activeDownloads.map(_buildDownloadTaskCard),
          ],
        ],
      ),
    );
  }

  Widget _buildHeroInputCard() {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        gradient: const LinearGradient(
          colors: [Color(0xFF191F36), Color(0xFF121728)],
          begin: Alignment.topRight,
          end: Alignment.bottomLeft,
        ),
        borderRadius: BorderRadius.circular(22),
        border: Border.all(color: Colors.white.withValues(alpha: 0.08)),
        boxShadow: [
          BoxShadow(
            color: const Color(0xFF7C3AED).withValues(alpha: 0.14),
            blurRadius: 24,
            offset: const Offset(0, 10),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Expanded(
                child: Text(
                  'حمّل أي فيديو بدون علامة مائية',
                  style: TextStyle(fontSize: 17, fontWeight: FontWeight.w800),
                ),
              ),
              if (_urlController.text.isNotEmpty)
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 4,
                  ),
                  decoration: BoxDecoration(
                    color: _detectedPlatform.color.withValues(alpha: 0.18),
                    borderRadius: BorderRadius.circular(20),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        _detectedPlatform.icon,
                        size: 14,
                        color: _detectedPlatform.color,
                      ),
                      const SizedBox(width: 4),
                      Text(
                        _detectedPlatform.arabicLabel,
                        style: TextStyle(
                          fontSize: 11.5,
                          fontWeight: FontWeight.w700,
                          color: _detectedPlatform.color,
                        ),
                      ),
                    ],
                  ),
                ),
            ],
          ),
          const SizedBox(height: 6),
          Text(
            'انسخ الرابط والصقه هنا لاختيار الجودة أو تحميل الصوت MP3',
            style: TextStyle(
              fontSize: 12.5,
              color: Colors.white.withValues(alpha: 0.68),
            ),
          ),
          const SizedBox(height: 14),
          TextField(
            controller: _urlController,
            textDirection: TextDirection.ltr,
            keyboardType: TextInputType.url,
            textInputAction: TextInputAction.search,
            onSubmitted: (_) => _fetchInfo(),
            decoration: InputDecoration(
              hintText: 'https://...',
              hintTextDirection: TextDirection.ltr,
              prefixIcon: const Icon(Icons.link_rounded),
              suffixIcon: _urlController.text.isNotEmpty
                  ? IconButton(
                      icon: const Icon(Icons.close_rounded, size: 18),
                      onPressed: () {
                        _urlController.clear();
                        setState(() {
                          _mediaInfo = null;
                          _error = null;
                        });
                      },
                    )
                  : null,
              filled: true,
              fillColor: const Color(0xFF0B0E17),
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(14),
                borderSide: const BorderSide(color: Colors.white12),
              ),
              enabledBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(14),
                borderSide: const BorderSide(color: Colors.white12),
              ),
              focusedBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(14),
                borderSide: const BorderSide(
                  color: Color(0xFF8B5CF6),
                  width: 1.5,
                ),
              ),
            ),
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(
                flex: 2,
                child: SizedBox(
                  height: 48,
                  child: FilledButton.icon(
                    onPressed: _loadingInfo ? null : _fetchInfo,
                    style: FilledButton.styleFrom(
                      backgroundColor: const Color(0xFF7C3AED),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(14),
                      ),
                    ),
                    icon: const Icon(Icons.search_rounded),
                    label: const Text(
                      'جلب الجودات',
                      style: TextStyle(fontWeight: FontWeight.w700),
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: SizedBox(
                  height: 48,
                  child: OutlinedButton.icon(
                    onPressed: _loadingInfo ? null : _pasteFromClipboard,
                    style: OutlinedButton.styleFrom(
                      side: const BorderSide(color: Color(0xFF06B6D4)),
                      foregroundColor: const Color(0xFF22D3EE),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(14),
                      ),
                    ),
                    icon: const Icon(Icons.content_paste_rounded, size: 18),
                    label: const Text(
                      'لصق',
                      style: TextStyle(fontWeight: FontWeight.w700),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildSupportedPlatformsRow() {
    const platforms = [
      MediaPlatform.youtube,
      MediaPlatform.tiktok,
      MediaPlatform.facebook,
      MediaPlatform.instagram,
    ];
    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: platforms
          .map(
            (p) => Expanded(
              child: Container(
                margin: const EdgeInsets.symmetric(horizontal: 3),
                padding: const EdgeInsets.symmetric(vertical: 8),
                decoration: BoxDecoration(
                  color: const Color(0xFF141928),
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(
                    color: p.color.withValues(alpha: 0.25),
                  ),
                ),
                child: Column(
                  children: [
                    Icon(p.icon, color: p.color, size: 18),
                    const SizedBox(height: 3),
                    Text(
                      p.arabicLabel,
                      style: const TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w600,
                        color: Colors.white70,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          )
          .toList(),
    );
  }

  Widget _buildErrorCard(String message) {
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: const Color(0xFF7F1D1D).withValues(alpha: 0.45),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: const Color(0xFFEF4444).withValues(alpha: 0.5)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Icon(Icons.error_outline_rounded, color: Color(0xFFFCA5A5)),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              message,
              style: const TextStyle(color: Color(0xFFFECACA), fontSize: 13.5),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildMediaResultCard(MediaInfo info) {
    final videoQualities = info.qualities.where((q) => !q.isAudio).toList();
    final audioQualities = info.qualities.where((q) => q.isAudio).toList();
    final durationText = formatDuration(info.duration);

    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: const Color(0xFF141928),
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: Colors.white.withValues(alpha: 0.08)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Thumbnail + badges
          ClipRRect(
            borderRadius: BorderRadius.circular(14),
            child: Stack(
              children: [
                AspectRatio(
                  aspectRatio: 16 / 9,
                  child: info.thumbnail != null && info.thumbnail!.isNotEmpty
                      ? Image.network(
                          info.thumbnail!,
                          fit: BoxFit.cover,
                          errorBuilder: (_, _, _) => Container(
                            color: const Color(0xFF1F2740),
                            child: Icon(
                              info.platform.icon,
                              size: 48,
                              color: info.platform.color,
                            ),
                          ),
                        )
                      : Container(
                          color: const Color(0xFF1F2740),
                          child: Icon(
                            info.platform.icon,
                            size: 48,
                            color: info.platform.color,
                          ),
                        ),
                ),
                Positioned(
                  top: 8,
                  right: 8,
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 4,
                    ),
                    decoration: BoxDecoration(
                      color: Colors.black.withValues(alpha: 0.72),
                      borderRadius: BorderRadius.circular(20),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          info.platform.icon,
                          size: 14,
                          color: info.platform.color,
                        ),
                        const SizedBox(width: 4),
                        Text(
                          info.platform.arabicLabel,
                          style: const TextStyle(
                            fontSize: 11.5,
                            fontWeight: FontWeight.w700,
                            color: Colors.white,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                if (info.watermarkFree)
                  Positioned(
                    top: 8,
                    left: 8,
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 4,
                      ),
                      decoration: BoxDecoration(
                        color: const Color(0xFF059669).withValues(alpha: 0.9),
                        borderRadius: BorderRadius.circular(20),
                      ),
                      child: const Text(
                        'بدون علامة مائية',
                        style: TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w700,
                          color: Colors.white,
                        ),
                      ),
                    ),
                  ),
                if (durationText.isNotEmpty)
                  Positioned(
                    bottom: 8,
                    left: 8,
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 3,
                      ),
                      decoration: BoxDecoration(
                        color: Colors.black.withValues(alpha: 0.75),
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: Text(
                        durationText,
                        style: const TextStyle(
                          fontSize: 11.5,
                          fontWeight: FontWeight.w700,
                          color: Colors.white,
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
          const SizedBox(height: 12),
          Text(
            info.title,
            maxLines: 3,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(
              fontSize: 15,
              fontWeight: FontWeight.w700,
              height: 1.35,
            ),
          ),
          if (info.author.isNotEmpty) ...[
            const SizedBox(height: 4),
            Row(
              children: [
                const Icon(
                  Icons.person_outline_rounded,
                  size: 15,
                  color: Colors.white54,
                ),
                const SizedBox(width: 4),
                Text(
                  info.author,
                  style: const TextStyle(fontSize: 12.5, color: Colors.white60),
                ),
              ],
            ),
          ],
          const SizedBox(height: 14),
          if (info.isPhotos) _buildPhotosSection(info),
          if (!info.isPhotos) ...[
            Container(
              padding: const EdgeInsets.all(4),
              decoration: BoxDecoration(
                color: const Color(0xFF0B0E17),
                borderRadius: BorderRadius.circular(14),
              ),
              child: Row(
                children: [
                  Expanded(
                    child: _segmentButton(
                      selected: !_showAudioTab,
                      icon: Icons.videocam_rounded,
                      label: 'فيديو (${videoQualities.length})',
                      onTap: () => setState(() => _showAudioTab = false),
                    ),
                  ),
                  Expanded(
                    child: _segmentButton(
                      selected: _showAudioTab,
                      icon: Icons.audiotrack_rounded,
                      label: 'صوت MP3 (${audioQualities.length})',
                      onTap: () => setState(() => _showAudioTab = true),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 12),
            ...(_showAudioTab ? audioQualities : videoQualities).map(
              (q) => _buildQualityTile(info, q),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildPhotosSection(MediaInfo info) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          'منشور صور (${info.images.length} صورة)',
          style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 14),
        ),
        const SizedBox(height: 8),
        SizedBox(
          height: 110,
          child: ListView.separated(
            scrollDirection: Axis.horizontal,
            itemCount: info.images.length,
            separatorBuilder: (_, _) => const SizedBox(width: 8),
            itemBuilder: (context, idx) {
              final imgUrl = info.images[idx];
              return ClipRRect(
                borderRadius: BorderRadius.circular(12),
                child: SizedBox(
                  width: 90,
                  child: Image.network(
                    imgUrl,
                    fit: BoxFit.cover,
                    errorBuilder: (_, _, _) => Container(
                      color: const Color(0xFF1F2740),
                      child: const Icon(Icons.image_not_supported_rounded),
                    ),
                  ),
                ),
              );
            },
          ),
        ),
        const SizedBox(height: 12),
        if (info.qualities.isNotEmpty) ...[
          ...info.qualities.map((q) => _buildQualityTile(info, q)),
          const SizedBox(height: 6),
        ],
        SizedBox(
          width: double.infinity,
          child: OutlinedButton.icon(
            onPressed: () => _downloadAllImages(info),
            icon: const Icon(Icons.collections_rounded),
            label: Text('تحميل جميع الصور (${info.images.length})'),
          ),
        ),
      ],
    );
  }

  Widget _segmentButton({
    required bool selected,
    required IconData icon,
    required String label,
    required VoidCallback onTap,
  }) {
    return GestureDetector(
      onTap: onTap,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 180),
        padding: const EdgeInsets.symmetric(vertical: 10),
        decoration: BoxDecoration(
          color: selected ? const Color(0xFF7C3AED) : Colors.transparent,
          borderRadius: BorderRadius.circular(11),
        ),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(
              icon,
              size: 17,
              color: selected ? Colors.white : Colors.white60,
            ),
            const SizedBox(width: 6),
            Text(
              label,
              style: TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w700,
                color: selected ? Colors.white : Colors.white60,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildQualityTile(MediaInfo info, QualityOption q) {
    final sizeText = formatBytes(q.filesize);
    final badgeColor = q.isAudio
        ? const Color(0xFF06B6D4)
        : (q.height != null && q.height! >= 1080
            ? const Color(0xFF8B5CF6)
            : const Color(0xFF3B82F6));

    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      decoration: BoxDecoration(
        color: const Color(0xFF0B0E17),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: Colors.white10),
      ),
      child: ListTile(
        contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 2),
        leading: Container(
          width: 44,
          height: 44,
          decoration: BoxDecoration(
            color: badgeColor.withValues(alpha: 0.16),
            borderRadius: BorderRadius.circular(12),
          ),
          alignment: Alignment.center,
          child: Icon(
            q.isAudio ? Icons.audiotrack_rounded : Icons.hd_rounded,
            color: badgeColor,
          ),
        ),
        title: Text(
          q.label,
          style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13.5),
        ),
        subtitle: Text(
          [
            if (q.sublabel.isNotEmpty) q.sublabel,
            if (sizeText.isNotEmpty) '~$sizeText',
          ].join(' • '),
          style: const TextStyle(fontSize: 12, color: Colors.white60),
        ),
        trailing: FilledButton(
          style: FilledButton.styleFrom(
            backgroundColor: badgeColor,
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(10),
            ),
          ),
          onPressed: () {
            _startDownload(
              url: q.downloadUrl,
              title: info.title,
              qualityLabel: q.label,
              kind: q.kind,
              ext: q.ext,
              platform: info.platform,
              thumbnail: info.thumbnail,
              fileSuffix: q.id,
            );
          },
          child: const Text(
            'تحميل',
            style: TextStyle(fontWeight: FontWeight.w700, fontSize: 13),
          ),
        ),
      ),
    );
  }

  Widget _buildDownloadTaskCard(ActiveDownload task) {
    final received = formatBytes(task.receivedBytes);
    final total = task.totalBytes > 0 ? formatBytes(task.totalBytes) : '';
    final percent = (task.progress * 100).round();

    String statusText;
    Color accentColor;
    switch (task.state) {
      case DownloadState.downloading:
        statusText = total.isNotEmpty
            ? '$percent%  •  $received / $total'
            : (received.isNotEmpty ? 'جاري التحميل... $received' : 'جاري التحضير والتنزيل...');
        accentColor = const Color(0xFF22D3EE);
      case DownloadState.saving:
        statusText = 'جاري الحفظ في المعرض...';
        accentColor = const Color(0xFF8B5CF6);
      case DownloadState.completed:
        statusText = 'تم الحفظ بنجاح ✓';
        accentColor = const Color(0xFF10B981);
      case DownloadState.cancelled:
        statusText = 'تم الإلغاء';
        accentColor = Colors.amberAccent;
      case DownloadState.failed:
        statusText = task.errorMessage ?? 'فشل التحميل';
        accentColor = const Color(0xFFEF4444);
    }

    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: const Color(0xFF141928),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: accentColor.withValues(alpha: 0.35)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(
                task.kind == 'audio'
                    ? Icons.audiotrack_rounded
                    : (task.kind == 'image'
                        ? Icons.image_rounded
                        : Icons.videocam_rounded),
                color: accentColor,
                size: 20,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  task.title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontWeight: FontWeight.w700,
                    fontSize: 13.5,
                  ),
                ),
              ),
              if (task.state == DownloadState.downloading)
                IconButton(
                  icon: const Icon(Icons.close_rounded, size: 18),
                  tooltip: 'إلغاء',
                  onPressed: () {
                    _cancelTokens[task.id]?.cancel();
                  },
                ),
            ],
          ),
          const SizedBox(height: 6),
          if (task.state == DownloadState.downloading ||
              task.state == DownloadState.saving)
            ClipRRect(
              borderRadius: BorderRadius.circular(8),
              child: LinearProgressIndicator(
                value: (task.state == DownloadState.downloading &&
                        task.totalBytes <= 0)
                    ? null
                    : task.progress,
                minHeight: 6,
                backgroundColor: Colors.white12,
                color: accentColor,
              ),
            ),
          const SizedBox(height: 6),
          Row(
            children: [
              Expanded(
                child: Text(
                  '${task.qualityLabel} • $statusText',
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 12, color: accentColor),
                ),
              ),
              if (task.state == DownloadState.completed && task.savedItem != null) ...[
                TextButton(
                  onPressed: () => NativeBridge.openFile(
                    uri: task.savedItem!.uri,
                    mimeType: task.savedItem!.mimeType,
                  ),
                  child: const Text('فتح'),
                ),
                TextButton(
                  onPressed: () => NativeBridge.shareFile(
                    uri: task.savedItem!.uri,
                    mimeType: task.savedItem!.mimeType,
                    title: task.savedItem!.title,
                  ),
                  child: const Text('مشاركة'),
                ),
              ],
            ],
          ),
        ],
      ),
    );
  }
}
