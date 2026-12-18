package com.beside.app

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.ClipData
import android.content.ClipboardManager
import android.content.Context
import android.content.Intent
import android.content.pm.ServiceInfo
import android.media.MediaScannerConnection
import android.os.Build
import android.os.IBinder
import android.util.Log
import androidx.core.app.NotificationCompat
import java.io.File

class BesideForegroundService : Service() {

    companion object {
        private const val TAG = "BesideForegroundService"

        const val CHANNEL_TRANSFERS = "beside_transfers"
        const val CHANNEL_INCOMING = "beside_incoming"
        const val CHANNEL_COMPLETED = "beside_completed"
        const val NOTIFICATION_TRANSFER_ID = 1001
        const val NOTIFICATION_INCOMING_ID = 1002
        const val NOTIFICATION_COMPLETED_ID = 1003

        const val ACTION_START_TRANSFER = "com.beside.app.START_TRANSFER"
        const val ACTION_UPDATE_TRANSFER = "com.beside.app.UPDATE_TRANSFER"
        const val ACTION_STOP_TRANSFER = "com.beside.app.STOP_TRANSFER"
        const val ACTION_START_BACKGROUND_LISTEN = "com.beside.app.START_BACKGROUND_LISTEN"
        const val ACTION_STOP_BACKGROUND_LISTEN = "com.beside.app.STOP_BACKGROUND_LISTEN"
        const val ACTION_HANDLE_DECISION = "com.beside.app.HANDLE_DECISION"
        const val ACTION_COPY_TEXT = "com.beside.app.COPY_TEXT"
        const val ACTION_SET_LOCKS_ENABLED = "com.beside.app.SET_LOCKS_ENABLED"

        const val EXTRA_TRANSFER_ID = "transfer_id"
        const val EXTRA_FILE_NAME = "file_name"
        const val EXTRA_DIRECTION = "direction"
        const val EXTRA_BYTES_TRANSFERRED = "bytes_transferred"
        const val EXTRA_TOTAL_BYTES = "total_bytes"
        const val EXTRA_SPEED_MBPS = "speed_mbps"
        const val EXTRA_IS_SLUGGISH = "is_sluggish"
        const val EXTRA_DECISION = "decision"
        const val EXTRA_TEXT_CONTENT = "text_content"

        fun ensureChannelsCreated(context: Context) {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                val notificationManager = context.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager

                val transferChannel = NotificationChannel(
                    CHANNEL_TRANSFERS,
                    "Closr File Transfers",
                    NotificationManager.IMPORTANCE_LOW
                ).apply {
                    description = "Shows live progress for active file transfers and background listening"
                    setShowBadge(false)
                }

                val incomingChannel = NotificationChannel(
                    CHANNEL_INCOMING,
                    "Closr Incoming Requests",
                    NotificationManager.IMPORTANCE_HIGH
                ).apply {
                    description = "Alerts for incoming file transfers with Accept/Decline actions"
                    setShowBadge(true)
                    enableVibration(true)
                    vibrationPattern = longArrayOf(0, 250, 150, 250)
                    lockscreenVisibility = Notification.VISIBILITY_PUBLIC
                }

                val completedChannel = NotificationChannel(
                    CHANNEL_COMPLETED,
                    "Closr Completed Transfers",
                    NotificationManager.IMPORTANCE_HIGH
                ).apply {
                    description = "Alerts when a file or message is received"
                    setShowBadge(true)
                    enableVibration(true)
                    vibrationPattern = longArrayOf(0, 200, 100, 200)
                    lockscreenVisibility = Notification.VISIBILITY_PUBLIC
                }

                notificationManager.createNotificationChannel(transferChannel)
                notificationManager.createNotificationChannel(incomingChannel)
                notificationManager.createNotificationChannel(completedChannel)
            }
        }

