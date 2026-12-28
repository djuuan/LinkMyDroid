package io.github.djuuan.linkmydroid.service

import android.app.Activity
import android.content.Intent
import android.media.projection.MediaProjectionConfig
import android.media.projection.MediaProjectionManager
import android.os.Build
import android.os.Bundle
import androidx.core.content.ContextCompat

/**
 * Android's own "share your screen?" question, behind an invisible activity. The Mac's request arrives in
 * the background, where an app may not open anything, so the user gets here by tapping its notification
 * ([LinkForegroundService.askToShareScreen]). Android asks every time; the answer can't be stored.
 */
class ScreenConsentActivity : Activity() {
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        if (savedInstanceState != null) return // a recreated activity must not ask a second time
        val manager = getSystemService(MediaProjectionManager::class.java)
        val ask = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.UPSIDE_DOWN_CAKE) {
            manager.createScreenCaptureIntent(MediaProjectionConfig.createConfigForDefaultDisplay()) // not a single app
        } else {
            manager.createScreenCaptureIntent()
        }
        @Suppress("DEPRECATION") // the Activity Result API needs a ComponentActivity; this is a plain Activity
        startActivityForResult(ask, REQUEST)
    }

    @Deprecated("see startActivityForResult above")
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        super.onActivityResult(requestCode, resultCode, data)
        if (resultCode == RESULT_OK && data != null) {
            ContextCompat.startForegroundService(
                this,
                Intent(this, ScreenShareService::class.java)
                    .putExtras(intent) // where to connect
                    .putExtra(ScreenShareService.EXTRA_CONSENT, data),
            )
        } else {
            LinkForegroundService.activeService?.tellMacAboutScreen("declined")
        }
        finish()
    }

    private companion object {
        const val REQUEST = 4712
    }
}
