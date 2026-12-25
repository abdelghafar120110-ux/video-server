import 'package:material_ui/material_ui.dart';

import '../models/media_models.dart';
import '../services/native_bridge.dart';

class HistoryScreen extends StatefulWidget {
  const HistoryScreen({
    super.key,
    required this.items,
    required this.onDeleteItem,
    required this.onClearAll,
  });

  final List<HistoryItem> items;
  final Future<void> Function(HistoryItem item) onDeleteItem;
  final Future<void> Function() onClearAll;

  @override
  State<HistoryScreen> createState() => _HistoryScreenState();
}

class _HistoryScreenState extends State<HistoryScreen> {
  String _filter = 'all';

  @override
  Widget build(BuildContext context) {
    final filtered = widget.items.where((item) {
      if (_filter == 'all') return true;
      return item.kind == _filter;
    }).toList();

    return Scaffold(
      appBar: AppBar(
        title: const Text('سجل التنزيلات'),
        actions: [
          if (widget.items.isNotEmpty)
            IconButton(
              tooltip: 'مسح السجل',
              onPressed: () async {
                final confirmed = await showDialog<bool>(
                  context: context,
                  builder: (ctx) => AlertDialog(
                    title: const Text('مسح السجل'),
                    content: const Text(
                      'هل تريد مسح قائمة السجل فقط؟ (الملفات المحفوظة على الهاتف ستظل موجودة)',
                    ),
                    actions: [
                      TextButton(
                        onPressed: () => Navigator.pop(ctx, false),
                        child: const Text('إلغاء'),
                      ),
                      FilledButton(
                        onPressed: () => Navigator.pop(ctx, true),
                        child: const Text('مسح'),
                      ),
                    ],
                  ),
                );
                if (confirmed == true) {
                  await widget.onClearAll();
                }
              },
              icon: const Icon(Icons.delete_sweep_rounded),
            ),
        ],
      ),
      body: Column(
        children: [
          if (widget.items.isNotEmpty)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 12),
              child: Row(
                children: [
                  _filterChip('all', 'الكل (${widget.items.length})'),
                  const SizedBox(width: 8),
                  _filterChip('video', 'فيديو'),
                  const SizedBox(width: 8),
                  _filterChip('audio', 'صوت'),
                  const SizedBox(width: 8),
                  _filterChip('image', 'صور'),
                ],
              ),
            ),
          Expanded(
            child: filtered.isEmpty
                ? Center(
                    child: Padding(
                      padding: const EdgeInsets.all(32),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Container(
                            width: 72,
                            height: 72,
                            decoration: BoxDecoration(
                              color: const Color(0xFF1A2033),
                              borderRadius: BorderRadius.circular(22),
                            ),
                            child: const Icon(
                              Icons.folder_open_rounded,
                              size: 36,
                              color: Color(0xFF8B5CF6),
                            ),
                          ),
                          const SizedBox(height: 16),
                          const Text(
                            'لا توجد تنزيلات هنا بعد',
                            style: TextStyle(
                              fontSize: 17,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                          const SizedBox(height: 6),
                          Text(
                            'أي فيديو أو صوت تحمله سيظهر هنا للفتح والمشاركة بسرعة',
                            textAlign: TextAlign.center,
                            style: TextStyle(
                              fontSize: 13,
                              color: Colors.white.withValues(alpha: 0.65),
                            ),
                          ),
                        ],
                      ),
                    ),
                  )
                : ListView.separated(
                    padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
                    itemCount: filtered.length,
                    separatorBuilder: (_, _) => const SizedBox(height: 10),
                    itemBuilder: (context, index) {
                      final item = filtered[index];
                      return _HistoryCard(
                        item: item,
                        onOpen: () => _open(context, item),
                        onShare: () => _share(context, item),
                        onDelete: () => widget.onDeleteItem(item),
                      );
                    },
                  ),
          ),
        ],
      ),
    );
  }

  Widget _filterChip(String id, String label) {
    final selected = _filter == id;
    return ChoiceChip(
      label: Text(label),
      selected: selected,
      onSelected: (_) => setState(() => _filter = id),
      selectedColor: const Color(0xFF7C3AED),
      backgroundColor: const Color(0xFF141928),
      labelStyle: TextStyle(
        color: selected ? Colors.white : Colors.white70,
        fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
        fontSize: 12.5,
      ),
      side: BorderSide(
        color: selected ? const Color(0xFF8B5CF6) : Colors.white12,
      ),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      showCheckmark: false,
    );
  }

  Future<void> _open(BuildContext context, HistoryItem item) async {
    try {
      await NativeBridge.openFile(uri: item.uri, mimeType: item.mimeType);
    } catch (_) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('تعذر فتح الملف (ربما تم حذفه من الهاتف)')),
        );
      }
    }
  }

  Future<void> _share(BuildContext context, HistoryItem item) async {
    try {
      await NativeBridge.shareFile(
        uri: item.uri,
        mimeType: item.mimeType,
        title: item.title,
      );
    } catch (_) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('تعذر مشاركة الملف')),
        );
      }
    }
  }
}

