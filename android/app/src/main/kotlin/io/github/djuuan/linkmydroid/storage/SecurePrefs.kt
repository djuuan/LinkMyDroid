package io.github.djuuan.linkmydroid.storage

import android.content.Context
import android.content.SharedPreferences
import androidx.security.crypto.EncryptedSharedPreferences
import androidx.security.crypto.MasterKey
import io.github.djuuan.linkmydroid.protocol.PairingConfig
import org.json.JSONArray
import org.json.JSONObject

data class MirrorSettings(
    val clipboardEnabled: Boolean = true,
    val notificationsEnabled: Boolean = true,
    val smsEnabled: Boolean = false,
    val photosEnabled: Boolean = true,
    val mediaEnabled: Boolean = true,
    val bleBeaconEnabled: Boolean = false,
    val autoClipboardAgentEnabled: Boolean = false,
    val allowedNotificationPackages: Set<String> = emptySet(), // empty = all non-system / user apps
    val customRelayUrl: String = "",
    val customRelayToken: String = "",
    val themeMode: String = "system", // system | light | dark
    val accentColor: String = "dynamic" // dynamic | blue | teal | violet | rose | amber
)

class SecurePrefs(context: Context) {
    private val prefs: SharedPreferences = createEncryptedPrefs(context.applicationContext)

    private fun createEncryptedPrefs(appCtx: Context): SharedPreferences {
        return try {
            val masterKey = MasterKey.Builder(appCtx)
                .setKeyScheme(MasterKey.KeyScheme.AES256_GCM)
                .build()
            EncryptedSharedPreferences.create(
                appCtx,
                "linkmydroid_secure_prefs",
                masterKey,
                EncryptedSharedPreferences.PrefKeyEncryptionScheme.AES256_SIV,
                EncryptedSharedPreferences.PrefValueEncryptionScheme.AES256_GCM
            )
        } catch (_: Throwable) {
            appCtx.getSharedPreferences("linkmydroid_fallback_prefs", Context.MODE_PRIVATE)
        }
    }

    fun savePairing(config: PairingConfig) {
        val obj = JSONObject().apply {
            put("pairId", config.pairId)
            put("masterKeyB64Url", config.masterKeyB64Url)
            put("macId", config.macId)
            put("macName", config.macName)
            put("lanHost", config.lanHost ?: JSONObject.NULL)
            put("lanPort", config.lanPort)
            put("bleUuid", config.bleUuid)
            put("relayUrl", config.relayUrl ?: JSONObject.NULL)
            put("relayToken", config.relayToken ?: JSONObject.NULL)
        }
        prefs.edit().putString(KEY_PAIRING, obj.toString()).apply()
    }

    fun loadPairing(): PairingConfig? {
        val raw = prefs.getString(KEY_PAIRING, null) ?: return null
        return try {
            val obj = JSONObject(raw)
            PairingConfig(
                pairId = obj.getString("pairId"),
                masterKeyB64Url = obj.getString("masterKeyB64Url"),
                macId = obj.getString("macId"),
                macName = obj.optString("macName", "Mac"),
                lanHost = obj.optString("lanHost").takeIf { it.isNotEmpty() && it != "null" },
                lanPort = obj.optInt("lanPort", 47821),
                bleUuid = obj.getString("bleUuid"),
                relayUrl = obj.optString("relayUrl").takeIf { it.isNotEmpty() && it != "null" },
                relayToken = obj.optString("relayToken").takeIf { it.isNotEmpty() && it != "null" }
            )
        } catch (_: Throwable) {
            null
        }
    }

    fun clearPairing() {
        prefs.edit().remove(KEY_PAIRING).apply()
    }

    fun saveSettings(settings: MirrorSettings) {
        val pkgs = JSONArray().apply { settings.allowedNotificationPackages.forEach { put(it) } }
        val obj = JSONObject().apply {
            put("clipboard", settings.clipboardEnabled)
            put("notifications", settings.notificationsEnabled)
            put("sms", settings.smsEnabled)
            put("photos", settings.photosEnabled)
            put("media", settings.mediaEnabled)
            put("ble", settings.bleBeaconEnabled)
            put("autoClip", settings.autoClipboardAgentEnabled)
            put("allowedPkgs", pkgs)
            put("relayUrl", settings.customRelayUrl)
            put("relayToken", settings.customRelayToken)
            put("themeMode", settings.themeMode)
            put("accentColor", settings.accentColor)
        }
        prefs.edit().putString(KEY_SETTINGS, obj.toString()).apply()
    }

    fun loadSettings(): MirrorSettings {
        val raw = prefs.getString(KEY_SETTINGS, null) ?: return MirrorSettings()
        return try {
            val obj = JSONObject(raw)
            val arr = obj.optJSONArray("allowedPkgs") ?: JSONArray()
            val pkgs = buildSet {
                for (i in 0 until arr.length()) add(arr.getString(i))
            }
            MirrorSettings(
                clipboardEnabled = obj.optBoolean("clipboard", true),
                notificationsEnabled = obj.optBoolean("notifications", true),
                smsEnabled = obj.optBoolean("sms", false),
                photosEnabled = obj.optBoolean("photos", true),
                mediaEnabled = obj.optBoolean("media", true),
                bleBeaconEnabled = obj.optBoolean("ble", false),
                autoClipboardAgentEnabled = obj.optBoolean("autoClip", false),
                allowedNotificationPackages = pkgs,
                customRelayUrl = obj.optString("relayUrl", ""),
                customRelayToken = obj.optString("relayToken", ""),
                themeMode = obj.optString("themeMode", "system"),
                accentColor = obj.optString("accentColor", "dynamic")
            )
        } catch (_: Throwable) {
            MirrorSettings()
        }
    }

    companion object {
        private const val KEY_PAIRING = "pairing_v1"
        private const val KEY_SETTINGS = "settings_v1"
    }
}
