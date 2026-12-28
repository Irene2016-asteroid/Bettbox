import 'package:bett_box/common/updater.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final assets = [
    {
      'name': 'Bettbox-1.20.7-tsubasa.7-android-arm64-v8a.apk',
      'browser_download_url': 'https://example.com/apk',
    },
    {
      'name': 'Bettbox-1.20.7-tsubasa.7-windows-amd64-setup.exe',
      'browser_download_url': 'https://example.com/setup',
    },
    {
      'name': 'Bettbox-windows-amd64-portable.zip',
      'browser_download_url': 'https://example.com/zip',
    },
    {
      'name': 'sha256sums.txt',
      'browser_download_url': 'https://example.com/sums',
    },
  ];

  test('android arm64 asset matched by suffix', () {
    expect(
      AppUpdater.pickAssetUrl(assets, 'android-arm64-v8a.apk'),
      'https://example.com/apk',
    );
  });

  test('windows setup asset matched by suffix', () {
    expect(
      AppUpdater.pickAssetUrl(assets, 'windows-amd64-setup.exe'),
      'https://example.com/setup',
    );
  });

  test('portable zip not matched as setup', () {
    expect(AppUpdater.pickAssetUrl(assets, 'windows-arm64-setup.exe'), isNull);
  });

  test('empty and malformed assets return null', () {
    expect(AppUpdater.pickAssetUrl([], 'android-arm64-v8a.apk'), isNull);
    expect(
      AppUpdater.pickAssetUrl([
        'junk',
        {'name': 42},
        {'name': 'x-android-arm64-v8a.apk'},
      ], 'android-arm64-v8a.apk'),
      isNull,
    );
  });
}
