import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import '../models/media_models.dart';

class StorageService {
  static const String defaultServerUrl = 'https://video-server-eight.vercel.app';
  static const String _keyServerUrl = 'server_url';
  static const String _keyHistory = 'download_history_v1';

  Future<String> getServerUrl() async {
    final prefs = await SharedPreferences.getInstance();
    final saved = (prefs.getString(_keyServerUrl) ?? '').trim();
    return saved.isEmpty ? defaultServerUrl : _normalize(saved);
  }

  Future<String> setServerUrl(String url) async {
    final normalized = _normalize(url);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_keyServerUrl, normalized);
    return normalized;
  }

  Future<List<HistoryItem>> loadHistory() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_keyHistory);
    if (raw == null || raw.isEmpty) return [];
    try {
      final list = jsonDecode(raw) as List<dynamic>;
      return list
          .whereType<Map<String, dynamic>>()
          .map(HistoryItem.fromJson)
          .toList();
    } catch (_) {
      return [];
    }
  }

  Future<void> saveHistory(List<HistoryItem> items) async {
    final prefs = await SharedPreferences.getInstance();
    final encoded = jsonEncode(items.take(100).map((e) => e.toJson()).toList());
    await prefs.setString(_keyHistory, encoded);
  }

  String _normalize(String url) {
    var trimmed = url.trim();
    if (trimmed.isEmpty) return defaultServerUrl;
    if (!trimmed.startsWith('http://') && !trimmed.startsWith('https://')) {
      trimmed = 'https://$trimmed';
    }
    while (trimmed.endsWith('/')) {
      trimmed = trimmed.substring(0, trimmed.length - 1);
    }
    return trimmed;
  }
}
