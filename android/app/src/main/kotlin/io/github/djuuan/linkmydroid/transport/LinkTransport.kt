package io.github.djuuan.linkmydroid.transport

import android.content.Context
import android.net.nsd.NsdManager
import android.net.nsd.NsdServiceInfo
import io.github.djuuan.linkmydroid.protocol.LMDCodec
import io.github.djuuan.linkmydroid.protocol.LMDDecodedFrame
import io.github.djuuan.linkmydroid.protocol.LMDDerivedKeys
import io.github.djuuan.linkmydroid.protocol.LMDDirection
import io.github.djuuan.linkmydroid.protocol.LMDFrameType
import io.github.djuuan.linkmydroid.protocol.PairingConfig
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.cancel
import kotlinx.coroutines.channels.Channel
import kotlinx.coroutines.delay
import kotlinx.coroutines.isActive
import kotlinx.coroutines.launch
import okhttp3.OkHttpClient
import okhttp3.Request
import okhttp3.Response
import okhttp3.WebSocket
import okhttp3.WebSocketListener
import okio.ByteString
import okio.ByteString.Companion.toByteString
import org.json.JSONObject
import java.io.DataInputStream
import java.io.OutputStream
import java.net.InetSocketAddress
import java.net.Socket
import java.security.SecureRandom
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicLong

enum class TransportRoute(val label: String) {
    DISCONNECTED("Disconnected"),
    LAN("Direct Wi-Fi"),
    RELAY("Relay")
}

interface LinkTransportListener {
    fun onRouteChanged(route: TransportRoute)
    fun onFrameReceived(frame: LMDDecodedFrame)
    fun onLog(message: String)
}

