package com.superwave.utopia

import android.content.Intent
import android.graphics.Bitmap
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.pdf.PdfRenderer
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.os.ParcelFileDescriptor
import android.provider.Settings
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.ByteArrayOutputStream
import java.io.File
import java.util.concurrent.Executors

class MainActivity : FlutterActivity() {
    private val pdfExecutor = Executors.newSingleThreadExecutor()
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
    }

    override fun onDestroy() {
        pdfExecutor.shutdownNow()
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
                        bitmap.compress(Bitmap.CompressFormat.PNG, 92, stream)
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

    private fun restartApp() {
        val intent = Intent(this, MainActivity::class.java).apply {
            addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_CLEAR_TASK)
        }
        startActivity(intent)
        finish()
    }
}
