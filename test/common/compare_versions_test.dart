import 'package:bett_box/common/utils.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('compareVersions tsubasa fork suffix', () {
    test('tsubasa.N increment is newer', () {
      expect(
        utils.compareVersions('1.20.7-tsubasa.4', '1.20.7-tsubasa.3'),
        greaterThan(0),
      );
      expect(
        utils.compareVersions('1.20.7-tsubasa.3', '1.20.7-tsubasa.4'),
        lessThan(0),
      );
    });
    test('upstream bump beats any tsubasa.N', () {
      expect(
        utils.compareVersions('1.20.8-tsubasa.1', '1.20.7-tsubasa.9'),
        greaterThan(0),
      );
      expect(
        utils.compareVersions('1.21.0', '1.20.7-tsubasa.9'),
        greaterThan(0),
      );
    });
    test('equal versions compare 0 regardless of v prefix and +build', () {
      expect(utils.compareVersions('1.20.7-tsubasa.4', '1.20.7-tsubasa.4'), 0);
      // Installed .5 must not be prompted to update to .5 again.
      expect(
        utils.compareVersions(
          '1.20.7-tsubasa.5+2026122802',
          'v1.20.7-tsubasa.5',
        ),
        0,
      );
      expect(
        utils.compareVersions(
          'v1.20.7-tsubasa.5',
          '1.20.7-tsubasa.5+2026122802',
        ),
        0,
      );
      expect(
        utils.compareVersions(
          '1.20.7-tsubasa.5+2026122899',
          '1.20.7-tsubasa.5+2026122802',
        ),
        0,
      );
    });
    test('next tsubasa.N still detected with v prefix and +build', () {
      expect(
        utils.compareVersions('v1.20.7-tsubasa.6', '1.20.7-tsubasa.5'),
        greaterThan(0),
      );
      expect(
        utils.compareVersions(
          'v1.20.7-tsubasa.6',
          '1.20.7-tsubasa.5+2026122802',
        ),
        greaterThan(0),
      );
      expect(
        utils.compareVersions(
          '1.20.7-tsubasa.5+2026122802',
          'v1.20.7-tsubasa.6',
        ),
        lessThan(0),
      );
    });
    test('plain and pre-release tags do not throw', () {
      expect(utils.compareVersions('1.20.7', '1.20.7-tsubasa.1'), lessThan(0));
      expect(
        utils.compareVersions('1.20.8-pre1', '1.20.7-tsubasa.4'),
        greaterThan(0),
      );
    });
  });
}