        fun startTransfer(
            context: Context,
            fileName: String,
            direction: String,
            totalBytes: Long
        ) {
            ensureChannelsCreated(context)
            val intent = Intent(context, BesideForegroundService::class.java).apply {
                action = ACTION_START_TRANSFER
                putExtra(EXTRA_FILE_NAME, fileName)
                putExtra(EXTRA_DIRECTION, direction)
                putExtra(EXTRA_TOTAL_BYTES, totalBytes)
            }
            try {
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                    context.startForegroundService(intent)
                } else {
                    context.startService(intent)
                }
            } catch (e: Exception) {
                android.util.Log.w("BesideFGS", "Could not start foreground transfer service: ${e.message}")
            }
        }

        fun updateProgress(
            context: Context,
            fileName: String,
            bytesTransferred: Long,
            totalBytes: Long,
            speedMbps: Double,
            isSluggish: Boolean
        ) {
            val intent = Intent(context, BesideForegroundService::class.java).apply {
                action = ACTION_UPDATE_TRANSFER
                putExtra(EXTRA_FILE_NAME, fileName)
                putExtra(EXTRA_BYTES_TRANSFERRED, bytesTransferred)
                putExtra(EXTRA_TOTAL_BYTES, totalBytes)
                putExtra(EXTRA_SPEED_MBPS, speedMbps)
                putExtra(EXTRA_IS_SLUGGISH, isSluggish)
            }
            try {
                context.startService(intent)
            } catch (e: Exception) {
                android.util.Log.w("BesideFGS", "Skipping background progress startService: ${e.message}")
            }
        }

        fun stopTransfer(context: Context) {
            val intent = Intent(context, BesideForegroundService::class.java).apply {
                action = ACTION_STOP_TRANSFER
            }
            try {
                context.startService(intent)
            } catch (e: Exception) {
                android.util.Log.w("BesideFGS", "Skipping background stopTransfer startService: ${e.message}")
            }
        }

        fun startBackgroundListening(context: Context) {
            ensureChannelsCreated(context)
            val intent = Intent(context, BesideForegroundService::class.java).apply {
                action = ACTION_START_BACKGROUND_LISTEN
            }
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                context.startForegroundService(intent)
            } else {
                context.startService(intent)
            }
        }

        fun stopBackgroundListening(context: Context) {
            val intent = Intent(context, BesideForegroundService::class.java).apply {
                action = ACTION_STOP_BACKGROUND_LISTEN
            }
            context.startService(intent)
        }

        fun showIncomingPrompt(
            context: Context,
            transferId: String,
            senderName: String,
            fingerprint: String,
            isVerified: Boolean,
            fileName: String,
            fileSize: Long,
            previewBody: String? = null
        ) {
            ensureChannelsCreated(context)
            val notification = buildIncomingNotification(
                context,
                transferId,
                senderName,
                fingerprint,
                isVerified,
                fileName,
                fileSize,
                previewBody
            )
            val notificationManager = context.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
            notificationManager.notify(NOTIFICATION_INCOMING_ID, notification)
        }

        /**
         * Scans newly saved files or directories in Downloads/Beside via MediaScannerConnection
         * so received photos, videos, and audio appear immediately in the Android Gallery.
         */
        fun scanSavedMedia(context: Context, savedPath: String?) {
            if (savedPath.isNullOrEmpty()) return
            try {
                val target = File(savedPath)
                if (!target.exists()) return
                val pathsToScan = if (target.isFile) {
                    listOf(target.absolutePath)
                } else if (target.isDirectory) {
                    target.walkTopDown()
                        .maxDepth(8)
                        .filter { it.isFile && !it.name.endsWith(".beside-part") }
                        .map { it.absolutePath }
                        .take(500)
                        .toList()
                } else {
                    emptyList()
                }
                if (pathsToScan.isNotEmpty()) {
                    MediaScannerConnection.scanFile(
                        context.applicationContext,
                        pathsToScan.toTypedArray(),
                        null,
                        null
                    )
                }
            } catch (e: Exception) {
                Log.e(TAG, "MediaScannerConnection.scanFile failed: ${e.message}")
            }
        }

        fun showCompletionNotification(
            context: Context,
            title: String,
            message: String,
            savedPath: String?,
            isText: Boolean = false,
            textContent: String? = null,
            transferId: String? = null
        ) {
            ensureChannelsCreated(context)
            val notificationManager = context.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager

            val immutableFlag = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) PendingIntent.FLAG_IMMUTABLE else 0
            val appIntent = context.packageManager.getLaunchIntentForPackage(context.packageName)
            val appPendingIntent = if (appIntent != null) {
                PendingIntent.getActivity(
                    context,
                    0,
                    appIntent,
                    PendingIntent.FLAG_UPDATE_CURRENT or immutableFlag
                )
            } else {
                null
            }

            val builder = NotificationCompat.Builder(context, CHANNEL_COMPLETED)
                .setSmallIcon(android.R.drawable.stat_sys_download_done)
                .setContentTitle(title)
                .setContentText(message)
                .setStyle(NotificationCompat.BigTextStyle().bigText(message))
                .setAutoCancel(true)
                .setPriority(NotificationCompat.PRIORITY_HIGH)
                .setCategory(if (isText) NotificationCompat.CATEGORY_MESSAGE else NotificationCompat.CATEGORY_EVENT)
                .setDefaults(NotificationCompat.DEFAULT_ALL)
                .setVisibility(NotificationCompat.VISIBILITY_PUBLIC)

            if (appPendingIntent != null) {
                builder.setContentIntent(appPendingIntent)
            }

            if (isText) {
                if (!textContent.isNullOrEmpty()) {
                    val copyIntent = Intent(context, BesideForegroundService::class.java).apply {
                        action = ACTION_COPY_TEXT
                        putExtra(EXTRA_TEXT_CONTENT, textContent)
                        putExtra(EXTRA_TRANSFER_ID, transferId ?: "")
                    }
                    val copyPendingIntent = PendingIntent.getService(
                        context,
                        4,
                        copyIntent,
                        PendingIntent.FLAG_UPDATE_CURRENT or immutableFlag
                    )
                    builder.addAction(android.R.drawable.ic_menu_edit, "Copy", copyPendingIntent)
                }
            } else {
                // Index received file(s) in MediaStore so Gallery shows them immediately
                scanSavedMedia(context, savedPath)

                if (!savedPath.isNullOrEmpty()) {
                    val file = File(savedPath)
                    if (file.exists() && file.isFile) {
                        try {
                            val uri = androidx.core.content.FileProvider.getUriForFile(
                                context,
                                "${context.packageName}.fileprovider",
                                file
                            )
                            val extension = file.extension.lowercase()
                            val mimeType = android.webkit.MimeTypeMap.getSingleton().getMimeTypeFromExtension(extension) ?: "*/*"
                            val openIntent = Intent(Intent.ACTION_VIEW).apply {
                                setDataAndType(uri, mimeType)
                                addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
                                addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                            }
                            val openPendingIntent = PendingIntent.getActivity(
                                context,
                                3,
                                openIntent,
                                PendingIntent.FLAG_UPDATE_CURRENT or immutableFlag
                            )
                            builder.setContentIntent(openPendingIntent)
                            builder.addAction(android.R.drawable.ic_menu_view, "Open", openPendingIntent)
                        } catch (e: Exception) {
                            Log.e(TAG, "Failed to create FileProvider URI: ${e.message}")
                        }
                    }
                }
            }

            notificationManager.notify(NOTIFICATION_COMPLETED_ID, builder.build())
        }

        fun showFailureNotification(
            context: Context,
            title: String,
            message: String,
            failedFiles: List<String>?
        ) {
            ensureChannelsCreated(context)
            val notificationManager = context.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager

            val bigText = if (!failedFiles.isNullOrEmpty()) {
                "$message\nFailed files:\n" + failedFiles.joinToString("\n")
            } else {
                message
            }

            val notification = NotificationCompat.Builder(context, CHANNEL_TRANSFERS)
                .setSmallIcon(android.R.drawable.stat_notify_error)
                .setContentTitle(title)
                .setContentText(message)
                .setStyle(NotificationCompat.BigTextStyle().bigText(bigText))
                .setAutoCancel(true)
                .setPriority(NotificationCompat.PRIORITY_HIGH)
                .setVisibility(NotificationCompat.VISIBILITY_PRIVATE)
                .build()

            notificationManager.notify(NOTIFICATION_COMPLETED_ID, notification)
        }

        fun dismissIncomingPrompt(context: Context) {
            val notificationManager = context.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
            notificationManager.cancel(NOTIFICATION_INCOMING_ID)
        }

        private fun buildIncomingNotification(
            context: Context,
            transferId: String,
            senderName: String,
            fingerprint: String,
            isVerified: Boolean,
            fileName: String,
            fileSize: Long,
            previewBody: String? = null
        ): Notification {
            val immutableFlag = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) PendingIntent.FLAG_IMMUTABLE else 0

            val acceptIntent = Intent(context, BesideForegroundService::class.java).apply {
                action = ACTION_HANDLE_DECISION
                putExtra(EXTRA_TRANSFER_ID, transferId)
                putExtra(EXTRA_DECISION, true)
            }
            val acceptPendingIntent = PendingIntent.getService(
                context,
                1,
                acceptIntent,
                PendingIntent.FLAG_UPDATE_CURRENT or immutableFlag
            )

            val declineIntent = Intent(context, BesideForegroundService::class.java).apply {
                action = ACTION_HANDLE_DECISION
                putExtra(EXTRA_TRANSFER_ID, transferId)
                putExtra(EXTRA_DECISION, false)
            }
            val declinePendingIntent = PendingIntent.getService(
                context,
                2,
                declineIntent,
                PendingIntent.FLAG_UPDATE_CURRENT or immutableFlag
            )

            val appIntent = context.packageManager.getLaunchIntentForPackage(context.packageName)
            val contentPendingIntent = PendingIntent.getActivity(
                context,
                0,
                appIntent,
                PendingIntent.FLAG_UPDATE_CURRENT or immutableFlag
            )

            val verifiedBadge = if (isVerified) " ✓ [PAIRED]" else " [UNPAIRED]"
            val fpPreview = if (fingerprint.length > 16) "${fingerprint.substring(0, 8)}...${fingerprint.substring(fingerprint.length - 8)}" else fingerprint
            val sizeStr = formatBytes(fileSize)
            val isTextMessage = !previewBody.isNullOrEmpty() || fileName == "Direct Message" || fileName.contains("beside_text_")
            val summaryText = if (!previewBody.isNullOrEmpty()) previewBody else "$fileName ($sizeStr)"
            val notificationCategory = if (isTextMessage) NotificationCompat.CATEGORY_MESSAGE else NotificationCompat.CATEGORY_EVENT

            return NotificationCompat.Builder(context, CHANNEL_INCOMING)
                .setSmallIcon(android.R.drawable.stat_sys_download)
                .setContentTitle("Incoming Transfer: $senderName$verifiedBadge")
                .setContentText(summaryText)
                .setStyle(NotificationCompat.BigTextStyle().bigText("$summaryText\nSender: $senderName$verifiedBadge\nFingerprint: $fpPreview"))
                .setPriority(NotificationCompat.PRIORITY_HIGH)
                .setCategory(notificationCategory)
                .setDefaults(NotificationCompat.DEFAULT_ALL)
                .setContentIntent(contentPendingIntent)
                .setAutoCancel(true)
                .setVisibility(NotificationCompat.VISIBILITY_PUBLIC)
                .addAction(android.R.drawable.ic_menu_close_clear_cancel, "Decline", declinePendingIntent)
                .addAction(android.R.drawable.stat_sys_download_done, "Accept", acceptPendingIntent)
                .build()
        }

        private fun formatBytes(bytes: Long): String {
            return when {
                bytes >= 1024 * 1024 * 1024 -> String.format("%.2f GB", bytes.toDouble() / (1024 * 1024 * 1024))
                bytes >= 1024 * 1024 -> String.format("%.2f MB", bytes.toDouble() / (1024 * 1024))
                bytes >= 1024 -> String.format("%.1f KB", bytes.toDouble() / 1024)
                else -> "$bytes B"
            }
        }
    }

    private var isForegroundActive = false
    private var isBackgroundListeningActive = false

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onCreate() {
        super.onCreate()
        ensureChannelsCreated(this)
    }

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        when (intent?.action) {
            ACTION_START_TRANSFER -> {
                val fileName = intent.getStringExtra(EXTRA_FILE_NAME) ?: "File"
                val direction = intent.getStringExtra(EXTRA_DIRECTION) ?: "Transferring"
                val totalBytes = intent.getLongExtra(EXTRA_TOTAL_BYTES, 0L)
                handleStartTransfer(fileName, direction, totalBytes)
            }
            ACTION_UPDATE_TRANSFER -> {
                val fileName = intent.getStringExtra(EXTRA_FILE_NAME) ?: "File"
                val bytesTransferred = intent.getLongExtra(EXTRA_BYTES_TRANSFERRED, 0L)
                val totalBytes = intent.getLongExtra(EXTRA_TOTAL_BYTES, 0L)
                val speedMbps = intent.getDoubleExtra(EXTRA_SPEED_MBPS, 0.0)
                val isSluggish = intent.getBooleanExtra(EXTRA_IS_SLUGGISH, false)
                handleUpdateTransfer(fileName, bytesTransferred, totalBytes, speedMbps, isSluggish)
            }
            ACTION_STOP_TRANSFER -> {
                handleStopTransfer()
            }
            ACTION_START_BACKGROUND_LISTEN -> {
                handleStartBackgroundListening()
            }
            ACTION_STOP_BACKGROUND_LISTEN -> {
                handleStopBackgroundListening()
            }
            ACTION_HANDLE_DECISION -> {
                val transferId = intent.getStringExtra(EXTRA_TRANSFER_ID) ?: ""
                val decision = intent.getBooleanExtra(EXTRA_DECISION, false)
                dismissIncomingPrompt(this)
                MainActivity.dispatchTransferDecision(transferId, decision)
                if (!isForegroundActive && !isBackgroundListeningActive) {
                    stopSelf()
                }
            }
            ACTION_COPY_TEXT -> {
                val textToCopy = intent.getStringExtra(EXTRA_TEXT_CONTENT) ?: ""
                val transferId = intent.getStringExtra(EXTRA_TRANSFER_ID) ?: ""
                if (textToCopy.isNotEmpty()) {
                    try {
                        val clipboard = getSystemService(Context.CLIPBOARD_SERVICE) as ClipboardManager
                        val clip = ClipData.newPlainText("Closr Message", textToCopy)
                        clipboard.setPrimaryClip(clip)
                    } catch (e: Exception) {
                        Log.e(TAG, "Failed to copy text to clipboard: ${e.message}")
                    }
                }
                val notificationManager = getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
                notificationManager.cancel(NOTIFICATION_COMPLETED_ID)
                MainActivity.dispatchCopyAction(transferId)
                if (!isForegroundActive && !isBackgroundListeningActive) {
                    stopSelf()
                }
            }
            ACTION_SET_LOCKS_ENABLED -> {
                val enabled = intent.getBooleanExtra("enabled", true)
                NetworkLocksController.locksEnabled = enabled
                Log.d(TAG, "NetworkLocksController.locksEnabled set to $enabled")
                if (!isForegroundActive && !isBackgroundListeningActive) {
                    stopSelf()
                }
            }
        }
        return if (isBackgroundListeningActive) START_STICKY else START_NOT_STICKY
    }

    private fun startForegroundCompat(notification: Notification) {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            startForeground(
                NOTIFICATION_TRANSFER_ID,
                notification,
                ServiceInfo.FOREGROUND_SERVICE_TYPE_DATA_SYNC
            )
        } else {
            startForeground(NOTIFICATION_TRANSFER_ID, notification)
        }
    }

    private fun handleStartBackgroundListening() {
        isBackgroundListeningActive = true
        NetworkLocksController.acquireTransferLocks(this)
        if (!isForegroundActive) {
            val notification = buildBackgroundListeningNotification()
            startForegroundCompat(notification)
        }
    }

    private fun handleStopBackgroundListening() {
        isBackgroundListeningActive = false
        if (!isForegroundActive) {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.N) {
                stopForeground(STOP_FOREGROUND_REMOVE)
            } else {
                @Suppress("DEPRECATION")
                stopForeground(true)
            }
            stopSelf()
        }
    }

    private fun handleStartTransfer(fileName: String, direction: String, totalBytes: Long) {
        NetworkLocksController.acquireTransferLocks(this)

        val notification = buildTransferNotification(
            title = "$direction: $fileName",
            text = "Starting transfer...",
            progress = 0,
            maxProgress = 100,
            indeterminate = totalBytes <= 0
        )

        startForegroundCompat(notification)
        isForegroundActive = true
    }

    private var lastProgressUpdateMs = 0L

    private fun handleUpdateTransfer(
        fileName: String,
        bytesTransferred: Long,
        totalBytes: Long,
        speedMbps: Double,
        isSluggish: Boolean
    ) {
        if (!isForegroundActive) return

        val now = System.currentTimeMillis()
        val percent = if (totalBytes > 0) ((bytesTransferred * 100) / totalBytes).toInt().coerceIn(0, 100) else 0

        if (now - lastProgressUpdateMs < 500 && percent < 100) {
            return
        }
        lastProgressUpdateMs = now

        val speedStr = String.format("%.1f MB/s", speedMbps)
        val text = if (isSluggish) {
            "⚠️ Slow connection ($speedStr) - $percent%"
        } else {
            "$speedStr - $percent%"
        }

        val notification = buildTransferNotification(
            title = fileName,
            text = text,
            progress = percent,
            maxProgress = 100,
            indeterminate = totalBytes <= 0
        )

        val notificationManager = getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
        notificationManager.notify(NOTIFICATION_TRANSFER_ID, notification)
    }

    private fun handleStopTransfer() {
        NetworkLocksController.releaseTransferLocks()
        isForegroundActive = false
        if (isBackgroundListeningActive) {
            val notification = buildBackgroundListeningNotification()
            startForegroundCompat(notification)
            return
        }
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.N) {
            stopForeground(STOP_FOREGROUND_REMOVE)
        } else {
            @Suppress("DEPRECATION")
            stopForeground(true)
        }
        stopSelf()
    }

    private fun buildBackgroundListeningNotification(): Notification {
        val appIntent = packageManager.getLaunchIntentForPackage(packageName)
        val contentPendingIntent = PendingIntent.getActivity(
            this,
            0,
            appIntent,
            PendingIntent.FLAG_UPDATE_CURRENT or (if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) PendingIntent.FLAG_IMMUTABLE else 0)
        )

        return NotificationCompat.Builder(this, CHANNEL_TRANSFERS)
            .setSmallIcon(android.R.drawable.stat_sys_data_bluetooth)
            .setContentTitle("Closr — Ready to receive")
            .setContentText("Listening for paired devices on local Wi-Fi")
            .setOngoing(true)
            .setOnlyAlertOnce(true)
            .setPriority(NotificationCompat.PRIORITY_LOW)
            .setVisibility(NotificationCompat.VISIBILITY_PRIVATE)
            .setContentIntent(contentPendingIntent)
            .build()
    }

    private fun buildTransferNotification(
        title: String,
        text: String,
        progress: Int,
        maxProgress: Int,
        indeterminate: Boolean
    ): Notification {
        val appIntent = packageManager.getLaunchIntentForPackage(packageName)
        val contentPendingIntent = PendingIntent.getActivity(
            this,
            0,
            appIntent,
            PendingIntent.FLAG_UPDATE_CURRENT or (if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) PendingIntent.FLAG_IMMUTABLE else 0)
        )

        return NotificationCompat.Builder(this, CHANNEL_TRANSFERS)
            .setSmallIcon(android.R.drawable.stat_sys_download)
            .setContentTitle(title)
            .setContentText(text)
            .setOngoing(true)
            .setOnlyAlertOnce(true)
            .setProgress(maxProgress, progress, indeterminate)
            .setPriority(NotificationCompat.PRIORITY_LOW)
            .setVisibility(NotificationCompat.VISIBILITY_PRIVATE)
            .setContentIntent(contentPendingIntent)
            .build()
    }
}
