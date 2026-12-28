package io.github.djuuan.linkmydroid.adb

import android.content.Context
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.isActive
import kotlinx.coroutines.launch
import java.io.DataInputStream
import java.io.File
import java.net.InetAddress
import java.net.ServerSocket
import java.security.SecureRandom

/**
 * Extracts `clipboard-agent.dex` from assets, opens an authenticated localhost TCP receiver,
 * launches the agent over Wireless ADB, and automatically recovers it if Android kills it.
 */
class ClipboardAgentSupervisor(
    private val context: Context,
    private val adbClient: WirelessAdbClient,
    private val onClipboardCaptured: (String) -> Unit
) {
    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.IO)
    private val token: String = ByteArray(16).also { SecureRandom().nextBytes(it) }
        .joinToString("") { "%02x".format(it) }
    private var serverSocket: ServerSocket? = null
    private var acceptJob: Job? = null
    private var watchdogJob: Job? = null

    private val _agentRunning = MutableStateFlow(false)
    val agentRunning: StateFlow<Boolean> = _agentRunning

    private val _statusText = MutableStateFlow("Inactive")
    val statusText: StateFlow<String> = _statusText

    fun start() {
        stop()
        adbClient.startDiscovery()
        startLocalReceiver()
        watchdogJob = scope.launch {
            while (isActive) {
                val ep = adbClient.connectEndpoint.value
                if (ep != null && !_agentRunning.value) {
                    launchAgentOnEndpoint(ep)
                } else if (ep == null) {
                    _statusText.value = "Waiting for Wireless debugging…"
                }
                delay(15_000)
            }
        }
    }

    fun stop() {
        watchdogJob?.cancel()
        watchdogJob = null
        acceptJob?.cancel()
        acceptJob = null
        try { serverSocket?.close() } catch (_: Throwable) {}
        serverSocket = null
        _agentRunning.value = false
        _statusText.value = "Inactive"
    }

    suspend fun triggerLaunchNow(host: String, port: Int): Result<String> {
        return launchAgentOnEndpoint(AdbEndpoint(host, port, "manual"))
    }

    private fun startLocalReceiver() {
        acceptJob = scope.launch {
            try {
                val ss = ServerSocket(LOCAL_PORT, 8, InetAddress.getByName("127.0.0.1"))
                serverSocket = ss
                while (isActive && !ss.isClosed) {
                    val client = ss.accept()
                    launch {
                        client.use { sock ->
                            val din = DataInputStream(sock.getInputStream())
                            val tokLen = din.readInt()
                            if (tokLen <= 0 || tokLen > 256) return@use
                            val tokBytes = ByteArray(tokLen)
                            din.readFully(tokBytes)
                            if (String(tokBytes, Charsets.UTF_8) != token) return@use

                            val txtLen = din.readInt()
                            if (txtLen <= 0 || txtLen > 1_000_000) return@use
                            val txtBytes = ByteArray(txtLen)
                            din.readFully(txtBytes)
                            val text = String(txtBytes, Charsets.UTF_8)
                            _agentRunning.value = true
                            _statusText.value = "Active (background capture running)"
                            onClipboardCaptured(text)
                        }
                    }
                }
            } catch (_: Throwable) {}
        }
    }

    private suspend fun launchAgentOnEndpoint(ep: AdbEndpoint): Result<String> {
        val dexFile = extractDex() ?: return Result.failure(IllegalStateException("clipboard-agent.dex missing"))
        val remoteDex = "/data/local/tmp/lmd_clipboard_agent.dex"
        val cmd = "cp '${dexFile.absolutePath}' '$remoteDex' 2>/dev/null; " +
            "pkill -f LinkMyDroidClipAgent 2>/dev/null; " +
            "nohup env CLASSPATH='$remoteDex' app_process /system/bin " +
            "--nice-name=LinkMyDroidClipAgent " +
            "io.github.djuuan.linkmydroid.agent.ClipboardAgent $LOCAL_PORT $token >/dev/null 2>&1 &"
        val res = adbClient.runShellCommand(ep.host, ep.port, cmd)
        if (res.isSuccess) {
            _agentRunning.value = true
            _statusText.value = "Active via ${ep.host}:${ep.port}"
        } else {
            _agentRunning.value = false
            _statusText.value = "ADB error: ${res.exceptionOrNull()?.message ?: "unauthorized"}"
        }
        return res
    }

    private fun extractDex(): File? {
        return try {
            val out = File(context.getExternalFilesDir(null) ?: context.filesDir, "clipboard-agent.dex")
            context.assets.open("clipboard-agent.dex").use { inp ->
                out.outputStream().use { inp.copyTo(it) }
            }
            out.setReadable(true, false)
            out
        } catch (_: Throwable) {
            null
        }
    }

    companion object {
        const val LOCAL_PORT = 47829
    }
}
