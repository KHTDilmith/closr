package com.beside.app

import android.content.Context
import android.net.wifi.WifiManager
import android.os.Build
import android.os.PowerManager
import android.util.Log

/**
 * Unified Network Locks Controller for Beside.
 * Manages MulticastLock, WifiLock (WIFI_MODE_FULL_LOW_LATENCY / FULL_HIGH_PERF),
 * and WakeLock (PARTIAL_WAKE_LOCK) with strictly idempotent lifecycles.
 *
 * Invariant: Transfer locks (WifiLock + WakeLock) are ONLY held while an active
 * transfer is executing and must NEVER be held while idle.
 */
object NetworkLocksController {
    private const val TAG = "NetworkLocksController"

    private var multicastLock: WifiManager.MulticastLock? = null
    private var wifiLock: WifiManager.WifiLock? = null
    private var wakeLock: PowerManager.WakeLock? = null

    @Synchronized
    fun acquireMulticastLock(context: Context): Boolean {
        try {
            if (multicastLock == null) {
                val wifiManager = context.applicationContext.getSystemService(Context.WIFI_SERVICE) as? WifiManager
                multicastLock = wifiManager?.createMulticastLock("beside:multicast_lock")?.apply {
                    setReferenceCounted(false)
                }
            }
            multicastLock?.let {
                if (it.isHeld) {
                    try {
                        it.release()
                    } catch (_: Exception) {}
                }
                it.acquire()
                Log.d(TAG, "MulticastLock acquired")
            }
            return isMulticastLockHeld()
        } catch (e: Exception) {
            Log.e(TAG, "Failed to acquire MulticastLock: ${e.message}")
            return false
        }
    }

    /**
     * Forces a fresh recreation and acquisition of the WifiManager.MulticastLock.
     * Essential after Wi-Fi reconnect / DHCP events so Android OS Wi-Fi service binds
     * the multicast filter to the newly active wlan0 interface instead of retaining
     * a dead binder token from the pre-connection offline state.
     */
    @Synchronized
    fun refreshMulticastLock(context: Context): Boolean {
        try {
            multicastLock?.let {
                if (it.isHeld) {
                    try {
                        it.release()
                    } catch (_: Exception) {}
                }
            }
        } catch (_: Exception) {}
        multicastLock = null
        return acquireMulticastLock(context)
    }

    @Synchronized
    fun releaseMulticastLock(): Boolean {
        try {
            multicastLock?.let {
                if (it.isHeld) {
                    it.release()
                    Log.d(TAG, "MulticastLock released")
                }
            }
        } catch (e: Exception) {
            Log.e(TAG, "Failed to release MulticastLock: ${e.message}")
        }
        return isMulticastLockHeld()
    }

    @Synchronized
    fun isMulticastLockHeld(): Boolean {
        return multicastLock?.isHeld ?: false
    }

    @Volatile
    var locksEnabled: Boolean = true

    @Synchronized
    fun acquireTransferLocks(context: Context): Boolean {
        if (!locksEnabled) {
            Log.d(TAG, "Transfer locks disabled via locksEnabled=false")
            return false
        }
        try {
            val appContext = context.applicationContext

            // 1. WifiLock (FULL_LOW_LATENCY on API 29+, FULL_HIGH_PERF below 29)
            if (wifiLock == null) {
                val wifiManager = appContext.getSystemService(Context.WIFI_SERVICE) as? WifiManager
                val lockMode = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                    WifiManager.WIFI_MODE_FULL_LOW_LATENCY
                } else {
                    @Suppress("DEPRECATION")
                    WifiManager.WIFI_MODE_FULL_HIGH_PERF
                }
                wifiLock = wifiManager?.createWifiLock(lockMode, "beside:wifi_transfer_lock")?.apply {
                    setReferenceCounted(false)
                }
            }
            wifiLock?.let {
                if (!it.isHeld) {
                    it.acquire()
                    Log.d(TAG, "WifiLock acquired (mode=${if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) "FULL_LOW_LATENCY" else "FULL_HIGH_PERF"})")
                }
            }

            // 2. Partial WakeLock to keep CPU active during screen-off transfer
            if (wakeLock == null) {
                val powerManager = appContext.getSystemService(Context.POWER_SERVICE) as? PowerManager
                wakeLock = powerManager?.newWakeLock(PowerManager.PARTIAL_WAKE_LOCK, "beside:transfer_wakelock")?.apply {
                    setReferenceCounted(false)
                }
            }
            wakeLock?.let {
                if (!it.isHeld) {
                    it.acquire(60 * 60 * 1000L) // 1 hour safety ceiling
                    Log.d(TAG, "Partial WakeLock acquired")
                }
            }

            return areTransferLocksHeld()
        } catch (e: Exception) {
            Log.e(TAG, "Failed to acquire transfer locks: ${e.message}")
            return false
        }
    }

    @Synchronized
    fun releaseTransferLocks(): Boolean {
        try {
            wifiLock?.let {
                if (it.isHeld) {
                    it.release()
                    Log.d(TAG, "WifiLock released")
                }
            }
        } catch (e: Exception) {
            Log.e(TAG, "Failed to release WifiLock: ${e.message}")
        }

        try {
            wakeLock?.let {
                if (it.isHeld) {
                    it.release()
                    Log.d(TAG, "Partial WakeLock released")
                }
            }
        } catch (e: Exception) {
            Log.e(TAG, "Failed to release WakeLock: ${e.message}")
        }

        return areTransferLocksHeld()
    }

    @Synchronized
    fun areTransferLocksHeld(): Boolean {
        val wifiHeld = wifiLock?.isHeld ?: false
        val wakeHeld = wakeLock?.isHeld ?: false
        return wifiHeld || wakeHeld
    }

    @Synchronized
    fun releaseAllLocks() {
        releaseMulticastLock()
        releaseTransferLocks()
        multicastLock = null
        wifiLock = null
        wakeLock = null
        Log.d(TAG, "All network locks released and cleared")
    }
}
