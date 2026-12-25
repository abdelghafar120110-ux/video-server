import 'package:material_ui/material_ui.dart';

import '../models/media_models.dart';
import '../services/api_service.dart';
import '../services/storage_service.dart';

class SettingsScreen extends StatefulWidget {
  const SettingsScreen({
    super.key,
    required this.currentServerUrl,
    required this.apiService,
    required this.onSaveServerUrl,
  });

  final String currentServerUrl;
  final ApiService apiService;
  final Future<String> Function(String url) onSaveServerUrl;

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  late final TextEditingController _controller;
  bool _testing = false;
  ServerStatus? _status;
  String? _error;

  @override
  void initState() {
    super.initState();
    _controller = TextEditingController(text: widget.currentServerUrl);
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  Future<void> _saveAndTest() async {
    FocusScope.of(context).unfocus();
    setState(() {
      _testing = true;
      _error = null;
      _status = null;
    });
    try {
      final savedUrl = await widget.onSaveServerUrl(_controller.text);
      _controller.text = savedUrl;
      final status = await widget.apiService.checkHealth(savedUrl);
      if (mounted) {
        setState(() {
          _status = status;
        });
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('تم الحفظ والاتصال بالسيرفر بنجاح')),
        );
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _error = e.toString().replaceFirst('Exception: ', '');
        });
      }
    } finally {
      if (mounted) {
        setState(() => _testing = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('إعدادات السيرفر')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Container(
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(
              color: const Color(0xFF141928),
              borderRadius: BorderRadius.circular(18),
              border: Border.all(color: Colors.white10),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Row(
                  children: [
                    Icon(Icons.dns_rounded, color: Color(0xFF8B5CF6)),
                    SizedBox(width: 8),
                    Text(
                      'رابط سيرفر video-server',
                      style: TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                Text(
                  'أدخل رابط السيرفر المرفوع على Render أو Railway أو Docker VPS لتفعيل جودة 1080p وتحويل الصوت إلى MP3.',
                  style: TextStyle(
                    fontSize: 13,
                    height: 1.5,
                    color: Colors.white.withValues(alpha: 0.7),
                  ),
                ),
                const SizedBox(height: 14),
                TextField(
                  controller: _controller,
                  textDirection: TextDirection.ltr,
                  keyboardType: TextInputType.url,
                  decoration: InputDecoration(
                    hintText: 'https://video-server.onrender.com',
                    hintTextDirection: TextDirection.ltr,
                    prefixIcon: const Icon(Icons.link_rounded),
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
                      child: FilledButton.icon(
                        onPressed: _testing ? null : _saveAndTest,
                        icon: _testing
                            ? const SizedBox(
                                width: 18,
                                height: 18,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                  color: Colors.white,
                                ),
                              )
                            : const Icon(Icons.verified_rounded),
                        label: Text(
                          _testing ? 'جاري الاختبار...' : 'حفظ واختبار الاتصال',
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    OutlinedButton(
                      onPressed: () {
                        _controller.text = StorageService.defaultServerUrl;
                      },
                      child: const Text('افتراضي'),
                    ),
                  ],
                ),
                if (_status != null) ...[
                  const SizedBox(height: 16),
                  Container(
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: const Color(0xFF064E3B).withValues(alpha: 0.45),
                      borderRadius: BorderRadius.circular(14),
                      border: Border.all(
                        color: const Color(0xFF10B981).withValues(alpha: 0.5),
                      ),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            const Icon(
                              Icons.check_circle_rounded,
                              color: Color(0xFF34D399),
                              size: 20,
                            ),
                            const SizedBox(width: 8),
                            Text(
                              'متصل بنجاح (الإصدار ${_status!.version})',
                              style: const TextStyle(
                                color: Color(0xFF6EE7B7),
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 8),
                        _statusRow(
                          'دعم ffmpeg (1080p و MP3)',
                          _status!.ffmpeg,
                        ),
                        const SizedBox(height: 4),
                        _statusRow(
                          'ملف Cookies لإنستجرام/يوتيوب',
                          _status!.cookiesConfigured,
                        ),
                      ],
                    ),
                  ),
                ],
                if (_error != null) ...[
                  const SizedBox(height: 14),
                  Container(
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: const Color(0xFF7F1D1D).withValues(alpha: 0.45),
                      borderRadius: BorderRadius.circular(14),
                      border: Border.all(
                        color: const Color(0xFFEF4444).withValues(alpha: 0.5),
                      ),
                    ),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Icon(
                          Icons.error_outline_rounded,
                          color: Color(0xFFFCA5A5),
                          size: 20,
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            _error!,
                            style: const TextStyle(
                              color: Color(0xFFFECACA),
                              fontSize: 13,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ],
            ),
          ),
          const SizedBox(height: 16),
          Container(
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(
              color: const Color(0xFF141928),
              borderRadius: BorderRadius.circular(18),
              border: Border.all(color: Colors.white10),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Row(
                  children: [
                    Icon(Icons.folder_rounded, color: Color(0xFF22D3EE)),
                    SizedBox(width: 8),
                    Text(
                      'أماكن حفظ الملفات',
                      style: TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                _pathRow(Icons.videocam_rounded, 'الفيديوهات', 'Movies / VideoDownloader'),
                const SizedBox(height: 6),
                _pathRow(Icons.audiotrack_rounded, 'الصوتيات MP3', 'Music / VideoDownloader'),
                const SizedBox(height: 6),
                _pathRow(Icons.image_rounded, 'الصور', 'Pictures / VideoDownloader'),
              ],
            ),
          ),
          const SizedBox(height: 16),
          Container(
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(
              color: const Color(0xFF141928),
              borderRadius: BorderRadius.circular(18),
              border: Border.all(color: Colors.white10),
            ),
            child: const Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Icon(Icons.tips_and_updates_rounded, color: Color(0xFFF59E0B)),
                    SizedBox(width: 8),
                    Text(
                      'طريقة الاستخدام السريع',
                      style: TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ],
                ),
                SizedBox(height: 8),
                Text(
                  '• انسخ رابط أي فيديو من يوتيوب أو تيك توك أو فيسبوك أو إنستجرام واضغط زر "لصق".\n'
                  '• يمكنك أيضاً الضغط على "مشاركة" داخل التطبيق واختيار "محمل الفيديوهات" مباشرة!\n'
                  '• فيديوهات تيك توك يتم تحميلها تلقائياً بدون علامة مائية.',
                  style: TextStyle(fontSize: 13, height: 1.65, color: Colors.white70),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _statusRow(String label, bool enabled) {
    return Row(
      children: [
        Icon(
          enabled ? Icons.check_rounded : Icons.info_outline_rounded,
          size: 16,
          color: enabled ? const Color(0xFF34D399) : Colors.amberAccent,
        ),
        const SizedBox(width: 6),
        Expanded(
          child: Text(
            '$label: ${enabled ? "مفعّل" : "غير مفعّل"}',
            style: const TextStyle(fontSize: 12.5, color: Colors.white),
          ),
        ),
      ],
    );
  }

  Widget _pathRow(IconData icon, String label, String path) {
    return Row(
      children: [
        Icon(icon, size: 18, color: Colors.white60),
        const SizedBox(width: 8),
        Text(
          '$label:',
          style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 13),
        ),
        const SizedBox(width: 8),
        Expanded(
          child: Text(
            path,
            textDirection: TextDirection.ltr,
            style: const TextStyle(fontSize: 12.5, color: Color(0xFF22D3EE)),
          ),
        ),
      ],
    );
  }
}
