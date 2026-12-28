package io.github.djuuan.linkmydroid.features

import android.Manifest
import android.content.ContentUris
import android.content.Context
import android.content.pm.PackageManager
import android.graphics.Bitmap
import android.net.Uri
import android.os.Build
import android.provider.MediaStore
import android.util.Size
import androidx.core.content.ContextCompat
import org.json.JSONArray
import org.json.JSONObject
import java.io.ByteArrayOutputStream

/** Gallery timestamp in ms. DATE_TAKEN is ms and may be missing; the other two columns are seconds. */
internal fun photoTimestampMs(takenMs: Long, modifiedSec: Long, addedSec: Long): Long = when {
    takenMs > 0 -> takenMs
    modifiedSec > 0 -> modifiedSec * 1000L
    else -> addedSec * 1000L
}

class PhotoController(private val context: Context) {

    fun hasPermission(): Boolean {
        val perm = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            Manifest.permission.READ_MEDIA_IMAGES
        } else {
            Manifest.permission.READ_EXTERNAL_STORAGE
        }
        return ContextCompat.checkSelfPermission(context, perm) == PackageManager.PERMISSION_GRANTED
    }

    fun listNewestPhotos(limit: Int = 200): JSONObject {
        val arr = JSONArray()
        if (!hasPermission()) return JSONObject().put("photos", arr)

        val projection = arrayOf(
            MediaStore.Images.Media._ID,
            MediaStore.Images.Media.DISPLAY_NAME,
            MediaStore.Images.Media.MIME_TYPE,
            MediaStore.Images.Media.WIDTH,
            MediaStore.Images.Media.HEIGHT,
            MediaStore.Images.Media.SIZE,
            MediaStore.Images.Media.DATE_TAKEN,
            MediaStore.Images.Media.DATE_MODIFIED,
            MediaStore.Images.Media.DATE_ADDED
        )
        context.contentResolver.query(
            MediaStore.Images.Media.EXTERNAL_CONTENT_URI,
            projection,
            null,
            null,
            "${MediaStore.Images.Media.DATE_ADDED} DESC"
        )?.use { c ->
            // Sort before the limit: an old photo copied in today must not push out a newer one.
            val newest = buildList {
                while (c.moveToNext()) {
                    add(c.position to photoTimestampMs(c.getLong(6), c.getLong(7), c.getLong(8)))
                }
            }.sortedByDescending { it.second }.take(limit)
            for ((position, ts) in newest) {
                c.moveToPosition(position)
                arr.put(
                    JSONObject().apply {
                        put("id", c.getLong(0).toString())
                        put("name", c.getString(1) ?: "photo.jpg")
                        put("mime", c.getString(2) ?: "image/jpeg")
                        put("width", c.getInt(3))
                        put("height", c.getInt(4))
                        put("size", c.getLong(5))
                        put("ts", ts)
                    }
                )
            }
        }
        return JSONObject().put("photos", arr)
    }

    fun loadThumbnail(id: String, maxDim: Int = 320): Pair<JSONObject, ByteArray> {
        val numId = id.toLongOrNull() ?: return errorMeta(id, "Invalid id") to ByteArray(0)
        return try {
            val uri = ContentUris.withAppendedId(MediaStore.Images.Media.EXTERNAL_CONTENT_URI, numId)
            val bmp = context.contentResolver.loadThumbnail(uri, Size(maxDim, maxDim), null)
            val out = ByteArrayOutputStream()
            bmp.compress(Bitmap.CompressFormat.JPEG, 78, out)
            bmp.recycle()
            val meta = JSONObject().put("id", id).put("mime", "image/jpeg").put("ok", true)
            meta to out.toByteArray()
        } catch (t: Throwable) {
            errorMeta(id, t.message ?: "Thumb error") to ByteArray(0)
        }
    }

    fun contentUriFor(id: String): Uri? {
        val numId = id.toLongOrNull() ?: return null
        return ContentUris.withAppendedId(MediaStore.Images.Media.EXTERNAL_CONTENT_URI, numId)
    }

    fun readFullPhotoIfSmall(id: String, maxInlineBytes: Int = 1_600_000): Triple<JSONObject, ByteArray, Boolean> {
        val uri = contentUriFor(id) ?: return Triple(errorFullMeta(id, "Invalid id"), ByteArray(0), false)
        var name = "photo_$id.jpg"
        var mime = "image/jpeg"
        var size = 0L
        context.contentResolver.query(
            uri,
            arrayOf(MediaStore.Images.Media.DISPLAY_NAME, MediaStore.Images.Media.MIME_TYPE, MediaStore.Images.Media.SIZE),
            null, null, null
        )?.use { c ->
            if (c.moveToFirst()) {
                name = c.getString(0) ?: name
                mime = c.getString(1) ?: mime
                size = c.getLong(2)
            }
        }
        if (size > maxInlineBytes) {
            // Signal caller to stream via chunked FileTransferController with batchId="photo:<id>"
            return Triple(JSONObject().put("id", id).put("name", name).put("mime", mime), ByteArray(0), true)
        }
        return try {
            val bytes = context.contentResolver.openInputStream(uri)?.use { it.readBytes() } ?: ByteArray(0)
            val meta = JSONObject().put("id", id).put("name", name).put("mime", mime).put("ok", true)
            Triple(meta, bytes, false)
        } catch (t: Throwable) {
            Triple(errorFullMeta(id, t.message ?: "Read error"), ByteArray(0), false)
        }
    }

    private fun errorMeta(id: String, msg: String) =
        JSONObject().put("id", id).put("mime", "image/jpeg").put("ok", false).put("error", msg)

    private fun errorFullMeta(id: String, msg: String) =
        JSONObject().put("id", id).put("name", "").put("mime", "image/jpeg").put("ok", false).put("error", msg)
}
