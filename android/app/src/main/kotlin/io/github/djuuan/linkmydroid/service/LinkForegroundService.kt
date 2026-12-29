package io.github.djuuan.linkmydroid.service

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.net.wifi.WifiManager
import android.os.BatteryManager
import android.os.Build
import android.os.IBinder
import android.provider.Settings
import androidx.core.app.NotificationCompat
import io.github.djuuan.linkmydroid.LinkMyDroidApp
import io.github.djuuan.linkmydroid.MainActivity
import io.github.djuuan.linkmydroid.R
import io.github.djuuan.linkmydroid.adb.ClipboardAgentSupervisor
import io.github.djuuan.linkmydroid.adb.WirelessAdbClient
import io.github.djuuan.linkmydroid.features.ClipboardController
import io.github.djuuan.linkmydroid.features.FileTransferController
import io.github.djuuan.linkmydroid.features.PhotoController
import io.github.djuuan.linkmydroid.features.SmsController
import io.github.djuuan.linkmydroid.protocol.LMDCodec
import io.github.djuuan.linkmydroid.protocol.LMDDecodedFrame
import io.github.djuuan.linkmydroid.protocol.LMDFrameType
import io.github.djuuan.linkmydroid.protocol.PairingConfig
import io.github.djuuan.linkmydroid.storage.MirrorSettings
import io.github.djuuan.linkmydroid.storage.SecurePrefs
import io.github.djuuan.linkmydroid.transport.LinkTransport
import io.github.djuuan.linkmydroid.transport.LinkTransportListener
import io.github.djuuan.linkmydroid.transport.TransportRoute
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.cancel
import kotlinx.coroutines.channels.Channel
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.isActive
import kotlinx.coroutines.launch
import org.json.JSONObject
import java.net.Inet4Address
import java.net.NetworkInterface

data class MacStatusSnapshot(
    val deviceName: String = "",
    val batteryLevel: Int = -1,
    val isCharging: Boolean = false
)

