package com.appshub.bettbox.modules

import android.content.Context
import android.os.PowerManager
import android.util.Log

/**
 * Short partial wake lock for the wake-up self-heal window only.
 *
 * Deliberately NOT held for the whole VPN session: a permanent
 * partial wake lock defeats Doze/CPU suspend and drains battery,
 * and OEM freezers can still freeze the process anyway. Holding
 * 60s on screen-on/unlock/sticky-restart is enough for the core
 * to rebuild the tsubasa session (pre-dial budget 40s) even if
 * the user immediately re-locks or the OEM tries to re-freeze.
 * The timeout releases it automatically; nothing to leak.
 */
object RecoveryWakeLock {
    private const val TAG = "RecoveryWakeLock"
    private var wakeLock: PowerManager.WakeLock? = null

    @Synchronized
    fun hold(context: Context, timeoutMs: Long = 60_000L) {
        runCatching {
            val pm = context.getSystemService(PowerManager::class.java) ?: return
            val lock = wakeLock ?: pm.newWakeLock(
                PowerManager.PARTIAL_WAKE_LOCK,
                "Bettbox:WakeHeal"
            ).apply { setReferenceCounted(false) }.also { wakeLock = it }
            lock.acquire(timeoutMs)
            Log.i(TAG, "holding recovery wake lock for ${timeoutMs}ms")
        }.onFailure {
            Log.w(TAG, "acquire failed: ${it.message}")
        }
    }
}
