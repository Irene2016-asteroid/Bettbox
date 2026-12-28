import 'package:bett_box/common/battery_prompt.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  const day = 24 * 60 * 60 * 1000;
  test('never prompts when already whitelisted', () {
    expect(
      shouldPromptBatteryWhitelist(
        ignoringBatteryOptimizations: true,
        lastPromptMs: null,
        nowMs: 100 * day,
      ),
      isFalse,
    );
  });
  test('prompts first time when not whitelisted', () {
    expect(
      shouldPromptBatteryWhitelist(
        ignoringBatteryOptimizations: false,
        lastPromptMs: null,
        nowMs: 100 * day,
      ),
      isTrue,
    );
  });
  test('throttles repeat prompts for a week', () {
    expect(
      shouldPromptBatteryWhitelist(
        ignoringBatteryOptimizations: false,
        lastPromptMs: 100 * day,
        nowMs: 103 * day,
      ),
      isFalse,
    );
    expect(
      shouldPromptBatteryWhitelist(
        ignoringBatteryOptimizations: false,
        lastPromptMs: 100 * day,
        nowMs: 107 * day,
      ),
      isTrue,
    );
  });
  test('clock moving backwards does not re-prompt', () {
    expect(
      shouldPromptBatteryWhitelist(
        ignoringBatteryOptimizations: false,
        lastPromptMs: 100 * day,
        nowMs: 99 * day,
      ),
      isFalse,
    );
  });
}
