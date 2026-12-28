package io.github.djuuan.linkmydroid.features

import android.Manifest
import android.content.Context
import android.content.pm.PackageManager
import android.net.Uri
import android.os.Build
import android.provider.ContactsContract
import android.provider.Telephony
import android.telephony.SmsManager
import androidx.core.content.ContextCompat
import org.json.JSONArray
import org.json.JSONObject

class SmsController(private val context: Context) {

    fun listThreads(limit: Int): JSONObject {
        val arr = JSONArray()
        if (ContextCompat.checkSelfPermission(context, Manifest.permission.READ_SMS) != PackageManager.PERMISSION_GRANTED) {
            return JSONObject().put("threads", arr)
        }
        val seen = LinkedHashMap<Long, JSONObject>()
        val projection = arrayOf(
            Telephony.Sms.THREAD_ID,
            Telephony.Sms.ADDRESS,
            Telephony.Sms.BODY,
            Telephony.Sms.DATE,
            Telephony.Sms.READ
        )
        context.contentResolver.query(
            Telephony.Sms.CONTENT_URI,
            projection,
            null,
            null,
            "${Telephony.Sms.DATE} DESC"
        )?.use { c ->
            while (c.moveToNext() && seen.size < limit) {
                val tid = c.getLong(0)
                if (seen.containsKey(tid)) continue
                val addr = c.getString(1) ?: ""
                val body = c.getString(2) ?: ""
                val date = c.getLong(3)
                val unread = c.getInt(4) == 0
                val displayName = lookupContactName(addr)
                seen[tid] = JSONObject().apply {
                    put("threadId", tid)
                    put("address", addr)
                    put("displayName", displayName)
                    put("snippet", body)
                    put("ts", date)
                    put("unread", unread)
                }
            }
        }
        seen.values.forEach { arr.put(it) }
        return JSONObject().put("threads", arr)
    }

    fun listMessages(threadId: Long, limit: Int): JSONObject {
        val arr = JSONArray()
        if (ContextCompat.checkSelfPermission(context, Manifest.permission.READ_SMS) != PackageManager.PERMISSION_GRANTED) {
            return JSONObject().put("threadId", threadId).put("messages", arr)
        }
        val projection = arrayOf(
            Telephony.Sms._ID,
            Telephony.Sms.ADDRESS,
            Telephony.Sms.BODY,
            Telephony.Sms.DATE,
            Telephony.Sms.TYPE
        )
        val rows = mutableListOf<JSONObject>()
        context.contentResolver.query(
            Telephony.Sms.CONTENT_URI,
            projection,
            "${Telephony.Sms.THREAD_ID} = ?",
            arrayOf(threadId.toString()),
            "${Telephony.Sms.DATE} DESC"
        )?.use { c ->
            while (c.moveToNext() && rows.size < limit) {
                rows.add(
                    JSONObject().apply {
                        put("id", c.getLong(0))
                        put("address", c.getString(1) ?: "")
                        put("body", c.getString(2) ?: "")
                        put("ts", c.getLong(3))
                        put("incoming", c.getInt(4) == Telephony.Sms.MESSAGE_TYPE_INBOX)
                    }
                )
            }
        }
        rows.reversed().forEach { arr.put(it) }
        return JSONObject().put("threadId", threadId).put("messages", arr)
    }

    fun sendSms(address: String, body: String, requestId: String): JSONObject {
        if (ContextCompat.checkSelfPermission(context, Manifest.permission.SEND_SMS) != PackageManager.PERMISSION_GRANTED) {
            return JSONObject().put("requestId", requestId).put("ok", false).put("error", "SEND_SMS permission not granted on phone")
        }
        return try {
            val smsManager = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
                context.getSystemService(SmsManager::class.java)
            } else {
                @Suppress("DEPRECATION")
                SmsManager.getDefault()
            }
            val parts = smsManager.divideMessage(body)
            if (parts.size > 1) {
                smsManager.sendMultipartTextMessage(address, null, parts, null, null)
            } else {
                smsManager.sendTextMessage(address, null, body, null, null)
            }
            JSONObject().put("requestId", requestId).put("ok", true)
        } catch (t: Throwable) {
            JSONObject().put("requestId", requestId).put("ok", false).put("error", t.message ?: "SMS send error")
        }
    }

    private fun lookupContactName(phone: String): String {
        if (phone.isBlank()) return ""
        if (ContextCompat.checkSelfPermission(context, Manifest.permission.READ_CONTACTS) != PackageManager.PERMISSION_GRANTED) {
            return phone
        }
        return try {
            val uri = Uri.withAppendedPath(ContactsContract.PhoneLookup.CONTENT_FILTER_URI, Uri.encode(phone))
            context.contentResolver.query(uri, arrayOf(ContactsContract.PhoneLookup.DISPLAY_NAME), null, null, null)?.use { c ->
                if (c.moveToFirst()) c.getString(0) ?: phone else phone
            } ?: phone
        } catch (_: Throwable) {
            phone
        }
    }
}
