package io.github.djuuan.linkmydroid

import android.app.Application
import io.github.djuuan.linkmydroid.service.LinkForegroundService
import io.github.djuuan.linkmydroid.storage.SecurePrefs

class LinkMyDroidApp : Application() {
    override fun onCreate() {
        super.onCreate()
        if (SecurePrefs(this).loadPairing() != null) {
            try {
                LinkForegroundService.start(this)
            } catch (_: Throwable) {
                // Service will start when MainActivity opens on strict background-start Android versions
            }
        }
    }
}
