package com.beside.app

import android.app.Activity
import android.app.DownloadManager
import android.content.ActivityNotFoundException
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.media.MediaScannerConnection
import android.net.ConnectivityManager
import android.net.LinkProperties
import android.net.Network
import android.net.NetworkCapabilities
import android.net.NetworkRequest
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.os.Environment
import android.os.PowerManager
import android.provider.DocumentsContract
import android.provider.OpenableColumns
import android.provider.Settings
import android.security.keystore.KeyGenParameterSpec
import android.security.keystore.KeyProperties
import android.system.Os
import android.webkit.MimeTypeMap
import androidx.annotation.NonNull
import androidx.core.content.FileProvider
import androidx.documentfile.provider.DocumentFile
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.io.InputStream
import java.io.OutputStream
import java.security.KeyStore
import java.security.SecureRandom
import javax.crypto.Cipher
import javax.crypto.KeyGenerator
import javax.crypto.SecretKey
import javax.crypto.spec.GCMParameterSpec

class MainActivity : FlutterActivity() {

    companion object {
        private const val TAG = "MainActivity"

        private const val LOCKS_CHANNEL = "com.beside.app/network_locks"
        private const val LEGACY_MULTICAST_CHANNEL = "com.beside.app/multicast_lock"
        private const val FGS_CHANNEL = "com.beside.app/foreground_service"
        private const val SAF_CHANNEL = "com.beside.app/saf"

        private const val REQ_PICK_FILES = 2001
        private const val REQ_PICK_DIR = 2002
        private const val EXTRA_SHARE_HANDLED = "com.beside.app.EXTRA_SHARE_HANDLED"
        private const val STREAM_CHUNK_BYTES = 64 * 1024 // 64 KB bounded streaming chunk

        private var activeMethodChannel: MethodChannel? = null
        private var safMethodChannel: MethodChannel? = null

        fun dispatchTransferDecision(transferId: String, decision: Boolean) {
            activeMethodChannel?.invokeMethod(
                "onIncomingDecision",
                mapOf("transferId" to transferId, "decision" to decision)
            )
        }

        fun dispatchCopyAction(transferId: String) {
            activeMethodChannel?.invokeMethod(
                "onNotificationCopy",
                mapOf("transferId" to transferId)
            )
        }
    }

    private var backgroundVisibilityEnabled = false
    private var isActivityResumed = false
    private var pendingPickFilesResult: MethodChannel.Result? = null
    private var pendingPickDirResult: MethodChannel.Result? = null
    private var pendingSharedPayload: Map<String, Any?>? = null
    private var dartShareListenerReady = false
    private var locksMethodChannel: MethodChannel? = null
    private val connectivityCallbacks = mutableListOf<ConnectivityManager.NetworkCallback>()
    private val knownNetworkSignatures = HashMap<Long, String>()

    override fun configureFlutterEngine(@NonNull flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)

