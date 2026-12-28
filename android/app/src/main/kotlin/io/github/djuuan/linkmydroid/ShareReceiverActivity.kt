package io.github.djuuan.linkmydroid

import android.app.Activity
import android.content.Intent
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.widget.Toast
import io.github.djuuan.linkmydroid.service.LinkForegroundService

class ShareReceiverActivity : Activity() {
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        handleShareIntent(intent)
        finish()
    }

    private fun handleShareIntent(intent: Intent?) {
        if (intent == null) return
        val svc = LinkForegroundService.activeService
        if (svc == null) {
            Toast.makeText(this, "Open LinkMyDroid first to connect to your Mac", Toast.LENGTH_SHORT).show()
            return
        }

        when (intent.action) {
            Intent.ACTION_PROCESS_TEXT -> {
                val text = intent.getCharSequenceExtra(Intent.EXTRA_PROCESS_TEXT)?.toString()
                if (!text.isNullOrEmpty()) {
                    svc.clipboard.sendTextToMac(text, ignoreSuppression = true)
                    Toast.makeText(this, "Sent text to Mac clipboard", Toast.LENGTH_SHORT).show()
                }
            }
            Intent.ACTION_SEND -> {
                val stream = getParcelableExtraCompat<Uri>(intent, Intent.EXTRA_STREAM)
                if (stream != null) {
                    svc.files.sendUri(stream)
                    Toast.makeText(this, "Sending file to Mac…", Toast.LENGTH_SHORT).show()
                } else {
                    val text = intent.getStringExtra(Intent.EXTRA_TEXT)
                    if (!text.isNullOrEmpty()) {
                        svc.clipboard.sendTextToMac(text, ignoreSuppression = true)
                        Toast.makeText(this, "Sent text to Mac clipboard", Toast.LENGTH_SHORT).show()
                    }
                }
            }
            Intent.ACTION_SEND_MULTIPLE -> {
                val uris = getParcelableArrayListExtraCompat<Uri>(intent, Intent.EXTRA_STREAM).orEmpty()
                uris.forEach { svc.files.sendUri(it) }
                if (uris.isNotEmpty()) {
                    Toast.makeText(this, "Sending ${uris.size} file(s) to Mac…", Toast.LENGTH_SHORT).show()
                }
            }
        }
    }

    @Suppress("DEPRECATION")
    private inline fun <reified T : android.os.Parcelable> getParcelableExtraCompat(intent: Intent, name: String): T? =
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            intent.getParcelableExtra(name, T::class.java)
        } else {
            intent.getParcelableExtra(name) as? T
        }

    @Suppress("DEPRECATION")
    private inline fun <reified T : android.os.Parcelable> getParcelableArrayListExtraCompat(intent: Intent, name: String): ArrayList<T>? =
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            intent.getParcelableArrayListExtra(name, T::class.java)
        } else {
            intent.getParcelableArrayListExtra(name)
        }
}
