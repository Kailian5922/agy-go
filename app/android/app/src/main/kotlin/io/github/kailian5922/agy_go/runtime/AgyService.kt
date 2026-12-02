package io.github.kailian5922.agy_go.runtime

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.Context
import android.content.Intent
import android.content.pm.ServiceInfo
import android.net.wifi.WifiManager
import android.os.Build
import android.os.IBinder
import android.os.PowerManager
import io.github.kailian5922.agy_go.MainActivity
import io.github.kailian5922.agy_go.R

/**
 * ForegroundService keeping the on-device `agy acp` engine (and active SSH turns) alive when
 * the user switches apps or turns off the screen during a long agent turn.
 *
 * Acquires a non-reference-counted `PARTIAL_WAKE_LOCK` + low-latency `WifiLock` strictly while
 * at least one model turn is actively running, and releases both immediately once idle so standby
 * battery consumption stays minimal.
 */
class AgyService : Service() {

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        if (intent == null) {
            // Do not keep a zombie foreground notification after OS process kill/restart.
            releaseActiveTurnLocks()
            stopSelf()
            return START_NOT_STICKY
        }
        when (intent.action) {
            ACTION_STOP -> {
                synchronized(lockGuard) {
                    runtimeRunning = false
                    turnActive = false
                    phoneControlActive = false
                    releaseActiveTurnLocksLocked()
                }
                RuntimeController.get(applicationContext).stop()
                stopForeground(STOP_FOREGROUND_REMOVE)
                stopSelf()
                return START_NOT_STICKY
            }
            else -> {
                ensureChannel()
                val text = intent.getStringExtra(EXTRA_TEXT) ?: DEFAULT_RUNTIME_TEXT
                val notification = buildNotification(text)
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.UPSIDE_DOWN_CAKE) {
                    startForeground(
                        NOTIFICATION_ID,
                        notification,
                        ServiceInfo.FOREGROUND_SERVICE_TYPE_SPECIAL_USE,
                    )
                } else if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                    startForeground(
                        NOTIFICATION_ID,
                        notification,
                        ServiceInfo.FOREGROUND_SERVICE_TYPE_DATA_SYNC,
                    )
                } else {
                    startForeground(NOTIFICATION_ID, notification)
                }
                return START_STICKY
            }
        }
    }

    override fun onTimeout(startId: Int, fgsType: Int) {
        synchronized(lockGuard) {
            turnActive = false
            phoneControlActive = false
            releaseActiveTurnLocksLocked()
        }
        stopForeground(STOP_FOREGROUND_REMOVE)
        stopSelf(startId)
    }

    override fun onDestroy() {
        releaseActiveTurnLocks()
        stopForeground(STOP_FOREGROUND_REMOVE)
        super.onDestroy()
    }

    private fun ensureChannel() {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            val nm = getSystemService(NotificationManager::class.java)
            val channel = NotificationChannel(
                CHANNEL_ID,
                "AGY Local Runtime",
                NotificationManager.IMPORTANCE_LOW,
            ).apply {
                description = "Keeps the on-device Antigravity CLI engine running in the background."
            }
            nm.createNotificationChannel(channel)
        }
    }

    private fun buildNotification(contentText: String): Notification {
        val openIntent = Intent(this, MainActivity::class.java).apply {
            flags = Intent.FLAG_ACTIVITY_SINGLE_TOP or Intent.FLAG_ACTIVITY_CLEAR_TOP
        }
        val openPi = PendingIntent.getActivity(
            this,
            0,
            openIntent,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
        )

        val stopIntent = Intent(this, AgyService::class.java).apply {
            action = ACTION_STOP
        }
        val stopPi = PendingIntent.getService(
            this,
            1,
            stopIntent,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
        )

        val builder = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            Notification.Builder(this, CHANNEL_ID)
        } else {
            @Suppress("DEPRECATION")
            Notification.Builder(this)
        }

        return builder
            .setContentTitle("AGY Go")
            .setContentText(contentText)
            .setSmallIcon(R.drawable.ic_stat_agy)
            .setOngoing(true)
            .setContentIntent(openPi)
            .addAction(
                Notification.Action.Builder(null, "Stop", stopPi).build(),
            )
            .build()
    }

    companion object {
        private const val CHANNEL_ID = "agy_local_runtime"
        private const val NOTIFICATION_ID = 4107
        private const val ACTION_START = "io.github.kailian5922.agy_go.ACTION_START_RUNTIME"
        private const val ACTION_STOP = "io.github.kailian5922.agy_go.ACTION_STOP_RUNTIME"
        private const val EXTRA_TEXT = "text"
        private const val DEFAULT_RUNTIME_TEXT = "On-device Antigravity CLI is active"
        private const val TURN_ONLY_TEXT = "模型任务后台运行中…"
        private const val PHONE_ACTIVE_TEXT = "手机操控 / 虚拟屏后台运行中…"
        private const val WAKE_LOCK_TIMEOUT_MS = 45L * 60L * 1000L

        private val lockGuard = Any()
        @Volatile private var runtimeRunning: Boolean = false
        @Volatile private var turnActive: Boolean = false
        @Volatile private var phoneControlActive: Boolean = false
        @Volatile private var runtimeNotificationText: String = DEFAULT_RUNTIME_TEXT
        private var wakeLock: PowerManager.WakeLock? = null
        private var wifiLock: WifiManager.WifiLock? = null

        fun startForegroundService(context: Context, text: String) {
            synchronized(lockGuard) {
                runtimeRunning = true
                runtimeNotificationText = text
            }
            launchOrUpdateService(context, text)
        }

        fun stopService(context: Context) {
            val notifText: String? = synchronized(lockGuard) {
                runtimeRunning = false
                when {
                    phoneControlActive -> PHONE_ACTIVE_TEXT
                    turnActive -> TURN_ONLY_TEXT
                    else -> null
                }
            }
            if (notifText != null) {
                launchOrUpdateService(context, notifText)
                return
            }
            releaseActiveTurnLocks()
            runCatching {
                context.stopService(Intent(context, AgyService::class.java))
            }
        }

        /**
         * Holds a CPU `PARTIAL_WAKE_LOCK` + low-latency `WifiLock` (and ForegroundService for SSH
         * sessions) strictly while at least one model turn is actively streaming/working, preventing
         * Android background throttling from dropping HTTP/2 / gRPC or SSH streams and causing retries.
         */
        fun setTurnActive(context: Context, active: Boolean) {
            updateLockState(context, nextTurnActive = active)
        }

        /**
         * Holds ForegroundService + CPU/Wi-Fi locks while MCP phone control tools or background
         * virtual displays are active so switching the main screen to another app (e.g. Bilibili)
         * does not freeze AGY Go's loopback bridge or drop network streams.
         */
        fun setPhoneControlActive(context: Context, active: Boolean) {
            updateLockState(context, nextPhoneActive = active)
        }

        private fun updateLockState(
            context: Context,
            nextTurnActive: Boolean? = null,
            nextPhoneActive: Boolean? = null,
        ) {
            val appCtx = context.applicationContext ?: context
            val holdLocks: Boolean
            val shouldKeepService: Boolean
            val notifText: String
            synchronized(lockGuard) {
                if (nextTurnActive != null) turnActive = nextTurnActive
                if (nextPhoneActive != null) phoneControlActive = nextPhoneActive
                holdLocks = turnActive || phoneControlActive
                shouldKeepService = runtimeRunning || holdLocks
                notifText = when {
                    phoneControlActive -> PHONE_ACTIVE_TEXT
                    runtimeRunning -> runtimeNotificationText
                    else -> TURN_ONLY_TEXT
                }
                if (holdLocks) {
                    acquireActiveTurnLocksLocked(appCtx)
                } else {
                    releaseActiveTurnLocksLocked()
                }
            }
            if (shouldKeepService && (nextTurnActive == true || nextPhoneActive == true)) {
                launchOrUpdateService(appCtx, notifText)
            } else if (!shouldKeepService) {
                runCatching {
                    appCtx.stopService(Intent(appCtx, AgyService::class.java))
                }
            }
        }

        internal fun releaseActiveTurnLocks() {
            synchronized(lockGuard) {
                releaseActiveTurnLocksLocked()
            }
        }

        private fun acquireActiveTurnLocksLocked(appCtx: Context) {
            runCatching {
                val pm = appCtx.getSystemService(Context.POWER_SERVICE) as? PowerManager
                if (pm != null) {
                    val wl = wakeLock ?: pm.newWakeLock(
                        PowerManager.PARTIAL_WAKE_LOCK,
                        "agy-go:active-turn",
                    ).apply {
                        setReferenceCounted(false)
                        wakeLock = this
                    }
                    wl.acquire(WAKE_LOCK_TIMEOUT_MS)
                }
            }
            runCatching {
                val wm = (appCtx.applicationContext ?: appCtx)
                    .getSystemService(Context.WIFI_SERVICE) as? WifiManager
                if (wm != null) {
                    val mode = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                        WifiManager.WIFI_MODE_FULL_LOW_LATENCY
                    } else {
                        @Suppress("DEPRECATION")
                        WifiManager.WIFI_MODE_FULL_HIGH_PERF
                    }
                    val lock = wifiLock ?: wm.createWifiLock(mode, "agy-go:active-turn-wifi").apply {
                        setReferenceCounted(false)
                        wifiLock = this
                    }
                    if (!lock.isHeld) {
                        lock.acquire()
                    }
                }
            }
        }

        private fun releaseActiveTurnLocksLocked() {
            runCatching {
                wakeLock?.let { if (it.isHeld) it.release() }
            }
            runCatching {
                wifiLock?.let { if (it.isHeld) it.release() }
            }
        }

        private fun launchOrUpdateService(context: Context, text: String) {
            val intent = Intent(context, AgyService::class.java).apply {
                action = ACTION_START
                putExtra(EXTRA_TEXT, text)
            }
            runCatching {
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                    context.startForegroundService(intent)
                } else {
                    context.startService(intent)
                }
            }
        }
    }
}
