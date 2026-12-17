package io.github.nahida4479.ripplo.bridge

import android.Manifest
import android.app.Activity
import android.content.ClipData
import android.content.ContentUris
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.graphics.Bitmap
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.provider.MediaStore
import android.util.Size
import androidx.core.content.FileProvider
import java.io.ByteArrayOutputStream
import java.io.File

/** The chat strip reads thumbnails only. A tap follows the normal gallery transfer path. */
internal object ComposerMedia {
    private const val IMAGES = "android.permission.READ_MEDIA_IMAGES"
    private const val VIDEO = "android.permission.READ_MEDIA_VIDEO"
    private const val LIMITED = "android.permission.READ_MEDIA_VISUAL_USER_SELECTED"
    const val COUNT = 24

    fun permissions(sdk: Int): Array<String> = when {
        sdk >= 34 -> arrayOf(IMAGES, VIDEO, LIMITED)
        sdk >= 33 -> arrayOf(IMAGES, VIDEO)
        else -> arrayOf(Manifest.permission.READ_EXTERNAL_STORAGE)
    }

    fun allowed(ctx: Context, permission: String) =
        ctx.checkSelfPermission(permission) == PackageManager.PERMISSION_GRANTED

    fun recent(ctx: Context): Map<String, Any> {
        val sdk = Build.VERSION.SDK_INT
        if (permissions(sdk).none { allowed(ctx, it) }) return mapOf("access" to false)
        val rows = mutableListOf<Map<String, Any>>()
        val args = Bundle().apply {
            putStringArray(android.content.ContentResolver.QUERY_ARG_SORT_COLUMNS,
                arrayOf(MediaStore.MediaColumns.DATE_ADDED, MediaStore.MediaColumns._ID))
            putInt(android.content.ContentResolver.QUERY_ARG_SORT_DIRECTION,
                android.content.ContentResolver.QUERY_SORT_DIRECTION_DESCENDING)
            putInt(android.content.ContentResolver.QUERY_ARG_LIMIT, COUNT)
            putString(android.content.ContentResolver.QUERY_ARG_SQL_SELECTION,
                "media_type IN (1,3) AND _size > 0 AND is_pending = 0 AND is_trashed = 0")
        }
        ctx.contentResolver.query(MediaStore.Files.getContentUri("external"),
            arrayOf("_id", "media_type", "duration", "date_added"), args, null)?.use { cursor ->
            while (rows.size < COUNT && cursor.moveToNext()) {
                rows.add(mapOf("id" to cursor.getLong(0),
                    "video" to (cursor.getInt(1) == MediaStore.Files.FileColumns.MEDIA_TYPE_VIDEO),
                    "duration" to cursor.getLong(2)))
            }
        }
        val partial = sdk >= 34 && allowed(ctx, LIMITED) && !(allowed(ctx, IMAGES) && allowed(ctx, VIDEO))
        return mapOf("access" to true, "partial" to partial, "items" to rows)
    }

    fun item(id: Long, video: Boolean): Uri {
        require(id > 0)
        return ContentUris.withAppendedId(
            if (video) MediaStore.Video.Media.EXTERNAL_CONTENT_URI else MediaStore.Images.Media.EXTERNAL_CONTENT_URI,
            id)
    }

    fun thumbnail(ctx: Context, uri: Uri): ByteArray {
        val image = ctx.contentResolver.loadThumbnail(uri, Size(400, 400), null)
        return try {
            val bytes = ByteArrayOutputStream()
            check(image.compress(Bitmap.CompressFormat.JPEG, 82, bytes))
            bytes.toByteArray()
        } finally {
            image.recycle()
        }
    }

    data class Capture(val file: File, val uri: Uri, val intent: Intent)

    fun capture(ctx: Activity, video: Boolean): Capture {
        val folder = File(ctx.cacheDir, "chat-camera").apply { mkdirs() }
        val cutoff = System.currentTimeMillis() - 24 * 3600000L
        folder.listFiles()?.filter { it.lastModified() < cutoff }?.forEach { it.delete() }
        val file = File.createTempFile("Messenger-", if (video) ".mp4" else ".jpg", folder)
        val uri = FileProvider.getUriForFile(ctx, ctx.packageName + ".fileprovider", file)
        val intent = Intent(if (video) MediaStore.ACTION_VIDEO_CAPTURE else MediaStore.ACTION_IMAGE_CAPTURE)
            .putExtra(MediaStore.EXTRA_OUTPUT, uri)
            .addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_GRANT_WRITE_URI_PERMISSION)
        intent.clipData = ClipData.newRawUri("Messenger", uri)
        if (video) intent.putExtra(MediaStore.EXTRA_SIZE_LIMIT, 2_000_000_000L)
        return Capture(file, uri, intent)
    }
}