class _HistoryCard extends StatelessWidget {
  const _HistoryCard({
    required this.item,
    required this.onOpen,
    required this.onShare,
    required this.onDelete,
  });

  final HistoryItem item;
  final VoidCallback onOpen;
  final VoidCallback onShare;
  final VoidCallback onDelete;

  @override
  Widget build(BuildContext context) {
    final sizeText = formatBytes(item.filesize);
    final dt = DateTime.fromMillisecondsSinceEpoch(item.createdAtMs);
    final dateStr =
        '${dt.year}/${dt.month.toString().padLeft(2, '0')}/${dt.day.toString().padLeft(2, '0')}';

    return Material(
      color: const Color(0xFF141928),
      borderRadius: BorderRadius.circular(16),
      child: InkWell(
        borderRadius: BorderRadius.circular(16),
        onTap: onOpen,
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Row(
            children: [
              ClipRRect(
                borderRadius: BorderRadius.circular(12),
                child: SizedBox(
                  width: 66,
                  height: 66,
                  child: item.thumbnail != null && item.thumbnail!.isNotEmpty
                      ? Image.network(
                          item.thumbnail!,
                          fit: BoxFit.cover,
                          errorBuilder: (_, _, _) => _fallbackThumb(),
                        )
                      : _fallbackThumb(),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      item.title,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontWeight: FontWeight.w600,
                        fontSize: 13.5,
                        height: 1.3,
                      ),
                    ),
                    const SizedBox(height: 6),
                    Wrap(
                      spacing: 6,
                      runSpacing: 4,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 8,
                            vertical: 2,
                          ),
                          decoration: BoxDecoration(
                            color: item.platform.color.withValues(alpha: 0.16),
                            borderRadius: BorderRadius.circular(8),
                          ),
                          child: Text(
                            item.platform.arabicLabel,
                            style: TextStyle(
                              fontSize: 11,
                              color: item.platform.color,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ),
                        Text(
                          item.ext.toUpperCase(),
                          style: const TextStyle(
                            fontSize: 11,
                            color: Color(0xFF22D3EE),
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        if (sizeText.isNotEmpty)
                          Text(
                            '• $sizeText',
                            style: const TextStyle(
                              fontSize: 11,
                              color: Colors.white60,
                            ),
                          ),
                        Text(
                          '• $dateStr',
                          style: const TextStyle(
                            fontSize: 11,
                            color: Colors.white54,
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
              Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  IconButton(
                    icon: const Icon(Icons.share_rounded, size: 20),
                    tooltip: 'مشاركة',
                    onPressed: onShare,
                  ),
                  IconButton(
                    icon: const Icon(
                      Icons.delete_outline_rounded,
                      size: 20,
                      color: Color(0xFFFF6B6B),
                    ),
                    tooltip: 'حذف من السجل',
                    onPressed: onDelete,
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _fallbackThumb() {
    final icon = item.kind == 'audio'
        ? Icons.audiotrack_rounded
        : (item.kind == 'image'
            ? Icons.image_rounded
            : Icons.videocam_rounded);
    return Container(
      color: const Color(0xFF1F2740),
      alignment: Alignment.center,
      child: Icon(icon, color: item.platform.color, size: 28),
    );
  }
}
