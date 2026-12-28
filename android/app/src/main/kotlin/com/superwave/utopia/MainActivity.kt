package com.superwave.utopia

import android.content.ContentValues
import android.content.Context
import android.content.Intent
import android.graphics.Bitmap
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.pdf.PdfRenderer
import android.media.AudioAttributes
import android.media.MediaScannerConnection
import android.os.Build
import android.os.Environment
import android.os.Handler
import android.os.Looper
import android.os.ParcelFileDescriptor
import android.os.VibrationAttributes
import android.os.VibrationEffect
import android.os.Vibrator
import android.os.VibratorManager
import android.provider.MediaStore
import android.provider.Settings
import android.view.WindowManager
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.ByteArrayOutputStream
import java.io.File
import java.io.FileInputStream
import java.util.concurrent.Executors

class MainActivity : FlutterActivity() {
    private val pdfExecutor = Executors.newSingleThreadExecutor()
    private val downloadExecutor = Executors.newSingleThreadExecutor()
    private val mainHandler = Handler(Looper.getMainLooper())

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)

        MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            "utopia_app/app_update",
        ).setMethodCallHandler { call, result ->
            when (call.method) {
                "isBatteryOptimizationIgnored" -> {
                    result.success(isBatteryOptimizationIgnored())
                }

                "requestIgnoreBatteryOptimization" -> {
                    requestIgnoreBatteryOptimization()
                    result.success(null)
                }

                "restartApp" -> {
                    restartApp()
                    result.success(null)
                }

                "getDeviceInfo" -> {
                    result.success(
                        mapOf(
                            "manufacturer" to Build.MANUFACTURER,
                            "brand" to Build.BRAND,
                            "model" to Build.MODEL,
                            "release" to Build.VERSION.RELEASE,
                            "sdkInt" to Build.VERSION.SDK_INT,
                            "abi" to (Build.SUPPORTED_ABIS.firstOrNull() ?: ""),
                        ),
                    )
                }

                else -> result.notImplemented()
            }
        }

        MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            "utopia_app/pdf_renderer",
        ).setMethodCallHandler { call, result ->
            when (call.method) {
                "getPageCount" -> {
                    val path = call.argument<String>("path")
                    if (path.isNullOrBlank()) {
                        result.error("INVALID_PATH", "PDF path is required", null)
                        return@setMethodCallHandler
                    }
                    pdfExecutor.execute {
                        try {
                            val count = readPdfPageCount(path)
                            mainHandler.post { result.success(count) }
                        } catch (e: Exception) {
                            mainHandler.post {
                                result.error("PDF_ERROR", e.message ?: "Failed to open PDF", null)
                            }
                        }
                    }
                }

                "getPageAspectRatios" -> {
                    val path = call.argument<String>("path")
                    if (path.isNullOrBlank()) {
                        result.error("INVALID_PATH", "PDF path is required", null)
                        return@setMethodCallHandler
                    }
                    pdfExecutor.execute {
                        try {
                            val ratios = readPdfPageAspectRatios(path)
                            mainHandler.post { result.success(ratios) }
                        } catch (e: Exception) {
                            mainHandler.post {
                                result.error("PDF_ERROR", e.message ?: "Failed to read PDF metadata", null)
                            }
                        }
                    }
                }

                "renderPage" -> {
                    val path = call.argument<String>("path")
                    val pageIndex = call.argument<Int>("pageIndex") ?: 0
                    val widthPx = call.argument<Int>("widthPx") ?: 1080
                    if (path.isNullOrBlank()) {
                        result.error("INVALID_PATH", "PDF path is required", null)
                        return@setMethodCallHandler
                    }
                    pdfExecutor.execute {
                        try {
                            val bytes = renderPdfPageBytes(path, pageIndex, widthPx)
                            mainHandler.post { result.success(bytes) }
                        } catch (e: Exception) {
                            mainHandler.post {
                                result.error("PDF_RENDER_ERROR", e.message ?: "Failed to render PDF page", null)
                            }
                        }
                    }
                }

                else -> result.notImplemented()
            }
        }

        MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            "utopia_app/downloads",
        ).setMethodCallHandler { call, result ->
            when (call.method) {
                "saveToDownloads" -> {
                    val sourcePath = call.argument<String>("sourcePath")
                    val fileName = call.argument<String>("fileName")
                    val mimeType = call.argument<String>("mimeType") ?: "application/octet-stream"
                    val subFolder = call.argument<String>("subFolder") ?: "Utopia"
                    if (sourcePath.isNullOrBlank() || fileName.isNullOrBlank()) {
                        result.error("INVALID_ARGS", "sourcePath and fileName are required", null)
                        return@setMethodCallHandler
                    }
                    downloadExecutor.execute {
                        try {
                            val saved = saveFileToDownloads(sourcePath, fileName, mimeType, subFolder)
                            mainHandler.post { result.success(saved) }
                        } catch (e: Exception) {
                            mainHandler.post {
                                result.error("SAVE_FAILED", e.message ?: "Failed to save file", null)
                            }
                        }
                    }
                }

                else -> result.notImplemented()
            }
        }

        MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            "utopia_app/display",
        ).setMethodCallHandler { call, result ->
            when (call.method) {
                "getBrightness" -> {
                    val lp = window.attributes
                    if (lp.screenBrightness >= 0f) {
                        result.success(lp.screenBrightness.toDouble().coerceIn(0.0, 1.0))
                    } else {
                        result.success(null)
                    }
                }

                "setBrightness" -> {
                    val value = call.argument<Double>("brightness")
                    val lp = window.attributes
                    lp.screenBrightness = if (value == null) {
                        WindowManager.LayoutParams.BRIGHTNESS_OVERRIDE_NONE
                    } else {
                        value.toFloat().coerceIn(0.01f, 1.0f)
                    }
                    window.attributes = lp
                    result.success(null)
                }

                "resetBrightness" -> {
                    val lp = window.attributes
                    lp.screenBrightness = WindowManager.LayoutParams.BRIGHTNESS_OVERRIDE_NONE
                    window.attributes = lp
                    result.success(null)
                }

                else -> result.notImplemented()
            }
        }

        MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            "utopia_app/haptics",
        ).setMethodCallHandler { call, result ->
            when (call.method) {
                "smoothSuccess" -> result.success(playSmoothSuccessHaptic())
                else -> result.notImplemented()
            }
        }
    }

    override fun onDestroy() {
        pdfExecutor.shutdownNow()
        downloadExecutor.shutdownNow()
        super.onDestroy()
    }

    private fun readPdfPageCount(path: String): Int {
        val file = File(path)
        if (!file.exists()) {
            throw IllegalStateException("PDF file does not exist")
        }
        val pfd = ParcelFileDescriptor.open(file, ParcelFileDescriptor.MODE_READ_ONLY)
        pfd.use { descriptor ->
            PdfRenderer(descriptor).use { renderer ->
                return renderer.pageCount
            }
        }
    }

    private fun readPdfPageAspectRatios(path: String): List<Double> {
        val file = File(path)
        if (!file.exists()) {
            throw IllegalStateException("PDF file does not exist")
        }
        val pfd = ParcelFileDescriptor.open(file, ParcelFileDescriptor.MODE_READ_ONLY)
        pfd.use { descriptor ->
            PdfRenderer(descriptor).use { renderer ->
                val count = renderer.pageCount
                val ratios = ArrayList<Double>(count)
                for (i in 0 until count) {
                    renderer.openPage(i).use { page ->
                        val w = page.width.coerceAtLeast(1).toDouble()
                        val h = page.height.coerceAtLeast(1).toDouble()
                        ratios.add((w / h).coerceIn(0.25, 4.0))
                    }
                }
                return ratios
            }
        }
    }

    private fun renderPdfPageBytes(path: String, pageIndex: Int, targetWidthPx: Int): ByteArray {
        val file = File(path)
        if (!file.exists()) {
            throw IllegalStateException("PDF file does not exist")
        }
        val clampedWidth = targetWidthPx.coerceIn(240, 2200)
        val pfd = ParcelFileDescriptor.open(file, ParcelFileDescriptor.MODE_READ_ONLY)
        pfd.use { descriptor ->
            PdfRenderer(descriptor).use { renderer ->
                if (pageIndex < 0 || pageIndex >= renderer.pageCount) {
                    throw IndexOutOfBoundsException("Invalid page index $pageIndex")
                }
                renderer.openPage(pageIndex).use { page ->
                    val safeWidth = page.width.coerceAtLeast(1)
                    val safeHeight = page.height.coerceAtLeast(1)
                    val renderHeight = ((clampedWidth.toFloat() / safeWidth.toFloat()) * safeHeight.toFloat())
                        .toInt()
                        .coerceIn(120, 4096)

                    val bitmap = Bitmap.createBitmap(
                        clampedWidth,
                        renderHeight,
                        Bitmap.Config.ARGB_8888,
                    )
                    try {
                        val canvas = Canvas(bitmap)
                        canvas.drawColor(Color.WHITE)
                        page.render(
                            bitmap,
                            null,
                            null,
                            PdfRenderer.Page.RENDER_MODE_FOR_DISPLAY,
                        )
                        val stream = ByteArrayOutputStream()
                        bitmap.compress(Bitmap.CompressFormat.JPEG, 90, stream)
                        return stream.toByteArray()
                    } finally {
                        bitmap.recycle()
                    }
                }
            }
        }
    }

    private fun isBatteryOptimizationIgnored(): Boolean {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
            val pm = getSystemService(android.content.Context.POWER_SERVICE) as android.os.PowerManager
            return pm.isIgnoringBatteryOptimizations(packageName)
        }
        return true
    }

    private fun requestIgnoreBatteryOptimization() {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
            val intent = Intent().apply {
                action = Settings.ACTION_IGNORE_BATTERY_OPTIMIZATION_SETTINGS
                addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
            }
            try {
                startActivity(intent)
            } catch (e: Exception) {
                // Fallback
            }
        }
    }

    private fun saveFileToDownloads(
        sourcePath: String,
        rawFileName: String,
        mimeType: String,
        rawSubFolder: String,
    ): Map<String, String> {
        val sourceFile = File(sourcePath)
        if (!sourceFile.exists()) {
            throw IllegalStateException("Source file does not exist")
        }
        val safeSubFolder = rawSubFolder.trim().ifEmpty { "Utopia" }.replace(Regex("[^A-Za-z0-9._-]"), "_")
        val safeFileName = rawFileName.trim().ifEmpty { "utopia_file" }.replace(Regex("[\\\\/:*?\"<>|]"), "_")

        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            val relativePath = "${Environment.DIRECTORY_DOWNLOADS}/$safeSubFolder"
            val values = ContentValues().apply {
                put(MediaStore.Downloads.DISPLAY_NAME, safeFileName)
                put(MediaStore.Downloads.MIME_TYPE, mimeType)
                put(MediaStore.Downloads.RELATIVE_PATH, relativePath)
                put(MediaStore.Downloads.IS_PENDING, 1)
            }
            val resolver = applicationContext.contentResolver
            val uri = resolver.insert(MediaStore.Downloads.EXTERNAL_CONTENT_URI, values)
                ?: throw IllegalStateException("Could not create download entry")

            try {
                resolver.openOutputStream(uri)?.use { out ->
                    FileInputStream(sourceFile).use { input ->
                        input.copyTo(out)
                    }
                } ?: throw IllegalStateException("Could not open output stream")

                val doneValues = ContentValues().apply {
                    put(MediaStore.Downloads.IS_PENDING, 0)
                }
                resolver.update(uri, doneValues, null, null)

                var actualName = safeFileName
                var actualPath = ""
                resolver.query(
                    uri,
                    arrayOf(MediaStore.Downloads.DISPLAY_NAME, MediaStore.MediaColumns.DATA),
                    null,
                    null,
                    null,
                )?.use { cursor ->
                    if (cursor.moveToFirst()) {
                        val nameIdx = cursor.getColumnIndex(MediaStore.Downloads.DISPLAY_NAME)
                        if (nameIdx >= 0) {
                            actualName = cursor.getString(nameIdx) ?: safeFileName
                        }
                        val dataIdx = cursor.getColumnIndex(MediaStore.MediaColumns.DATA)
                        if (dataIdx >= 0) {
                            actualPath = cursor.getString(dataIdx) ?: ""
                        }
                    }
                }

                return mapOf(
                    "displayPath" to "Downloads/$safeSubFolder/$actualName",
                    "fileName" to actualName,
                    "filePath" to actualPath,
                    "uri" to uri.toString(),
                )
            } catch (e: Exception) {
                resolver.delete(uri, null, null)
                throw e
            }
        } else {
            @Suppress("DEPRECATION")
            val baseDownloads = Environment.getExternalStoragePublicDirectory(Environment.DIRECTORY_DOWNLOADS)
            val targetDir = File(baseDownloads, safeSubFolder)
            if (!targetDir.exists()) {
                targetDir.mkdirs()
            }
            val dotIdx = safeFileName.lastIndexOf('.')
            val stem = if (dotIdx > 0) safeFileName.substring(0, dotIdx) else safeFileName
            val ext = if (dotIdx > 0) safeFileName.substring(dotIdx) else ""
            var targetFile = File(targetDir, safeFileName)
            var counter = 1
            while (targetFile.exists()) {
                targetFile = File(targetDir, "$stem ($counter)$ext")
                counter++
            }
            FileInputStream(sourceFile).use { input ->
                targetFile.outputStream().use { out ->
                    input.copyTo(out)
                }
            }
            MediaScannerConnection.scanFile(
                applicationContext,
                arrayOf(targetFile.absolutePath),
                arrayOf(mimeType),
                null,
            )
            return mapOf(
                "displayPath" to "Downloads/$safeSubFolder/${targetFile.name}",
                "fileName" to targetFile.name,
                "filePath" to targetFile.absolutePath,
                "uri" to "",
            )
        }
    }

    private fun getActiveVibrator(): Vibrator? {
        return if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
            val manager = getSystemService(Context.VIBRATOR_MANAGER_SERVICE) as? VibratorManager
            manager?.defaultVibrator
        } else {
            @Suppress("DEPRECATION")
            getSystemService(Context.VIBRATOR_SERVICE) as? Vibrator
        }
    }

    private fun vibrateWithTouchAttributes(vibrator: Vibrator, effect: VibrationEffect) {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            val attrs = VibrationAttributes.Builder()
                .setUsage(VibrationAttributes.USAGE_TOUCH)
                .build()
            vibrator.vibrate(effect, attrs)
        } else if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            @Suppress("DEPRECATION")
            val attrs = AudioAttributes.Builder()
                .setUsage(AudioAttributes.USAGE_ASSISTANCE_SONIFICATION)
                .setContentType(AudioAttributes.CONTENT_TYPE_SONIFICATION)
                .build()
            @Suppress("DEPRECATION")
            vibrator.vibrate(effect, attrs)
        }
    }

    private fun playSmoothSuccessHaptic(): Boolean {
        val vibrator = getActiveVibrator() ?: return false
        if (!vibrator.hasVibrator()) return false

        return try {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
                if (vibrator.areAllPrimitivesSupported(
                        VibrationEffect.Composition.PRIMITIVE_QUICK_RISE,
                        VibrationEffect.Composition.PRIMITIVE_TICK,
                    )
                ) {
                    val effect = VibrationEffect.startComposition()
                        .addPrimitive(VibrationEffect.Composition.PRIMITIVE_QUICK_RISE, 0.40f)
                        .addPrimitive(VibrationEffect.Composition.PRIMITIVE_TICK, 0.65f, 28)
                        .compose()
                    vibrateWithTouchAttributes(vibrator, effect)
                    return true
                }
                if (vibrator.areAllPrimitivesSupported(
                        VibrationEffect.Composition.PRIMITIVE_LOW_TICK,
                        VibrationEffect.Composition.PRIMITIVE_TICK,
                    )
                ) {
                    val effect = VibrationEffect.startComposition()
                        .addPrimitive(VibrationEffect.Composition.PRIMITIVE_LOW_TICK, 0.45f)
                        .addPrimitive(VibrationEffect.Composition.PRIMITIVE_TICK, 0.70f, 44)
                        .compose()
                    vibrateWithTouchAttributes(vibrator, effect)
                    return true
                }
            } else if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
                if (vibrator.areAllPrimitivesSupported(VibrationEffect.Composition.PRIMITIVE_TICK)) {
                    val effect = VibrationEffect.startComposition()
                        .addPrimitive(VibrationEffect.Composition.PRIMITIVE_TICK, 0.45f)
                        .addPrimitive(VibrationEffect.Composition.PRIMITIVE_TICK, 0.70f, 52)
                        .compose()
                    vibrateWithTouchAttributes(vibrator, effect)
                    return true
                }
            }

            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O && vibrator.hasAmplitudeControl()) {
                val timings = longArrayOf(12, 14, 18, 16, 12, 38, 12, 16, 12)
                val amplitudes = intArrayOf(28, 62, 108, 96, 42, 0, 44, 78, 28)
                val effect = VibrationEffect.createWaveform(timings, amplitudes, -1)
                vibrateWithTouchAttributes(vibrator, effect)
                return true
            }

            false
        } catch (_: Exception) {
            false
        }
    }

    private fun restartApp() {
        val intent = Intent(this, MainActivity::class.java).apply {
            addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_CLEAR_TASK)
        }
        startActivity(intent)
        finish()
    }
}
