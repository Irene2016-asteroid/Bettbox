/// Battery-optimisation whitelist prompt policy.
///
/// Without the whitelist, OEM battery managers (Realme/ColorOS in
/// particular) freeze or kill the VPN process during long lock
/// screens, which is exactly how the tunnel ends up dead on unlock.
/// The settings entry already exists; this only decides when to
/// proactively guide the user to it: never when already
/// whitelisted, and at most once a week after a dismissal so it
/// does not nag on every launch.
const batteryPromptKey = 'battery_prompt_last_ms';
const batteryPromptInterval = Duration(days: 7);

bool shouldPromptBatteryWhitelist({
  required bool ignoringBatteryOptimizations,
  required int? lastPromptMs,
  required int nowMs,
}) {
  if (ignoringBatteryOptimizations) return false;
  if (lastPromptMs == null) return true;
  final elapsed = nowMs - lastPromptMs;
  // Clock moved backwards: do not prompt again right away.
  if (elapsed < 0) return false;
  return elapsed >= batteryPromptInterval.inMilliseconds;
}
