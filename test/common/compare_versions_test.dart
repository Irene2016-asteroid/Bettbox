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
    test('equal versions compare 0, build number breaks ties', () {
      expect(utils.compareVersions('1.20.7-tsubasa.4', '1.20.7-tsubasa.4'), 0);
      expect(
        utils.compareVersions(
          '1.20.7-tsubasa.4+2026122801',
          '1.20.7-tsubasa.4+2026122703',
        ),
        greaterThan(0),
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