        // 1. Unified Network Locks Channel
        val locksChannel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, LOCKS_CHANNEL)
        locksMethodChannel = locksChannel
        locksChannel.setMethodCallHandler { call, result ->
            when (call.method) {
                "acquireMulticast" -> result.success(NetworkLocksController.acquireMulticastLock(this))
                "releaseMulticast" -> result.success(NetworkLocksController.releaseMulticastLock())
                "isMulticastHeld" -> result.success(NetworkLocksController.isMulticastLockHeld())
                "acquireTransferLocks" -> result.success(NetworkLocksController.acquireTransferLocks(this))
                "releaseTransferLocks" -> result.success(NetworkLocksController.releaseTransferLocks())
                "areTransferLocksHeld" -> result.success(NetworkLocksController.areTransferLocksHeld())
                "setLocksEnabled" -> {
                    val enabled = call.argument<Boolean>("enabled") ?: true
                    NetworkLocksController.locksEnabled = enabled
                    result.success(true)
                }
                "releaseAll" -> {
                    if (backgroundVisibilityEnabled) {
                        BesideForegroundService.stopBackgroundListening(this)
                    }
                    NetworkLocksController.releaseAllLocks()
                    result.success(true)
                }
                "setBackgroundVisibility" -> {
                    backgroundVisibilityEnabled = call.argument<Boolean>("enabled") ?: false
                    if (backgroundVisibilityEnabled) {
                        NetworkLocksController.acquireMulticastLock(this)
                        BesideForegroundService.startBackgroundListening(this)
                    } else {
                        BesideForegroundService.stopBackgroundListening(this)
                    }
                    result.success(backgroundVisibilityEnabled)
                }
                "isIgnoringBatteryOptimizations" -> {
                    result.success(isIgnoringBatteryOptimizations())
                }
                "requestIgnoreBatteryOptimizations" -> {
                    result.success(requestIgnoreBatteryOptimizations())
                }
                else -> result.notImplemented()
            }
        }
        registerConnectivityCallback()

        // 2. Legacy Multicast Channel (100% backward compatibility)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, LEGACY_MULTICAST_CHANNEL).setMethodCallHandler { call, result ->
            when (call.method) {
                "acquire" -> result.success(NetworkLocksController.acquireMulticastLock(this))
                "release" -> result.success(NetworkLocksController.releaseMulticastLock())
                "isHeld" -> result.success(NetworkLocksController.isMulticastLockHeld())
                else -> result.notImplemented()
            }
        }

        // 3. Foreground Service & Notification Channel
        val fgsChannel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, FGS_CHANNEL)
        activeMethodChannel = fgsChannel
        fgsChannel.setMethodCallHandler { call, result ->
            when (call.method) {
                "startTransfer" -> {
                    val fileName = call.argument<String>("fileName") ?: "File"
                    val direction = call.argument<String>("direction") ?: "Transferring"
                    val totalBytes = (call.argument<Number>("totalBytes"))?.toLong() ?: 0L
                    BesideForegroundService.startTransfer(this, fileName, direction, totalBytes)
                    result.success(true)
                }
                "updateProgress" -> {
                    val fileName = call.argument<String>("fileName") ?: "File"
                    val bytesTransferred = (call.argument<Number>("bytesTransferred"))?.toLong() ?: 0L
                    val totalBytes = (call.argument<Number>("totalBytes"))?.toLong() ?: 0L
                    val speedMbps = (call.argument<Number>("speedMbps"))?.toDouble() ?: 0.0
                    val isSluggish = call.argument<Boolean>("isSluggish") ?: false
                    BesideForegroundService.updateProgress(this, fileName, bytesTransferred, totalBytes, speedMbps, isSluggish)
                    result.success(true)
                }
                "stopTransfer" -> {
                    BesideForegroundService.stopTransfer(this)
                    result.success(true)
                }
                "showIncomingPrompt" -> {
                    val transferId = call.argument<String>("transferId") ?: ""
                    val senderName = call.argument<String>("senderName") ?: "Device"
                    val fingerprint = call.argument<String>("fingerprint") ?: ""
                    val isVerified = call.argument<Boolean>("isVerified") ?: false
                    val fileName = call.argument<String>("fileName") ?: "File"
                    val fileSize = (call.argument<Number>("fileSize"))?.toLong() ?: 0L
                    val previewBody = call.argument<String>("previewBody")
                    BesideForegroundService.showIncomingPrompt(
                        this,
                        transferId,
                        senderName,
                        fingerprint,
                        isVerified,
                        fileName,
                        fileSize,
                        previewBody
                    )
                    result.success(true)
                }
                "dismissIncomingPrompt" -> {
                    BesideForegroundService.dismissIncomingPrompt(this)
                    result.success(true)
                }
                "showCompletionNotification" -> {
                    val title = call.argument<String>("title") ?: "Transfer Complete"
                    val message = call.argument<String>("message") ?: "Files received successfully"
                    val savedPath = call.argument<String>("savedPath")
                    val isText = call.argument<Boolean>("isText") ?: false
                    val textContent = call.argument<String>("textContent")
                    val transferId = call.argument<String>("transferId")
                    if (!isText && !savedPath.isNullOrEmpty()) {
                        BesideForegroundService.scanSavedMedia(this, savedPath)
                    }
                    BesideForegroundService.showCompletionNotification(
                        this,
                        title,
                        message,
                        savedPath,
                        isText,
                        textContent,
                        transferId
                    )
                    result.success(true)
                }
                "scanMediaFile" -> {
                    val savedPath = call.argument<String>("savedPath")
                    BesideForegroundService.scanSavedMedia(this, savedPath)
                    result.success(true)
                }
                "showFailureNotification" -> {
                    val title = call.argument<String>("title") ?: "Transfer Completed with Errors"
                    val message = call.argument<String>("message") ?: "Some files failed"
                    val failedFiles = call.argument<List<String>>("failedFiles")
                    BesideForegroundService.showFailureNotification(this, title, message, failedFiles)
                    result.success(true)
                }
                "requestNotificationPermission" -> {
                    if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                        if (checkSelfPermission(android.Manifest.permission.POST_NOTIFICATIONS) != PackageManager.PERMISSION_GRANTED) {
                            requestPermissions(arrayOf(android.Manifest.permission.POST_NOTIFICATIONS), 101)
                        }
                    }
                    result.success(true)
                }
                "openFile" -> {
                    val filePath = call.argument<String>("filePath") ?: ""
                    var target = File(filePath)
                    if (!target.exists() && filePath.startsWith("file://")) {
                        val parsed = Uri.parse(filePath).path
                        if (parsed != null) target = File(parsed)
                    }
                    if (target.exists()) {
                        try {
                            if (target.isDirectory) {
                                val ok = openAndroidFolder(target)
                                if (ok) {
                                    result.success(true)
                                } else {
                                    result.error("OPEN_FAILED", "No app available to open folder", null)
                                }
                            } else {
                                val uri = FileProvider.getUriForFile(
                                    this,
                                    "$packageName.fileprovider",
                                    target
                                )
                                val ext = target.extension.lowercase()
                                val mime = MimeTypeMap.getSingleton().getMimeTypeFromExtension(ext) ?: "*/*"
                                val viewIntent = Intent(Intent.ACTION_VIEW).apply {
                                    setDataAndType(uri, mime)
                                    addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
                                    addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                                }
                                try {
                                    startActivity(viewIntent)
                                    result.success(true)
                                } catch (ex: ActivityNotFoundException) {
                                    val fallback = Intent(Intent.ACTION_VIEW).apply {
                                        setDataAndType(uri, "*/*")
                                        addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
                                        addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                                    }
                                    try {
                                        startActivity(Intent.createChooser(fallback, "Open with").apply {
                                            addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                                        })
                                        result.success(true)
                                    } catch (e2: Exception) {
                                        result.error("NO_APP", "No app found to open file: ${ex.message}", null)
                                    }
                                }
                            }
                        } catch (e: Exception) {
                            result.error("OPEN_FAILED", e.message, null)
                        }
                    } else {
                        result.error("NOT_FOUND", "File not found: $filePath", null)
                    }
                }
                "openFolder" -> {
                    val filePath = call.argument<String>("filePath")
                        ?: call.argument<String>("folderPath") ?: ""
                    var target = File(filePath)
                    if (!target.exists() && filePath.startsWith("file://")) {
                        val parsed = Uri.parse(filePath).path
                        if (parsed != null) target = File(parsed)
                    }
                    val folder = if (target.exists() && target.isDirectory) {
                        target
                    } else if (target.exists() && target.isFile) {
                        target.parentFile ?: target
                    } else {
                        val baseDownloads = getExternalFilesDir(Environment.DIRECTORY_DOWNLOADS)
                            ?: File(filesDir, "downloads")
                        val besideDir = File(baseDownloads, "Closr")
                        if (besideDir.exists()) besideDir else baseDownloads
                    }
                    val ok = openAndroidFolder(folder)
                    if (ok) {
                        result.success(true)
                    } else {
                        result.error("OPEN_FAILED", "No app available to open folder", null)
                    }
                }
                else -> result.notImplemented()
            }
        }

        // 4. SAF & Share Sheet Channel for file/directory picking and external share intents
        val safChannel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, SAF_CHANNEL)
        safMethodChannel = safChannel
        safChannel.setMethodCallHandler { call, result ->
            when (call.method) {
                "getDefaultSaveDirectory" -> {
                    val baseDownloads = getExternalFilesDir(Environment.DIRECTORY_DOWNLOADS)
                        ?: File(filesDir, "downloads")
                    val besideDownloads = File(baseDownloads, "Closr")
                    besideDownloads.mkdirs()
                    result.success(besideDownloads.absolutePath)
                }
                "pickFiles" -> {
                    pendingPickFilesResult = result
                    val intent = Intent(Intent.ACTION_OPEN_DOCUMENT).apply {
                        addCategory(Intent.CATEGORY_OPENABLE)
                        type = "*/*"
                        putExtra(Intent.EXTRA_ALLOW_MULTIPLE, true)
                    }
                    startActivityForResult(intent, REQ_PICK_FILES)
                }
                "pickDirectory" -> {
                    pendingPickDirResult = result
                    val intent = Intent(Intent.ACTION_OPEN_DOCUMENT_TREE)
                    startActivityForResult(intent, REQ_PICK_DIR)
                }
                "getInitialSharedPayload" -> {
                    dartShareListenerReady = true
                    val payload = pendingSharedPayload
                    pendingSharedPayload = null
                    result.success(payload)
                }
                "cleanupShareStaging" -> {
                    val stagingDir = call.argument<String>("stagingDir")
                    cleanupShareStagingDirectory(stagingDir)
                    result.success(true)
                }
                "sweepOrphanStagingDirs" -> {
                    val maxAgeMillis = (call.argument<Number>("maxAgeMillis"))?.toLong() ?: 3600_000L
                    cleanupOldStagingDirectories(maxAgeMillis)
                    result.success(true)
                }
                "openUrl" -> {
                    val url = call.argument<String>("url")?.trim()
                    if (!url.isNullOrEmpty()) {
                        try {
                            val parsed = Uri.parse(url)
                            if (parsed.scheme?.lowercase() != "https" || parsed.host.isNullOrBlank()) {
                                result.error("INSECURE_URL", "Only https:// URLs are allowed", null)
                            } else {
                                val intent = Intent(Intent.ACTION_VIEW, parsed).apply {
                                    addCategory(Intent.CATEGORY_BROWSABLE)
                                    addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                                }
                                startActivity(intent)
                                result.success(true)
                            }
                        } catch (e: Exception) {
                            result.error("OPEN_URL_FAILED", e.message, null)
                        }
                    } else {
                        result.error("INVALID_URL", "URL is null or empty", null)
                    }
                }
                else -> result.notImplemented()
            }
        }
    }

    private fun isIgnoringBatteryOptimizations(): Boolean {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.M) return true
        return try {
            val pm = getSystemService(Context.POWER_SERVICE) as? PowerManager
            pm?.isIgnoringBatteryOptimizations(packageName) ?: true
        } catch (_: Exception) {
            true
        }
    }

    private fun requestIgnoreBatteryOptimizations(): Boolean {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.M) return true
        return try {
            val directIntent = Intent(
                Settings.ACTION_REQUEST_IGNORE_BATTERY_OPTIMIZATIONS,
                Uri.parse("package:$packageName")
            ).apply {
                addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
            }
            startActivity(directIntent)
            true
        } catch (_: Exception) {
            try {
                val listIntent = Intent(Settings.ACTION_IGNORE_BATTERY_OPTIMIZATION_SETTINGS).apply {
                    addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                }
                startActivity(listIntent)
                true
            } catch (_: Exception) {
                try {
                    val detailsIntent = Intent(
                        Settings.ACTION_APPLICATION_DETAILS_SETTINGS,
                        Uri.parse("package:$packageName")
                    ).apply {
                        addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                    }
                    startActivity(detailsIntent)
                    true
                } catch (_: Exception) {
                    false
                }
            }
        }
    }

    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        super.onActivityResult(requestCode, resultCode, data)
        if (requestCode == REQ_PICK_FILES) {
            val res = pendingPickFilesResult
            pendingPickFilesResult = null
            if (resultCode != Activity.RESULT_OK || data == null) {
                res?.success(emptyList<Map<String, Any>>())
                return
            }

            val list = mutableListOf<Map<String, Any>>()
            val stagingDir = File(cacheDir, "beside_staging_${System.currentTimeMillis()}").apply { mkdirs() }

            val clipData = data.clipData
            if (clipData != null) {
                for (i in 0 until clipData.itemCount) {
                    val uri = clipData.getItemAt(i).uri
                    if (uri != null) {
                        processUri(uri, stagingDir, list)
                    }
                }
            } else if (data.data != null) {
                processUri(data.data!!, stagingDir, list)
            }
            res?.success(list)
        } else if (requestCode == REQ_PICK_DIR) {
            val res = pendingPickDirResult
            pendingPickDirResult = null
            if (resultCode != Activity.RESULT_OK || data?.data == null) {
                res?.success(emptyList<Map<String, Any>>())
                return
            }

            val treeUri = data.data!!
            try {
                contentResolver.takePersistableUriPermission(
                    treeUri,
                    Intent.FLAG_GRANT_READ_URI_PERMISSION
                )
            } catch (_: Exception) {}

            val list = mutableListOf<Map<String, Any>>()
            val stagingDir = File(cacheDir, "beside_tree_${System.currentTimeMillis()}").apply { mkdirs() }
            val rootDoc = DocumentFile.fromTreeUri(this, treeUri)
            if (rootDoc != null) {
                val rootName = rootDoc.name ?: "folder"
                collectTreeFiles(rootDoc, rootName, stagingDir, list)
            }
            res?.success(list)
        }
    }

    /**
     * Streams a stream InputStream into OutputStream in bounded 64 KB chunks.
     */
    private fun copyStreamBounded(input: InputStream, output: OutputStream) {
        val buffer = ByteArray(STREAM_CHUNK_BYTES)
        while (true) {
            val read = input.read(buffer)
            if (read <= 0) break
            output.write(buffer, 0, read)
        }
        output.flush()
    }

    /**
     * Attempts to open the containing folder or directory in an available Android file manager.
     */
    private fun openAndroidFolder(folder: File): Boolean {
        try {
            if (!folder.exists()) {
                folder.mkdirs()
            }
        } catch (_: Exception) {}

        // 1. Try FileProvider directory URI with "resource/folder" (Xiaomi/MIUI/HyperOS, Samsung, OEM file managers)
        try {
            val uri = FileProvider.getUriForFile(this, "$packageName.fileprovider", folder)
            val intent = Intent(Intent.ACTION_VIEW).apply {
                setDataAndType(uri, "resource/folder")
                addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_ACTIVITY_NEW_TASK)
            }
            if (intent.resolveActivity(packageManager) != null) {
                startActivity(intent)
                return true
            }
        } catch (_: Exception) {}

        // 2. Try FileProvider directory URI with DocumentsContract.Document.MIME_TYPE_DIR
        try {
            val uri = FileProvider.getUriForFile(this, "$packageName.fileprovider", folder)
            val intent = Intent(Intent.ACTION_VIEW).apply {
                setDataAndType(uri, DocumentsContract.Document.MIME_TYPE_DIR)
                addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_ACTIVITY_NEW_TASK)
            }
            if (intent.resolveActivity(packageManager) != null) {
                startActivity(intent)
                return true
            }
        } catch (_: Exception) {}

        // 3. Try DownloadManager.ACTION_VIEW_DOWNLOADS
        try {
            val downloadIntent = Intent(DownloadManager.ACTION_VIEW_DOWNLOADS).apply {
                addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
            }
            if (downloadIntent.resolveActivity(packageManager) != null) {
                startActivity(downloadIntent)
                return true
            }
        } catch (_: Exception) {}

        // 4. Try DocumentsContract with Documents.MIME_TYPE_DIR
        try {
            val extDir = Environment.getExternalStorageDirectory()
            val docUri = if (folder.absolutePath.startsWith(extDir.absolutePath)) {
                val rel = folder.absolutePath.substring(extDir.absolutePath.length).trimStart('/')
                DocumentsContract.buildDocumentUri("com.android.externalstorage.documents", "primary:$rel")
            } else {
                DocumentsContract.buildRootUri("com.android.externalstorage.documents", "root")
            }
            val intent = Intent(Intent.ACTION_VIEW).apply {
                setDataAndType(docUri, DocumentsContract.Document.MIME_TYPE_DIR)
                addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_ACTIVITY_NEW_TASK)
            }
            if (intent.resolveActivity(packageManager) != null) {
                startActivity(intent)
                return true
            }
        } catch (_: Exception) {}

        // 5. Try FileProvider directory URI with chooser
        try {
            val uri = FileProvider.getUriForFile(this, "$packageName.fileprovider", folder)
            val intent = Intent(Intent.ACTION_VIEW).apply {
                setDataAndType(uri, "*/*")
                addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_ACTIVITY_NEW_TASK)
            }
            startActivity(Intent.createChooser(intent, "Open Folder").apply {
                addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
            })
            return true
        } catch (_: Exception) {}

        // 6. Fallback: Generic GET_CONTENT chooser
        try {
            val intent = Intent(Intent.ACTION_GET_CONTENT).apply {
                type = "*/*"
                addCategory(Intent.CATEGORY_OPENABLE)
                addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
            }
            startActivity(Intent.createChooser(intent, "Files").apply {
                addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
            })
            return true
        } catch (_: Exception) {}

        return false
    }

    /**
     * Sanitizes a display name resolved from OpenableColumns and ensures it cannot escape
     * the staging directory.
     */
    private fun sanitizeStagingFileName(rawName: String?, fallbackMimeType: String?): String {
        val cleaned = (rawName ?: "")
            .replace('/', '_')
            .replace('\\', '_')
            .replace('\u0000', '_')
            .trim()
            .trimStart('.')
            .trimEnd('.', ' ')
        if (cleaned.isNotEmpty() && cleaned != "." && cleaned != "..") {
            return cleaned
        }
        val ext = if (!fallbackMimeType.isNullOrEmpty()) {
            MimeTypeMap.getSingleton().getExtensionFromMimeType(fallbackMimeType)
        } else {
            null
        }
        return if (!ext.isNullOrEmpty()) "shared_file.$ext" else "shared_file"
    }

    /**
     * Deduplicates colliding filenames inside a staging directory (`file (1).ext`, `file (2).ext`).
     */
    private fun resolveUniqueStagingFile(stagingDir: File, desiredName: String): File {
        val initial = File(stagingDir, desiredName)
        if (!initial.exists()) return initial

        val dotIndex = desiredName.lastIndexOf('.')
        val stem = if (dotIndex > 0) desiredName.substring(0, dotIndex) else desiredName
        val ext = if (dotIndex > 0) desiredName.substring(dotIndex) else ""

        var counter = 1
        while (counter <= 10000) {
            val candidate = File(stagingDir, "$stem ($counter)$ext")
            if (!candidate.exists()) {
                return candidate
            }
            counter++
        }
        return File(stagingDir, "${stem}_${System.nanoTime()}$ext")
    }

    /**
     * Validates that an incoming shared URI is strictly a non-internal `content://` URI
     * and does not point to Beside's own app-private files (`filesDir`, `cacheDir`, `dataDir`).
     */
    private fun isSafeExternalContentUri(uri: Uri): Boolean {
        val scheme = uri.scheme?.lowercase() ?: return false
        if (scheme != "content") {
            android.util.Log.w(TAG, "Rejected shared URI with non-content scheme: $scheme")
            return false
        }

        val authority = uri.authority?.lowercase() ?: ""
        val pkgLower = packageName.lowercase()
        if (authority.isEmpty() || authority == pkgLower || authority.startsWith("$pkgLower.")) {
            android.util.Log.w(TAG, "Rejected shared URI targeting app-internal authority: $authority")
            return false
        }

        val rawPath = uri.path ?: ""
        if (rawPath.contains("..") ||
            rawPath.contains("/$packageName/") ||
            rawPath.startsWith(applicationInfo.dataDir)
        ) {
            android.util.Log.w(TAG, "Rejected shared URI with internal or traversal path")
            return false
        }

        // Verify the underlying file descriptor target via /proc/self/fd/<fd>
        try {
            contentResolver.openFileDescriptor(uri, "r")?.use { pfd ->
                try {
                    val fdTarget = Os.readlink("/proc/self/fd/${pfd.fd}")
                    val canonicalTarget = try {
                        File(fdTarget).canonicalPath
                    } catch (_: Exception) {
                        fdTarget
                    }
                    val dataDirPath = try {
                        File(applicationInfo.dataDir).canonicalPath
                    } catch (_: Exception) {
                        applicationInfo.dataDir
                    }
                    val filesDirPath = try {
                        filesDir.canonicalPath
                    } catch (_: Exception) {
                        filesDir.absolutePath
                    }
                    val cacheDirPath = try {
                        cacheDir.canonicalPath
                    } catch (_: Exception) {
                        cacheDir.absolutePath
                    }
                    if (canonicalTarget.startsWith(dataDirPath) ||
                        canonicalTarget.startsWith(filesDirPath) ||
                        canonicalTarget.startsWith(cacheDirPath) ||
                        canonicalTarget.contains("/data/data/$packageName") ||
                        canonicalTarget.contains("/data/user/0/$packageName")
                    ) {
                        android.util.Log.w(TAG, "Rejected shared URI resolving to app-private storage")
                        return false
                    }
                } catch (_: Exception) {
                    // Pipe/socket descriptors from virtual content providers may not resolve to a filesystem path
                }
            } ?: return false
        } catch (e: Exception) {
            android.util.Log.w(TAG, "Could not open shared URI descriptor: ${e.message}")
            return false
        }

        return true
    }

    private fun processUri(
        uri: Uri,
        stagingDir: File,
        list: MutableList<Map<String, Any>>,
        enforceExternalCheck: Boolean = false
    ): Boolean {
        if (enforceExternalCheck && !isSafeExternalContentUri(uri)) {
            return false
        }

        var rawName: String? = null
        var queriedSize = 0L
        try {
            contentResolver.query(
                uri,
                arrayOf(OpenableColumns.DISPLAY_NAME, OpenableColumns.SIZE),
                null,
                null,
                null
            )?.use { cursor ->
                if (cursor.moveToFirst()) {
                    val nameIndex = cursor.getColumnIndex(OpenableColumns.DISPLAY_NAME)
                    val sizeIndex = cursor.getColumnIndex(OpenableColumns.SIZE)
                    if (nameIndex != -1 && !cursor.isNull(nameIndex)) {
                        rawName = cursor.getString(nameIndex)
                    }
                    if (sizeIndex != -1 && !cursor.isNull(sizeIndex)) {
                        queriedSize = cursor.getLong(sizeIndex)
                    }
                }
            }
        } catch (e: Exception) {
            android.util.Log.w(TAG, "OpenableColumns query failed: ${e.message}")
        }

        val mimeType = try {
            contentResolver.getType(uri)
        } catch (_: Exception) {
            null
        }
        val safeName = sanitizeStagingFileName(rawName ?: uri.lastPathSegment, mimeType)
        val destFile = resolveUniqueStagingFile(stagingDir, safeName)
        val finalName = destFile.name

        return try {
            val stream = contentResolver.openInputStream(uri) ?: return false
            stream.use { input ->
                destFile.outputStream().use { output ->
                    copyStreamBounded(input, output)
                }
            }
            val finalSize = if (destFile.exists()) destFile.length() else queriedSize
            list.add(
                mapOf(
                    "localPath" to destFile.absolutePath,
                    "relpath" to finalName,
                    "name" to finalName,
                    "size" to finalSize
                )
            )
            true
        } catch (e: Exception) {
            try {
                if (destFile.exists()) destFile.delete()
            } catch (_: Exception) {}
            android.util.Log.e(TAG, "Failed to stage file $finalName: ${e.message}")
            false
        }
    }

    private fun collectTreeFiles(
        doc: DocumentFile,
        currentRelPath: String,
        stagingDir: File,
        list: MutableList<Map<String, Any>>
    ) {
        if (doc.isDirectory) {
            doc.listFiles().forEach { child ->
                val childName = child.name ?: "item"
                val childRel = "$currentRelPath/$childName"
                collectTreeFiles(child, childRel, stagingDir, list)
            }
        } else if (doc.isFile) {
            val destFile = File(stagingDir, currentRelPath)
            destFile.parentFile?.mkdirs()
            try {
                contentResolver.openInputStream(doc.uri)?.use { input ->
                    destFile.outputStream().use { output ->
                        copyStreamBounded(input, output)
                    }
                }
                list.add(
                    mapOf(
                        "localPath" to destFile.absolutePath,
                        "relpath" to currentRelPath,
                        "name" to (doc.name ?: destFile.name),
                        "size" to destFile.length()
                    )
                )
            } catch (e: Exception) {
                android.util.Log.e(TAG, "Failed to copy tree file $currentRelPath: ${e.message}")
            }
        }
    }

    /**
     * Cleans up old share and picker staging directories in cacheDir on startup
     * or on scheduled sweep. Only deletes directories older than [maxAgeMillis]
     * (default 1 hour = 3,600,000 ms).
     */
    private fun cleanupOldStagingDirectories(maxAgeMillis: Long = 3600_000L) {
        try {
            val children = cacheDir.listFiles() ?: return
            val now = System.currentTimeMillis()
            for (child in children) {
                if (child.isDirectory &&
                    (child.name.startsWith("beside_share_") ||
                        child.name.startsWith("beside_staging_") ||
                        child.name.startsWith("beside_tree_"))
                ) {
                    if (now - child.lastModified() >= maxAgeMillis) {
                        child.deleteRecursively()
                    }
                }
            }
        } catch (e: Exception) {
            android.util.Log.w(TAG, "Failed to clean old staging dirs: ${e.message}")
        }
    }

    private fun cleanupShareStagingDirectory(stagingDirPath: String?) {
        try {
            if (!stagingDirPath.isNullOrEmpty()) {
                val dir = File(stagingDirPath)
                val canonicalCache = cacheDir.canonicalPath
                val canonicalDir = dir.canonicalPath
                if (canonicalDir.startsWith(canonicalCache) &&
                    dir.exists() &&
                    dir.name.startsWith("beside_share_")
                ) {
                    dir.deleteRecursively()
                }
            } else {
                val children = cacheDir.listFiles() ?: return
                for (child in children) {
                    if (child.isDirectory && child.name.startsWith("beside_share_")) {
                        child.deleteRecursively()
                    }
                }
            }
        } catch (e: Exception) {
            android.util.Log.w(TAG, "Failed to clean share staging dir: ${e.message}")
        }
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        handleIntent(intent)
    }

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        if (savedInstanceState == null) {
            cleanupOldStagingDirectories(3600_000L)
        }
        initAndroidKeystoreDek()
        handleIntent(intent)
    }

    private fun initAndroidKeystoreDek() {
        try {
            val alias = "beside_identity_master_key_v1"
            val keyStore = KeyStore.getInstance("AndroidKeyStore").apply { load(null) }
            val secretKey: SecretKey = if (keyStore.containsAlias(alias)) {
                (keyStore.getEntry(alias, null) as KeyStore.SecretKeyEntry).secretKey
            } else {
                val keyGen = KeyGenerator.getInstance(KeyProperties.KEY_ALGORITHM_AES, "AndroidKeyStore")
                val spec = KeyGenParameterSpec.Builder(
                    alias,
                    KeyProperties.PURPOSE_ENCRYPT or KeyProperties.PURPOSE_DECRYPT
                )
                    .setBlockModes(KeyProperties.BLOCK_MODE_GCM)
                    .setEncryptionPaddings(KeyProperties.ENCRYPTION_PADDING_NONE)
                    .setKeySize(256)
                    .build()
                keyGen.init(spec)
                keyGen.generateKey()
            }

            val wrappedFile = File(filesDir, "keystore_dek.wrapped")
            val dekBytes: ByteArray = if (wrappedFile.exists()) {
                val blob = wrappedFile.readBytes()
                val ivLen = blob[0].toInt() and 0xFF
                val iv = blob.copyOfRange(1, 1 + ivLen)
                val ciphertext = blob.copyOfRange(1 + ivLen, blob.size)
                val cipher = Cipher.getInstance("AES/GCM/NoPadding")
                cipher.init(Cipher.DECRYPT_MODE, secretKey, GCMParameterSpec(128, iv))
                cipher.doFinal(ciphertext)
            } else {
                val rawDek = ByteArray(32)
                SecureRandom().nextBytes(rawDek)
                val cipher = Cipher.getInstance("AES/GCM/NoPadding")
                cipher.init(Cipher.ENCRYPT_MODE, secretKey)
                val iv = cipher.iv
                val ciphertext = cipher.doFinal(rawDek)
                val out = ByteArray(1 + iv.size + ciphertext.size)
                out[0] = iv.size.toByte()
                System.arraycopy(iv, 0, out, 1, iv.size)
                System.arraycopy(ciphertext, 0, out, 1 + iv.size, ciphertext.size)
                wrappedFile.writeBytes(out)
                rawDek
            }

            val hex = dekBytes.joinToString("") { "%02x".format(it) }
            Os.setenv("BESIDE_KEYSTORE_DEK_HEX", hex, true)
            dekBytes.fill(0)
        } catch (e: Exception) {
            android.util.Log.e(TAG, "AndroidKeyStore DEK init failed: ${e.message}")
        }
    }

    @Suppress("DEPRECATION")
    private fun extractSingleStreamUri(intent: Intent): Uri? {
        return if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            intent.getParcelableExtra(Intent.EXTRA_STREAM, Uri::class.java)
        } else {
            intent.getParcelableExtra(Intent.EXTRA_STREAM) as? Uri
        }
    }

    @Suppress("DEPRECATION")
    private fun extractMultipleStreamUris(intent: Intent): List<Uri> {
        val list = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            intent.getParcelableArrayListExtra(Intent.EXTRA_STREAM, Uri::class.java)
        } else {
            intent.getParcelableArrayListExtra<Uri>(Intent.EXTRA_STREAM)
        }
        return list ?: emptyList()
    }

    private fun handleIntent(intent: Intent?) {
        if (intent == null) return

        if (intent.action == "com.beside.app.SET_LOCKS_ENABLED") {
            val enabled = intent.getBooleanExtra("enabled", true)
            NetworkLocksController.locksEnabled = enabled
            android.util.Log.d(TAG, "NetworkLocksController.locksEnabled set via Intent to $enabled")
            return
        }

        val action = intent.action ?: return
        if (action != Intent.ACTION_SEND && action != Intent.ACTION_SEND_MULTIPLE) {
            return
        }

        // Guard against re-processing on rotation or history launch
        if ((intent.flags and Intent.FLAG_ACTIVITY_LAUNCHED_FROM_HISTORY) != 0) {
            return
        }
        if (intent.getBooleanExtra(EXTRA_SHARE_HANDLED, false)) {
            return
        }
        intent.putExtra(EXTRA_SHARE_HANDLED, true)

        val candidateUris = mutableListOf<Uri>()
        val seenUriStrings = mutableSetOf<String>()

        if (action == Intent.ACTION_SEND) {
            extractSingleStreamUri(intent)?.let { uri ->
                if (seenUriStrings.add(uri.toString())) {
                    candidateUris.add(uri)
                }
            }
        } else if (action == Intent.ACTION_SEND_MULTIPLE) {
            for (uri in extractMultipleStreamUris(intent)) {
                if (seenUriStrings.add(uri.toString())) {
                    candidateUris.add(uri)
                }
            }
        }

        // Also inspect ClipData for stream URIs if EXTRA_STREAM was omitted
        val clipData = intent.clipData
        if (clipData != null) {
            for (i in 0 until clipData.itemCount) {
                val uri = clipData.getItemAt(i)?.uri
                if (uri != null && seenUriStrings.add(uri.toString())) {
                    candidateUris.add(uri)
                }
            }
        }

        if (candidateUris.isNotEmpty()) {
            val stagingDir = File(cacheDir, "beside_share_${System.currentTimeMillis()}").apply { mkdirs() }
            val stagedFiles = mutableListOf<Map<String, Any>>()
            var rejectedCount = 0

            for (uri in candidateUris) {
                val ok = processUri(uri, stagingDir, stagedFiles, enforceExternalCheck = true)
                if (!ok) {
                    rejectedCount++
                }
            }

            if (stagedFiles.isEmpty()) {
                stagingDir.deleteRecursively()
                val rejectedPayload = mapOf<String, Any?>(
                    "type" to "rejected",
                    "text" to null,
                    "files" to emptyList<Map<String, Any>>(),
                    "stagingDir" to null,
                    "rejectedCount" to rejectedCount,
                    "error" to "The shared item could not be accessed or used an unsupported internal URI."
                )
                dispatchOrQueueSharedPayload(rejectedPayload)
            } else {
                val filesPayload = mapOf<String, Any?>(
                    "type" to "files",
                    "text" to null,
                    "files" to stagedFiles,
                    "stagingDir" to stagingDir.absolutePath,
                    "rejectedCount" to rejectedCount,
                    "error" to null
                )
                dispatchOrQueueSharedPayload(filesPayload)
            }
            return
        }

        // Shared plain text (Intent.EXTRA_TEXT)
        val sharedText = intent.getCharSequenceExtra(Intent.EXTRA_TEXT)?.toString()
            ?: intent.getStringExtra(Intent.EXTRA_TEXT)
        if (!sharedText.isNullOrBlank()) {
            val textPayload = mapOf<String, Any?>(
                "type" to "text",
                "text" to sharedText,
                "files" to emptyList<Map<String, Any>>(),
                "stagingDir" to null,
                "rejectedCount" to 0,
                "error" to null
            )
            dispatchOrQueueSharedPayload(textPayload)
        }
    }

    private fun dispatchOrQueueSharedPayload(payload: Map<String, Any?>) {
        val channel = safMethodChannel
        if (channel != null && dartShareListenerReady) {
            channel.invokeMethod("onExternalSharePayload", payload)
        } else {
            pendingSharedPayload = payload
        }
    }

    private fun notifyDartNetworkChanged(event: String) {
        runOnUiThread {
            if (event != "lost" && (isActivityResumed || backgroundVisibilityEnabled || NetworkLocksController.areTransferLocksHeld())) {
                NetworkLocksController.refreshMulticastLock(this@MainActivity)
            }
            locksMethodChannel?.invokeMethod(
                "onNetworkChanged",
                mapOf("event" to event)
            )
        }
    }

    private fun registerConnectivityCallback() {
        unregisterConnectivityCallback()
        try {
            val cm = applicationContext.getSystemService(Context.CONNECTIVITY_SERVICE) as? ConnectivityManager
                ?: return
            knownNetworkSignatures.clear()

            // Wi-Fi / Ethernet are tracked by transport instead of "default network" only: a
            // LAN-only Wi-Fi (PC hotspot, router without internet) never becomes the default
            // network while mobile data is up, so a default-network callback would never
            // report it and discovery would stay dead until an app restart.
            val lanRequest = NetworkRequest.Builder()
                .addTransportType(NetworkCapabilities.TRANSPORT_WIFI)
                .addTransportType(NetworkCapabilities.TRANSPORT_ETHERNET)
                .build()
            val lanCallback = createNetworkCallback(isLanCallback = true)
            cm.registerNetworkCallback(lanRequest, lanCallback)
            connectivityCallbacks.add(lanCallback)

            // Default network too (USB tethering, VPN-less fallbacks). Events for a network
            // already reported by the callback above are de-duplicated by handle/signature.
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.N) {
                val defaultCallback = createNetworkCallback(isLanCallback = false)
                cm.registerDefaultNetworkCallback(defaultCallback)
                connectivityCallbacks.add(defaultCallback)
            }
        } catch (e: Exception) {
            android.util.Log.w(TAG, "Failed to register ConnectivityManager callback: ${e.message}")
        }
    }

    /**
     * Builds a callback that forwards only MEANINGFUL changes to Dart: a network appearing,
     * disappearing, or its interface / IP addresses changing. `onCapabilitiesChanged` is
     * intentionally NOT forwarded: it fires on every signal-strength update, and each
     * forward would refresh the multicast lock, re-check the binding and re-query discovery.
     */
    private fun createNetworkCallback(isLanCallback: Boolean): ConnectivityManager.NetworkCallback {
        val prefix = if (isLanCallback) 1L else 2L
        return object : ConnectivityManager.NetworkCallback() {
            private fun keyFor(network: Network): Long = (network.networkHandle shl 2) or prefix

            override fun onAvailable(network: Network) {
                if (isLanCallback) {
                    bindWifiIfLanOnly(network)
                }
                val handle = keyFor(network)
                val isNew = synchronized(knownNetworkSignatures) {
                    if (knownNetworkSignatures.containsKey(handle)) {
                        false
                    } else {
                        knownNetworkSignatures[handle] = ""
                        true
                    }
                }
                if (isNew) notifyDartNetworkChanged("available")
            }

            override fun onLost(network: Network) {
                if (isLanCallback) {
                    unbindWifiIfBound(network)
                }
                val wasKnown = synchronized(knownNetworkSignatures) {
                    knownNetworkSignatures.remove(keyFor(network)) != null
                }
                if (wasKnown) notifyDartNetworkChanged("lost")
            }

            override fun onLinkPropertiesChanged(network: Network, linkProperties: LinkProperties) {
                val signature = linkSignature(linkProperties)
                val changed = synchronized(knownNetworkSignatures) {
                    val previous = knownNetworkSignatures.put(keyFor(network), signature)
                    previous != signature
                }
                if (changed) notifyDartNetworkChanged("linkPropertiesChanged")
            }
        }
    }

    private var boundLanNetworkHandle: Long? = null

    private fun bindWifiIfLanOnly(network: Network) {
        try {
            val cm = applicationContext.getSystemService(Context.CONNECTIVITY_SERVICE) as? ConnectivityManager ?: return
            val caps = cm.getNetworkCapabilities(network) ?: return
            val isWifi = caps.hasTransport(NetworkCapabilities.TRANSPORT_WIFI)
            val hasInternet = caps.hasCapability(NetworkCapabilities.NET_CAPABILITY_INTERNET)
            if (isWifi && !hasInternet) {
                cm.bindProcessToNetwork(network)
                boundLanNetworkHandle = network.networkHandle
                android.util.Log.i(TAG, "Bound process to LAN-only Wi-Fi network so cellular does not hijack LAN traffic")
            }
        } catch (e: Exception) {
            android.util.Log.w(TAG, "bindWifiIfLanOnly failed: ${e.message}")
        }
    }

    private fun unbindWifiIfBound(network: Network) {
        try {
            if (boundLanNetworkHandle == network.networkHandle) {
                val cm = applicationContext.getSystemService(Context.CONNECTIVITY_SERVICE) as? ConnectivityManager ?: return
                cm.bindProcessToNetwork(null)
                boundLanNetworkHandle = null
            }
        } catch (_: Exception) {}
    }

    /** Stable fingerprint of a link: interface name plus sorted IP addresses. */
    private fun linkSignature(lp: LinkProperties): String {
        val addrs = lp.linkAddresses.map { it.address.hostAddress ?: "" }.sorted().joinToString(",")
        return "${lp.interfaceName}|$addrs"
    }

    private fun unregisterConnectivityCallback() {
        val callbacks = connectivityCallbacks.toList()
        connectivityCallbacks.clear()
        synchronized(knownNetworkSignatures) { knownNetworkSignatures.clear() }
        if (callbacks.isEmpty()) return
        val cm = applicationContext.getSystemService(Context.CONNECTIVITY_SERVICE) as? ConnectivityManager
        for (callback in callbacks) {
            try {
                cm?.unregisterNetworkCallback(callback)
            } catch (_: Exception) {}
        }
    }

    override fun onResume() {
        super.onResume()
        isActivityResumed = true
        NetworkLocksController.refreshMulticastLock(this)
    }

    override fun onPause() {
        isActivityResumed = false
        if (!NetworkLocksController.areTransferLocksHeld() && !backgroundVisibilityEnabled) {
            NetworkLocksController.releaseMulticastLock()
        }
        super.onPause()
    }

    override fun onDestroy() {
        unregisterConnectivityCallback()
        locksMethodChannel = null
        activeMethodChannel = null
        safMethodChannel = null
        if (!backgroundVisibilityEnabled) {
            NetworkLocksController.releaseAllLocks()
        }
        super.onDestroy()
    }
}
