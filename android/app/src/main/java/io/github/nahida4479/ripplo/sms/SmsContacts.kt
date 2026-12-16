package io.github.nahida4479.ripplo.sms

import android.Manifest
import android.content.ContentUris
import android.content.Context
import android.content.Intent
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.net.Uri
import android.provider.ContactsContract
import android.provider.ContactsContract.Contacts
import android.provider.ContactsContract.PhoneLookup
import io.github.nahida4479.ripplo.bridge.SimInput
import java.io.ByteArrayOutputStream

/** No contact index or disk cache. Ask the phone provider for one visible number at a time. */
internal object SmsContacts {
    private fun prefs(ctx: Context) = ctx.getSharedPreferences("sms-contacts", Context.MODE_PRIVATE)
    fun allowed(ctx: Context) = prefs(ctx).getBoolean("show", false) &&
        SmsStore.granted(ctx, Manifest.permission.READ_CONTACTS)

    fun enable(ctx: Context, on: Boolean) {
        check(!on || (SmsStore.ready(ctx) && SmsStore.granted(ctx, Manifest.permission.READ_CONTACTS)))
        check(prefs(ctx).edit().putBoolean("show", on).commit())
    }

    private data class Contact(val id: Long, val name: String)
    private fun resolve(ctx: Context, number: String): Contact? {
        val uri = Uri.withAppendedPath(PhoneLookup.CONTENT_FILTER_URI, Uri.encode(number))
        val fields = arrayOf(PhoneLookup._ID, PhoneLookup.DISPLAY_NAME)
        return ctx.contentResolver.query(uri, fields, null, null, null)?.use {
            if (!it.moveToFirst()) return@use null
            val first = Contact(it.getLong(0), it.getString(1).orEmpty().trim().take(100))
            // A shared phone number must not be attributed to an arbitrary person.
            while (it.moveToNext()) if (first.id != it.getLong(0)) return@use null
            first.takeIf { c -> c.id > 0 && c.name.isNotBlank() }
        }
    }

    private fun thumbnail(ctx: Context, id: Long): ByteArray? {
        val uri = ContentUris.withAppendedId(Contacts.CONTENT_URI, id)
        val data = Contacts.openContactPhotoInputStream(ctx.contentResolver, uri, false)?.use { src ->
            val bytes = ByteArrayOutputStream()
            val buffer = ByteArray(4096)
            while (true) {
                val n = src.read(buffer)
                if (n <= 0) break
                if (bytes.size() + n > 256 * 1024) return null
                bytes.write(buffer, 0, n)
            }
            bytes.toByteArray()
        } ?: return null
        val options = BitmapFactory.Options().apply { inJustDecodeBounds = true }
        BitmapFactory.decodeByteArray(data, 0, data.size, options)
        if (options.outWidth !in 1..2048 || options.outHeight !in 1..2048) return null
        options.inJustDecodeBounds = false
        while (maxOf(options.outWidth, options.outHeight) / options.inSampleSize.coerceAtLeast(1) > 160) {
            options.inSampleSize = options.inSampleSize.coerceAtLeast(1) * 2
        }
        val bitmap = BitmapFactory.decodeByteArray(data, 0, data.size, options) ?: return null
        return try {
            val out = ByteArrayOutputStream()
            if (bitmap.compress(Bitmap.CompressFormat.JPEG, 85, out)) out.toByteArray() else null
        } finally { bitmap.recycle() }
    }

    fun lookup(ctx: Context, addresses: List<String>): Map<String, Map<String, Any>> {
        if (!allowed(ctx) || !SmsStore.ready(ctx)) return emptyMap()
        val out = mutableMapOf<String, Map<String, Any>>()
        for (address in addresses.distinct()) {
            val number = SimInput.number(address) ?: continue
            if (!allowed(ctx)) return emptyMap()
            val person = try { resolve(ctx, number) } catch (_: RuntimeException) { null } ?: continue
            val values = mutableMapOf<String, Any>("name" to person.name)
            try {
                thumbnail(ctx, person.id)?.let { values["photo"] = it }
            } catch (_: Exception) { /* A missing photo must not hide a name. */ }
            out[address] = values
        }
        return if (allowed(ctx) && SmsStore.ready(ctx)) out else emptyMap()
    }

    // Only Android's contacts app can make edits, following a user action there.
    fun editor(ctx: Context, address: String): Intent {
        check(SmsStore.ready(ctx))
        val number = requireNotNull(SimInput.number(address))
        val person = if (allowed(ctx)) resolve(ctx, number) else null
        return if (person != null) {
            Intent(Intent.ACTION_VIEW, ContentUris.withAppendedId(Contacts.CONTENT_URI, person.id))
        } else {
            Intent(Intent.ACTION_INSERT_OR_EDIT).setType(Contacts.CONTENT_ITEM_TYPE)
                .putExtra(ContactsContract.Intents.Insert.PHONE, number)
        }
    }
}