class LinkForegroundService : Service(), LinkTransportListener {
    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.IO)

    lateinit var prefs: SecurePrefs
    lateinit var transport: LinkTransport
    lateinit var clipboard: ClipboardController
    lateinit var files: FileTransferController
    lateinit var sms: SmsController
    lateinit var photos: PhotoController
    lateinit var adbClient: WirelessAdbClient
    lateinit var agentSupervisor: ClipboardAgentSupervisor
    lateinit var bleBeacon: BleBeaconManager

    private val _route = MutableStateFlow(TransportRoute.DISCONNECTED)
    val route: StateFlow<TransportRoute> = _route

    private val _macStatus = MutableStateFlow(MacStatusSnapshot())
    val macStatus: StateFlow<MacStatusSnapshot> = _macStatus

    private val _logs = MutableStateFlow<List<String>>(emptyList())
    val logs: StateFlow<List<String>> = _logs

    private var currentSettings = MirrorSettings()
    private val inboundQueue = Channel<LMDDecodedFrame>(Channel.UNLIMITED)

    override fun onCreate() {
        super.onCreate()
        activeService = this
        prefs = SecurePrefs(this)
        currentSettings = prefs.loadSettings()

        transport = LinkTransport(this, this)
        clipboard = ClipboardController(this) { json ->
            if (currentSettings.clipboardEnabled) {
                transport.sendJson(LMDFrameType.CLIPBOARD_TEXT, json)
            }
        }
        files = FileTransferController(
            context = this,
            onSendOffer = { transport.sendJson(LMDFrameType.FILE_OFFER, it) },
            onSendResume = { transport.sendJson(LMDFrameType.FILE_RESUME, it) },
            onSendChunk = { tid, off, data ->
                transport.send(LMDFrameType.FILE_CHUNK, LMDCodec.packFileChunk(tid, off, data))
            },
            onSendAck = { transport.sendJson(LMDFrameType.FILE_ACK, it) },
            onSendCancel = { transport.sendJson(LMDFrameType.FILE_CANCEL, it) }
        )
        sms = SmsController(this)
        photos = PhotoController(this)
        adbClient = WirelessAdbClient(this)
        agentSupervisor = ClipboardAgentSupervisor(this, adbClient) { text ->
            if (currentSettings.clipboardEnabled) {
                clipboard.sendTextToMac(text)
            }
        }
        bleBeacon = BleBeaconManager(this)

        NotificationMirrorService.onNotificationPostedCallback = { pkg, payload ->
            if (currentSettings.notificationsEnabled) {
                val allow = currentSettings.allowedNotificationPackages
                if (allow.isEmpty() || allow.contains(pkg)) {
                    transport.sendJson(LMDFrameType.NOTIFICATION_POST, payload)
                    appendLog("Notif -> ${payload.optString("appName", pkg)}")
                }
            }
        }
        NotificationMirrorService.onNotificationRemovedCallback = { key ->
            if (currentSettings.notificationsEnabled) {
                transport.sendJson(LMDFrameType.NOTIFICATION_REMOVE, JSONObject().put("key", key))
            }
        }
        NotificationMirrorService.onMediaStateCallback = { stateJson ->
            if (currentSettings.mediaEnabled) {
                transport.sendJson(LMDFrameType.MEDIA_STATE, stateJson)
            }
        }
        NotificationMirrorService.onListenerStatusChanged = { bound ->
            appendLog("Notification listener ${if (bound) "connected" else "disconnected"}")
        }

        ensureNotificationChannel()
        try {
            startForeground(NOTIF_ID, buildNotification(TransportRoute.DISCONNECTED))
        } catch (_: IllegalStateException) {
            // Android can refuse this when it restarts the service in the background. The next notification or
            // app launch starts it again; crashing here would only make Android retry and crash in a loop.
            stopSelf()
            return
        }
        scope.launch {
            for (frame in inboundQueue) {
                handleFrame(frame)
            }
        }
        clipboard.start()
        reloadConfiguration()

        scope.launch {
            while (isActive) {
                delay(30_000)
                if (_route.value != TransportRoute.DISCONNECTED) {
                    sendPhoneStatus()
                }
            }
        }
    }

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        when (intent?.action) {
            ACTION_SEND_CLIPBOARD -> clipboard.sendCurrentClipboardNow()
            ACTION_LOCK_MAC -> lockMacNow()
            ACTION_RELOAD -> reloadConfiguration()
        }
        return START_STICKY
    }

    override fun onDestroy() {
        bleBeacon.stop()
        agentSupervisor.stop()
        adbClient.stopDiscovery()
        clipboard.stop()
        transport.destroy()
        scope.cancel()
        if (activeService === this) activeService = null
        super.onDestroy()
    }

    override fun onBind(intent: Intent?): IBinder? = null

    fun reloadConfiguration() {
        currentSettings = prefs.loadSettings()
        clipboard.enabled = currentSettings.clipboardEnabled
        val pairing = prefs.loadPairing()
        if (pairing != null) {
            transport.start(
                pairing = pairing,
                relayUrlOverride = currentSettings.customRelayUrl,
                relayTokenOverride = currentSettings.customRelayToken
            )
            if (currentSettings.bleBeaconEnabled) {
                bleBeacon.start(pairing.bleUuid)
            } else {
                bleBeacon.stop()
            }
        } else {
            transport.stop()
            bleBeacon.stop()
        }

        if (currentSettings.notificationsEnabled) {
            NotificationMirrorService.ensureRebound(this)
        }
        if (currentSettings.autoClipboardAgentEnabled) {
            agentSupervisor.start()
        } else {
            agentSupervisor.stop()
        }
    }

    fun sendTestNotificationToMac() {
        val payload = JSONObject().apply {
            put("key", "test-${System.currentTimeMillis()}")
            put("packageName", packageName)
            put("appName", "LinkMyDroid Phone")
            put("title", "Test notification")
            put("text", "Phone -> Mac notification link is working!")
            put("ts", System.currentTimeMillis())
            put("canReply", false)
        }
        transport.sendJson(LMDFrameType.NOTIFICATION_POST, payload)
        appendLog("Sent test notification to Mac")
    }

    fun applyPairing(config: PairingConfig) {
        prefs.savePairing(config)
        reloadConfiguration()
        appendLog("Paired with ${config.macName}")
    }

    fun lockMacNow() {
        transport.sendJson(LMDFrameType.LOCK_MAC, JSONObject().put("reason", "manual"))
        appendLog("Sent Lock Mac command")
    }

    fun sendPhoneStatus() {
        val bm = getSystemService(Context.BATTERY_SERVICE) as? BatteryManager
        val level = bm?.getIntProperty(BatteryManager.BATTERY_PROPERTY_CAPACITY) ?: 100
        val charging = bm?.isCharging ?: false
        val adbPort = adbClient.connectEndpoint.value?.port
        val ip = currentWifiIpv4()
        // The name the user set in the phone's settings; some devices leave it empty.
        val deviceName = Settings.Global.getString(contentResolver, Settings.Global.DEVICE_NAME)?.takeIf { it.isNotBlank() }
            ?: "${Build.MANUFACTURER.replaceFirstChar { it.uppercase() }} ${Build.MODEL}"
        val obj = JSONObject().apply {
            put("deviceName", deviceName)
            put("batteryLevel", level.coerceIn(0, 100))
            put("isCharging", charging)
            if (adbPort != null) put("adbPort", adbPort)
            if (ip != null) put("ipAddress", ip)
            put("screenShare", true)
            put("macDisplay", true)
        }
        transport.sendJson(LMDFrameType.DEVICE_STATUS, obj)
    }

    override fun onRouteChanged(route: TransportRoute) {
        _route.value = route
        updateNotification(route)
        appendLog("Route -> ${route.label}")
        if (route != TransportRoute.DISCONNECTED) {
            sendPhoneStatus()
            NotificationMirrorService.ensureRebound(this)
            NotificationMirrorService.current()?.emitCurrentMediaState()
            if (currentSettings.notificationsEnabled) {
                NotificationMirrorService.current()?.syncActiveNotifications()
            }
        }
    }

    override fun onFrameReceived(frame: LMDDecodedFrame) {
        inboundQueue.trySend(frame)
    }

    override fun onLog(message: String) {
        appendLog(message)
    }

    private fun handleFrame(frame: LMDDecodedFrame) {
        try {
            when (frame.frameType) {
                LMDFrameType.DEVICE_STATUS -> {
                    val obj = JSONObject(String(frame.payload, Charsets.UTF_8))
                    _macStatus.value = MacStatusSnapshot(
                        deviceName = obj.optString("deviceName", "Mac"),
                        batteryLevel = obj.optInt("batteryLevel", -1),
                        isCharging = obj.optBoolean("isCharging", false)
                    )
                }
                LMDFrameType.CLIPBOARD_TEXT -> {
                    if (currentSettings.clipboardEnabled) {
                        clipboard.handleIncomingText(JSONObject(String(frame.payload, Charsets.UTF_8)))
                    }
                }
                LMDFrameType.FILE_OFFER -> files.handleFileOffer(JSONObject(String(frame.payload, Charsets.UTF_8)))
                LMDFrameType.FILE_RESUME -> files.handleFileResume(JSONObject(String(frame.payload, Charsets.UTF_8)))
                LMDFrameType.FILE_CHUNK -> files.handleFileChunk(LMDCodec.unpackFileChunk(frame.payload))
                LMDFrameType.FILE_ACK -> files.handleFileAck(JSONObject(String(frame.payload, Charsets.UTF_8)))
                LMDFrameType.FILE_CANCEL -> files.handleFileCancel(JSONObject(String(frame.payload, Charsets.UTF_8)))
                LMDFrameType.NOTIFICATION_REMOVE -> {
                    val key = JSONObject(String(frame.payload, Charsets.UTF_8)).optString("key")
                    NotificationMirrorService.current()?.dismissFromMac(key)
                }
                LMDFrameType.NOTIFICATION_REPLY -> {
                    val obj = JSONObject(String(frame.payload, Charsets.UTF_8))
                    NotificationMirrorService.current()?.replyFromMac(obj.optString("key"), obj.optString("text"))
                }
                LMDFrameType.SMS_LIST_REQ -> {
                    if (currentSettings.smsEnabled) {
                        val limit = JSONObject(String(frame.payload, Charsets.UTF_8)).optInt("limit", 50)
                        transport.sendJson(LMDFrameType.SMS_LIST_RES, sms.listThreads(limit))
                    }
                }
                LMDFrameType.SMS_MESSAGES_REQ -> {
                    if (currentSettings.smsEnabled) {
                        val obj = JSONObject(String(frame.payload, Charsets.UTF_8))
                        transport.sendJson(
                            LMDFrameType.SMS_MESSAGES_RES,
                            sms.listMessages(obj.optLong("threadId"), obj.optInt("limit", 100))
                        )
                    }
                }
                LMDFrameType.SMS_SEND_REQ -> {
                    if (currentSettings.smsEnabled) {
                        val obj = JSONObject(String(frame.payload, Charsets.UTF_8))
                        transport.sendJson(
                            LMDFrameType.SMS_SEND_RES,
                            sms.sendSms(obj.optString("address"), obj.optString("body"), obj.optString("requestId"))
                        )
                    }
                }
                LMDFrameType.PHOTOS_LIST_REQ -> {
                    if (currentSettings.photosEnabled) {
                        val limit = JSONObject(String(frame.payload, Charsets.UTF_8)).optInt("limit", 200)
                        transport.sendJson(LMDFrameType.PHOTOS_LIST_RES, photos.listNewestPhotos(limit))
                    }
                }
                LMDFrameType.PHOTO_THUMB_REQ -> {
                    if (currentSettings.photosEnabled) {
                        val obj = JSONObject(String(frame.payload, Charsets.UTF_8))
                        val (meta, bytes) = photos.loadThumbnail(obj.optString("id"), obj.optInt("maxDim", 320))
                        val packed = LMDCodec.packBinaryEnvelope(meta.toString().toByteArray(Charsets.UTF_8), bytes)
                        transport.send(LMDFrameType.PHOTO_THUMB_RES, packed)
                    }
                }
                LMDFrameType.PHOTO_FULL_REQ -> {
                    if (currentSettings.photosEnabled) {
                        val id = JSONObject(String(frame.payload, Charsets.UTF_8)).optString("id")
                        val (meta, bytes, needsChunked) = photos.readFullPhotoIfSmall(id)
                        if (needsChunked) {
                            photos.contentUriFor(id)?.let { uri -> files.sendUri(uri, batchId = "photo:$id") }
                        } else {
                            val packed = LMDCodec.packBinaryEnvelope(meta.toString().toByteArray(Charsets.UTF_8), bytes)
                            transport.send(LMDFrameType.PHOTO_FULL_RES, packed)
                        }
                    }
                }
                LMDFrameType.MEDIA_COMMAND -> {
                    if (currentSettings.mediaEnabled) {
                        val obj = JSONObject(String(frame.payload, Charsets.UTF_8))
                        val v = if (obj.has("value") && !obj.isNull("value")) obj.optLong("value") else null
                        NotificationMirrorService.current()?.handleMediaCommand(obj.optString("action"), v)
                    }
                }
                LMDFrameType.SCREEN_REQ -> when (val request = ScreenShare.parse(String(frame.payload, Charsets.UTF_8))) {
                    is ScreenShare.Request.Start -> askToShareScreen(request)
                    ScreenShare.Request.Cancel -> getSystemService(NotificationManager::class.java).cancel(SCREEN_ASK_NOTIF_ID)
                    null -> Unit
                }
                LMDFrameType.DISPLAY_REQ -> when (val request = ScreenShare.parse(String(frame.payload, Charsets.UTF_8))) {
                    is ScreenShare.Request.Start -> askToBeDisplay(request)
                    ScreenShare.Request.Cancel -> getSystemService(NotificationManager::class.java).cancel(DISPLAY_ASK_NOTIF_ID)
                    null -> Unit
                }
                else -> Unit
            }
        } catch (t: Throwable) {
            appendLog("Frame error (${frame.frameType}): ${t.message}")
        }
    }

    private fun ensureNotificationChannel() {
        val nm = getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
        val ch = NotificationChannel(CHANNEL_ID, "LinkMyDroid Connection", NotificationManager.IMPORTANCE_LOW).apply {
            description = "Keeps your phone linked to your Mac"
        }
        nm.createNotificationChannel(ch)
    }

    private fun buildNotification(route: TransportRoute): Notification {
        val openIntent = PendingIntent.getActivity(
            this, 0, Intent(this, MainActivity::class.java), PendingIntent.FLAG_IMMUTABLE
        )
        val sendClipIntent = PendingIntent.getService(
            this, 1,
            Intent(this, LinkForegroundService::class.java).setAction(ACTION_SEND_CLIPBOARD),
            PendingIntent.FLAG_IMMUTABLE
        )
        val lockIntent = PendingIntent.getService(
            this, 2,
            Intent(this, LinkForegroundService::class.java).setAction(ACTION_LOCK_MAC),
            PendingIntent.FLAG_IMMUTABLE
        )

        val status = if (route == TransportRoute.DISCONNECTED) {
            route.label
        } else {
            "Connected to ${prefs.loadPairing()?.macName ?: "Mac"}"
        }

        return NotificationCompat.Builder(this, CHANNEL_ID)
            .setSmallIcon(R.drawable.ic_notification)
            .setContentTitle("LinkMyDroid")
            .setContentText(status)
            .setOngoing(true)
            .setContentIntent(openIntent)
            .addAction(0, "Send Clipboard", sendClipIntent)
            .addAction(0, "Lock Mac", lockIntent)
            .build()
    }

    private fun updateNotification(route: TransportRoute) {
        val nm = getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
        nm.notify(NOTIF_ID, buildNotification(route))
    }

    /**
     * The Mac wants to show this screen. Android lets an app ask for that only from the front, so this is a
     * notification to tap; [ScreenConsentActivity] then puts up the system's own question.
     */
    private fun askToShareScreen(request: ScreenShare.Request.Start) = ask(
        request, SCREEN_ASK_NOTIF_ID, ScreenConsentActivity::class.java, "Show this screen on %s?",
        if (ScreenControlService.instance == null) "Tap, then choose to share"
        else "It can click and swipe here too. Tap, then choose to share",
    )

    /** The Mac wants this phone as one more display. A notification too, as [DisplayActivity] can't open from here. */
    private fun askToBeDisplay(request: ScreenShare.Request.Start) = ask(
        request, DISPLAY_ASK_NOTIF_ID, DisplayActivity::class.java, "Use this phone as a display for %s?", "Tap to start",
    )

    private fun ask(request: ScreenShare.Request.Start, id: Int, activity: Class<*>, title: String, text: String) {
        val host = transport.lanHost() ?: return
        val pairing = prefs.loadPairing() ?: return
        val nm = getSystemService(NotificationManager::class.java)
        nm.createNotificationChannel(
            NotificationChannel(CHANNEL_SCREEN_ASK, "Screen sharing requests", NotificationManager.IMPORTANCE_HIGH)
        )
        val open = Intent(this, activity)
            .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
            .putExtra(ScreenShareService.EXTRA_HOST, host)
            .putExtra(ScreenShareService.EXTRA_PORT, request.port)
            .putExtra(ScreenShareService.EXTRA_KEY, ScreenShare.sessionKey(pairing.masterKeyBytes(), request.salt))
        nm.notify(
            id,
            NotificationCompat.Builder(this, CHANNEL_SCREEN_ASK)
                .setContentTitle(title.format(pairing.macName))
                .setContentText(text)
                .setSmallIcon(R.drawable.ic_notification)
                .setAutoCancel(true)
                .setTimeoutAfter(SCREEN_ASK_MS)
                .setContentIntent(
                    PendingIntent.getActivity(
                        this, 3, open, PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
                    )
                )
                .build()
        )
    }

    /** Answers the Mac's request when the answer isn't the picture itself. */
    internal fun tellMacAboutScreen(state: String) {
        transport.sendJson(LMDFrameType.SCREEN_STATE, JSONObject().put("state", state))
    }

    private fun currentWifiIpv4(): String? {
        return try {
            val interfaces = NetworkInterface.getNetworkInterfaces()
            while (interfaces.hasMoreElements()) {
                val iface = interfaces.nextElement()
                if (!iface.isUp || iface.isLoopback) continue
                val addrs = iface.inetAddresses
                while (addrs.hasMoreElements()) {
                    val addr = addrs.nextElement()
                    if (addr is Inet4Address && !addr.isLoopbackAddress) {
                        return addr.hostAddress
                    }
                }
            }
            null
        } catch (_: Throwable) {
            null
        }
    }

    private fun appendLog(msg: String) {
        val ts = android.text.format.DateFormat.format("HH:mm:ss", System.currentTimeMillis())
        _logs.value = (listOf("[$ts] $msg") + _logs.value).take(150)
    }

    companion object {
        const val CHANNEL_ID = "linkmydroid_link"
        const val NOTIF_ID = 1001
        internal const val CHANNEL_SCREEN_ASK = "linkmydroid_screen_ask"
        private const val SCREEN_ASK_NOTIF_ID = 1006
        private const val DISPLAY_ASK_NOTIF_ID = 1009
        /** The Mac waits this long too (`ScreenShareManager.swift`, `PhoneDisplayManager.swift`). */
        private const val SCREEN_ASK_MS = 90_000L
        const val ACTION_SEND_CLIPBOARD = "io.github.djuuan.linkmydroid.SEND_CLIPBOARD"
        const val ACTION_LOCK_MAC = "io.github.djuuan.linkmydroid.LOCK_MAC"
        const val ACTION_RELOAD = "io.github.djuuan.linkmydroid.RELOAD"

        @Volatile var activeService: LinkForegroundService? = null

        fun start(context: Context, action: String? = null) {
            val intent = Intent(context, LinkForegroundService::class.java).apply {
                if (action != null) this.action = action
            }
            context.startForegroundService(intent)
        }
    }
}

class BootReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        if (intent.action == Intent.ACTION_BOOT_COMPLETED) {
            val prefs = SecurePrefs(context)
            if (prefs.loadPairing() != null) {
                LinkForegroundService.start(context)
            }
        }
    }
}
