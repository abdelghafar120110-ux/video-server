import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:video_downloader/main.dart';
import 'package:video_downloader/models/media_models.dart';

void main() {
  test('extractFirstUrl extracts link from Arabic share text', () {
    expect(
      extractFirstUrl('شوف الفيديو ده https://vm.tiktok.com/ZM1234/ جامد!'),
      'https://vm.tiktok.com/ZM1234/',
    );
  });

  test('MediaPlatform detects all supported platforms', () {
    expect(
      MediaPlatform.detectFromUrl('https://youtu.be/abc123'),
      MediaPlatform.youtube,
    );
    expect(
      MediaPlatform.detectFromUrl('https://www.tiktok.com/@u/video/123'),
      MediaPlatform.tiktok,
    );
    expect(
      MediaPlatform.detectFromUrl('https://fb.watch/xyz/'),
      MediaPlatform.facebook,
    );
    expect(
      MediaPlatform.detectFromUrl('https://www.instagram.com/reel/abc/'),
      MediaPlatform.instagram,
    );
  });

  test('formatDuration and formatBytes format correctly', () {
    expect(formatDuration(125), '2:05');
    expect(formatDuration(3661), '1:01:01');
    expect(formatBytes(1024 * 1024 * 5), '5.0 MB');
  });

  testWidgets('VideoDownloaderApp renders Arabic home screen and tabs',
      (WidgetTester tester) async {
    await tester.pumpWidget(const VideoDownloaderApp());
    await tester.pump();

    expect(find.text('محمل الفيديوهات'), findsOneWidget);
    expect(find.text('جلب الجودات'), findsOneWidget);
    expect(find.text('لصق'), findsOneWidget);
    expect(find.byType(NavigationBar), findsOneWidget);
    expect(find.text('السجل'), findsOneWidget);
    expect(find.text('الإعدادات'), findsOneWidget);
  });
}
