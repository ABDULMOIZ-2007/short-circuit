package edu.moiz.short_circuit

import android.Manifest
import android.content.Intent
import android.content.pm.PackageManager
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.Matrix
import android.media.ExifInterface
import android.net.Uri
import android.provider.MediaStore
import androidx.core.content.FileProvider
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.ByteArrayOutputStream
import java.io.File

class MainActivity : FlutterActivity() {
    private var pending: MethodChannel.Result? = null
    private var capture: File? = null
    private val pick = 804
    private val photo = 805

    override fun configureFlutterEngine(engine: FlutterEngine) {
        super.configureFlutterEngine(engine)
        MethodChannel(engine.dartExecutor.binaryMessenger, "short_circuit/image")
            .setMethodCallHandler { call, result ->
                if (call.method == "savePlot") {
                    try {
                        val name = "ShortCircuit-${System.currentTimeMillis()}.png"
                        val data = call.arguments as ByteArray
                        if (android.os.Build.VERSION.SDK_INT >= 29) {
                            val attrs =
                                android.content.ContentValues().apply {
                                    put(MediaStore.MediaColumns.DISPLAY_NAME, name)
                                    put(MediaStore.MediaColumns.MIME_TYPE, "image/png")
                                    put(MediaStore.MediaColumns.IS_PENDING, 1)
                                }
                            val uri =
                                requireNotNull(
                                    contentResolver.insert(
                                        MediaStore.Downloads.EXTERNAL_CONTENT_URI,
                                        attrs,
                                    )
                                )
                            try {
                                requireNotNull(contentResolver.openOutputStream(uri)).use {
                                    it.write(data)
                                }
                                attrs.clear()
                                attrs.put(MediaStore.MediaColumns.IS_PENDING, 0)
                                contentResolver.update(uri, attrs, null, null)
                                result.success("Downloads/$name")
                            } catch (error: Exception) {
                                contentResolver.delete(uri, null, null)
                                throw error
                            }
                        } else {
                            val file = File(getExternalFilesDir(null), name)
                            file.writeBytes(data)
                            result.success(file.absolutePath)
                        }
                    } catch (_: Exception) {
                        result.error("export", "Could not save waveform", null)
                    }
                } else if (pending != null)
                    result.error("busy", "Finish selecting the image first.", null)
                else if (call.method !in listOf("camera", "gallery")) result.notImplemented()
                else {
                    pending = result
                    if (call.method == "gallery") launch(false)
                    else if (
                        checkSelfPermission(Manifest.permission.CAMERA) ==
                            PackageManager.PERMISSION_GRANTED
                    )
                        launch(true)
                    else requestPermissions(arrayOf(Manifest.permission.CAMERA), photo)
                }
            }
    }

    private fun launch(camera: Boolean) {
        try {
            if (!camera) {
                startActivityForResult(
                    Intent(Intent.ACTION_OPEN_DOCUMENT).apply {
                        addCategory(Intent.CATEGORY_OPENABLE)
                        type = "image/*"
                    },
                    pick,
                )
                return
            }
            val dir = File(cacheDir, "schematic-captures").apply { mkdirs() }
            val file = File.createTempFile("drawing", ".jpg", dir)
            capture = file
            val uri = FileProvider.getUriForFile(this, "$packageName.captures", file)
            startActivityForResult(
                Intent(MediaStore.ACTION_IMAGE_CAPTURE).apply {
                    putExtra(MediaStore.EXTRA_OUTPUT, uri)
                    addFlags(
                        Intent.FLAG_GRANT_WRITE_URI_PERMISSION or
                            Intent.FLAG_GRANT_READ_URI_PERMISSION
                    )
                },
                photo,
            )
        } catch (_: Exception) {
            finishImage(null, "Could not open the camera or picker. Try a screenshot from Files.")
        }
    }

    override fun onRequestPermissionsResult(code: Int, p: Array<out String>, grants: IntArray) {
        super.onRequestPermissionsResult(code, p, grants)
        if (code == photo && pending != null) {
            if (grants.firstOrNull() == PackageManager.PERMISSION_GRANTED) launch(true)
            else finishImage(null, "Allow camera access or choose a saved diagram.")
        }
    }

    override fun onActivityResult(code: Int, status: Int, data: Intent?) {
        super.onActivityResult(code, status, data)
        if (pending == null || (code != photo && code != pick)) return
        if (status != RESULT_OK) return finishImage(null)
        val uri =
            if (code == photo) capture?.let { Uri.fromFile(it) }
            else data?.data?.takeIf { it.scheme == "content" }
        if (uri == null) return finishImage(null, "No image returned.")
        Thread {
                val jpg = runCatching { resize(uri) }.getOrNull()
                runOnUiThread {
                    finishImage(
                        jpg,
                        if (jpg == null) "Cannot read that image. Try a PNG or JPEG." else null,
                    )
                }
            }
            .start()
    }

    // Limit decoded pixels and strip embedded metadata before showing a preview.
    private fun resize(uri: Uri): ByteArray {
        fun stream() = requireNotNull(contentResolver.openInputStream(uri))
        val options = BitmapFactory.Options().apply { inJustDecodeBounds = true }
        stream().use { BitmapFactory.decodeStream(it, null, options) }
        require(options.outWidth in 1..50000 && options.outHeight in 1..50000)
        while (
            maxOf(options.outWidth, options.outHeight) / options.inSampleSize.coerceAtLeast(1) >
                2300
        ) options.inSampleSize = options.inSampleSize.coerceAtLeast(1) * 2
        options.inJustDecodeBounds = false
        val src = requireNotNull(stream().use { BitmapFactory.decodeStream(it, null, options) })
        val orientation =
            runCatching {
                    stream().use {
                        ExifInterface(it).getAttributeInt(ExifInterface.TAG_ORIENTATION, 1)
                    }
                }
                .getOrDefault(1)
        val matrix =
            Matrix().apply {
                postRotate(
                    when (orientation) {
                        3,
                        4 -> 180f
                        5,
                        6 -> 90f
                        7,
                        8 -> 270f
                        else -> 0f
                    }
                )
                if (orientation in listOf(2, 4, 5, 7)) postScale(-1f, 1f)
            }
        val bmp = Bitmap.createBitmap(src, 0, 0, src.width, src.height, matrix, true)
        val flat = Bitmap.createBitmap(bmp.width, bmp.height, Bitmap.Config.ARGB_8888)
        android.graphics.Canvas(flat).apply {
            drawColor(android.graphics.Color.WHITE)
            drawBitmap(bmp, 0f, 0f, null)
        }
        return ByteArrayOutputStream().use {
            require(flat.compress(Bitmap.CompressFormat.JPEG, 92, it))
            it.toByteArray()
        }
    }

    private fun finishImage(data: ByteArray?, error: String? = null) {
        capture?.delete()
        capture = null
        val reply = pending
        pending = null
        if (error != null) reply?.error("image", error, null) else reply?.success(data)
    }

    override fun onDestroy() {
        finishImage(null)
        super.onDestroy()
    }
}
