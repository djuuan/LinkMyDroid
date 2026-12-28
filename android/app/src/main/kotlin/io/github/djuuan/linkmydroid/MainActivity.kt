package io.github.djuuan.linkmydroid

import android.content.Intent
import android.os.Bundle
import androidx.activity.ComponentActivity
import androidx.activity.compose.setContent
import androidx.activity.enableEdgeToEdge
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import io.github.djuuan.linkmydroid.storage.SecurePrefs
import io.github.djuuan.linkmydroid.ui.LinkMyDroidRoot
import io.github.djuuan.linkmydroid.ui.theme.LinkMyDroidTheme

class MainActivity : ComponentActivity() {
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        enableEdgeToEdge()
        val deepLink = extractPairUri(intent)
        val initialSettings = SecurePrefs(this).loadSettings()
        setContent {
            var themeMode by remember { mutableStateOf(initialSettings.themeMode) }
            var accentKey by remember { mutableStateOf(initialSettings.accentColor) }
            LinkMyDroidTheme(themeMode = themeMode, accentKey = accentKey) {
                LinkMyDroidRoot(
                    initialPairUri = deepLink,
                    onAppearanceChanged = { mode, accent ->
                        themeMode = mode
                        accentKey = accent
                    }
                )
            }
        }
    }

    private fun extractPairUri(intent: Intent?): String? {
        val data = intent?.data ?: return null
        return if (data.scheme == "linkmydroid" && data.host == "pair") data.toString() else null
    }
}