class LinkTransport(
    private val context: Context,
    private val listener: LinkTransportListener
) {
    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.IO)
    private val sendLock = Any()
    private val rng = SecureRandom()

    @Volatile private var config: PairingConfig? = null
    @Volatile private var keys: LMDDerivedKeys? = null
    @Volatile private var discoveredHost: String? = null
    @Volatile private var discoveredPort: Int = 47821

    @Volatile private var lanSocket: Socket? = null
    @Volatile private var lanOut: OutputStream? = null
    /** The Mac hangs up on a phone it isn't using right now, so the link counts only once it has answered. */
    @Volatile private var lanVerified = false
    @Volatile private var relaySocket: WebSocket? = null
    @Volatile private var relayMacOnline: Boolean = false
    @Volatile private var currentRoute: TransportRoute = TransportRoute.DISCONNECTED

    private var sendEpoch: Int = rng.nextInt().let { if (it == 0) 1 else it }
    private val sendSeq = AtomicLong(0)
    private var lastRecvEpoch: Int = 0
    private var lastRecvSeq: Long = 0

    private var lanJob: Job? = null
    private var heartbeatJob: Job? = null
    private var sendWorkerJob: Job? = null
    private val outboundQueue = Channel<ByteArray>(Channel.UNLIMITED)
    private var nsdManager: NsdManager? = null
    private var discoveryListener: NsdManager.DiscoveryListener? = null
    private val okHttp = OkHttpClient.Builder()
        .pingInterval(20, TimeUnit.SECONDS)
        .readTimeout(0, TimeUnit.MILLISECONDS)
        .build()

    fun start(pairing: PairingConfig, relayUrlOverride: String? = null, relayTokenOverride: String? = null) {
        stop()
        config = pairing
        keys = pairing.deriveKeys()
        discoveredHost = pairing.lanHost
        discoveredPort = pairing.lanPort
        sendEpoch = rng.nextInt().let { if (it == 0) 1 else it }
        sendSeq.set(0)
        lastRecvEpoch = 0
        lastRecvSeq = 0

        startNsdDiscovery(pairing)
        startSendWorker()
        startLanLoop()

        val relayUrl = relayUrlOverride?.takeIf { it.isNotBlank() } ?: pairing.relayUrl
        val relayToken = relayTokenOverride?.takeIf { it.isNotBlank() } ?: pairing.relayToken
        if (!relayUrl.isNullOrBlank()) {
            connectRelay(relayUrl, relayToken)
        }
        startHeartbeat()
    }

    fun stop() {
        lanJob?.cancel()
        lanJob = null
        heartbeatJob?.cancel()
        heartbeatJob = null
        sendWorkerJob?.cancel()
        sendWorkerJob = null
        while (outboundQueue.tryReceive().isSuccess) {}
        stopNsdDiscovery()
        closeLanSocket()
        relaySocket?.close(1000, "Stopped")
        relaySocket = null
        relayMacOnline = false
        updateRoute()
    }

    /** The Mac's address while linked straight to it on this network. */
    fun lanHost(): String? = lanSocket?.takeIf { it.isConnected && !it.isClosed }?.inetAddress?.hostAddress

    fun destroy() {
        stop()
        scope.cancel()
    }

    fun send(frameType: LMDFrameType, payload: ByteArray) {
        val k = keys ?: return
        val wire = synchronized(sendLock) {
            val seq = sendSeq.incrementAndGet()
            LMDCodec.encodeFrame(k, LMDDirection.PHONE_TO_MAC, frameType, sendEpoch, seq, payload)
        }
        outboundQueue.trySend(wire)
    }

    private fun startSendWorker() {
        sendWorkerJob?.cancel()
        sendWorkerJob = scope.launch {
            for (wire in outboundQueue) {
                val out = lanOut
                if (out != null && lanSocket?.isConnected == true) {
                    try {
                        out.write(wire)
                        out.flush()
                        continue
                    } catch (_: Throwable) {
                        closeLanSocket()
                        updateRoute()
                    }
                }
                val ws = relaySocket
                if (ws != null && relayMacOnline) {
                    ws.send(wire.toByteString())
                }
            }
        }
    }

    fun sendJson(frameType: LMDFrameType, json: JSONObject) {
        send(frameType, json.toString().toByteArray(Charsets.UTF_8))
    }

    private fun startNsdDiscovery(pairing: PairingConfig) {
        try {
            val mgr = context.getSystemService(Context.NSD_SERVICE) as? NsdManager ?: return
            nsdManager = mgr
            val dl = object : NsdManager.DiscoveryListener {
                override fun onDiscoveryStarted(serviceType: String) {
                    listener.onLog("mDNS browsing _linkmydroid._tcp")
                }
                override fun onServiceFound(serviceInfo: NsdServiceInfo) {
                    if (!serviceInfo.serviceType.contains("_linkmydroid._tcp")) return
                    @Suppress("DEPRECATION")
                    mgr.resolveService(serviceInfo, object : NsdManager.ResolveListener {
                        override fun onResolveFailed(info: NsdServiceInfo, errorCode: Int) {}
                        override fun onServiceResolved(info: NsdServiceInfo) {
                            val pidPrefix = info.attributes["pid"]?.let { String(it, Charsets.UTF_8) }
                            if (pidPrefix != null && !pairing.pairId.startsWith(pidPrefix)) return
                            val host = info.host?.hostAddress ?: return
                            discoveredHost = host
                            discoveredPort = info.port
                            listener.onLog("Discovered Mac via mDNS: $host:${info.port}")
                        }
                    })
                }
                override fun onServiceLost(serviceInfo: NsdServiceInfo) {}
                override fun onDiscoveryStopped(serviceType: String) {}
                override fun onStartDiscoveryFailed(serviceType: String, errorCode: Int) {}
                override fun onStopDiscoveryFailed(serviceType: String, errorCode: Int) {}
            }
            discoveryListener = dl
            mgr.discoverServices("_linkmydroid._tcp.", NsdManager.PROTOCOL_DNS_SD, dl)
        } catch (t: Throwable) {
            listener.onLog("mDNS discovery unavailable: ${t.message}")
        }
    }

    private fun stopNsdDiscovery() {
        try {
            discoveryListener?.let { nsdManager?.stopServiceDiscovery(it) }
        } catch (_: Throwable) {}
        discoveryListener = null
    }

    private fun startLanLoop() {
        lanJob = scope.launch {
            while (isActive) {
                val host = discoveredHost
                val port = discoveredPort
                if (host.isNullOrBlank()) {
                    delay(2000)
                    continue
                }
                try {
                    val sock = Socket()
                    sock.tcpNoDelay = true
                    sock.keepAlive = true
                    sock.connect(InetSocketAddress(host, port), 4000)
                    lanSocket = sock
                    lanOut = sock.getOutputStream()
                    lastRecvEpoch = 0
                    lastRecvSeq = 0
                    sendJson(LMDFrameType.PING, JSONObject().put("ts", System.currentTimeMillis()))

                    val din = DataInputStream(sock.getInputStream())
                    val k = keys ?: break
                    while (isActive && !sock.isClosed) {
                        val bodyLen = din.readInt()
                        if (bodyLen < LMDCodec.HEADER_SIZE + LMDCodec.TAG_SIZE || bodyLen > LMDCodec.MAX_FRAME_BYTES) {
                            throw IllegalStateException("Invalid frame length: $bodyLen")
                        }
                        val body = ByteArray(bodyLen)
                        din.readFully(body)
                        val frame = LMDCodec.decodeFrameBody(body, k, LMDDirection.MAC_TO_PHONE)
                        if (!lanVerified) {
                            lanVerified = true
                            listener.onLog("Connected to Mac over LAN ($host:$port)")
                            updateRoute()
                        }
                        handleVerifiedFrame(frame)
                    }
                } catch (_: Throwable) {
                    closeLanSocket()
                    updateRoute()
                    delay(3000)
                }
            }
        }
    }

    private fun connectRelay(rawUrl: String, token: String?) {
        val k = keys ?: return
        var base = rawUrl.trim()
        if (!base.contains("/ws")) {
            base = if (base.endsWith("/")) "${base}ws" else "$base/ws"
        }
        val sep = if (base.contains("?")) "&" else "?"
        val fullUrl = "${base}${sep}room=${k.relayRoomId}&role=phone"
        val reqBuilder = Request.Builder().url(fullUrl)
        if (!token.isNullOrBlank()) {
            reqBuilder.header("Authorization", "Bearer $token")
        }
        listener.onLog("Connecting to relay...")
        relaySocket = okHttp.newWebSocket(reqBuilder.build(), object : WebSocketListener() {
            override fun onMessage(webSocket: WebSocket, bytes: ByteString) {
                val dk = keys ?: return
                try {
                    val frame = LMDCodec.decodeWireFrame(bytes.toByteArray(), dk, LMDDirection.MAC_TO_PHONE)
                    handleVerifiedFrame(frame)
                } catch (_: Throwable) {}
            }

            override fun onMessage(webSocket: WebSocket, text: String) {
                try {
                    val obj = JSONObject(text)
                    if (obj.optString("type") == "presence") {
                        relayMacOnline = obj.optBoolean("mac", false)
                        updateRoute()
                    }
                } catch (_: Throwable) {}
            }

            override fun onFailure(webSocket: WebSocket, t: Throwable, response: Response?) {
                relayMacOnline = false
                relaySocket = null
                updateRoute()
                scope.launch {
                    delay(5000)
                    if (config != null) connectRelay(rawUrl, token)
                }
            }

            override fun onClosed(webSocket: WebSocket, code: Int, reason: String) {
                relayMacOnline = false
                relaySocket = null
                updateRoute()
            }
        })
    }

    private fun handleVerifiedFrame(frame: LMDDecodedFrame) {
        if (frame.epoch == lastRecvEpoch) {
            if (frame.seq <= lastRecvSeq) return
        } else {
            lastRecvEpoch = frame.epoch
        }
        lastRecvSeq = frame.seq

        when (frame.frameType) {
            LMDFrameType.PING -> sendJson(LMDFrameType.PONG, JSONObject().put("ts", System.currentTimeMillis()))
            LMDFrameType.PONG -> Unit
            else -> listener.onFrameReceived(frame)
        }
    }

    private fun startHeartbeat() {
        heartbeatJob = scope.launch {
            while (isActive) {
                delay(15_000)
                if (currentRoute != TransportRoute.DISCONNECTED) {
                    sendJson(LMDFrameType.PING, JSONObject().put("ts", System.currentTimeMillis()))
                }
            }
        }
    }

    private fun closeLanSocket() {
        try { lanSocket?.close() } catch (_: Throwable) {}
        lanSocket = null
        lanOut = null
        lanVerified = false
    }

    private fun updateRoute() {
        val next = when {
            lanVerified && lanSocket?.isClosed == false -> TransportRoute.LAN
            relaySocket != null && relayMacOnline -> TransportRoute.RELAY
            else -> TransportRoute.DISCONNECTED
        }
        if (next != currentRoute) {
            currentRoute = next
            listener.onRouteChanged(next)
        }
    }
}
