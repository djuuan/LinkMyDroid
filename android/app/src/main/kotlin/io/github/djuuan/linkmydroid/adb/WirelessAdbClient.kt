package io.github.djuuan.linkmydroid.adb

import android.content.Context
import android.net.nsd.NsdManager
import android.net.nsd.NsdServiceInfo
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.withContext
import org.bouncycastle.asn1.x500.X500Name
import org.bouncycastle.cert.jcajce.JcaX509CertificateConverter
import org.bouncycastle.cert.jcajce.JcaX509v3CertificateBuilder
import org.bouncycastle.operator.jcajce.JcaContentSignerBuilder
import java.io.File
import java.io.InputStream
import java.io.OutputStream
import java.math.BigInteger
import java.net.Socket
import java.nio.ByteBuffer
import java.nio.ByteOrder
import java.security.KeyFactory
import java.security.KeyPair
import java.security.KeyPairGenerator
import java.security.PrivateKey
import java.security.SecureRandom
import java.security.cert.CertificateFactory
import java.security.cert.X509Certificate
import java.security.spec.PKCS8EncodedKeySpec
import java.security.spec.X509EncodedKeySpec
import java.util.Date
import javax.net.ssl.KeyManagerFactory
import javax.net.ssl.SSLContext
import javax.net.ssl.SSLSocket
import javax.net.ssl.TrustManager
import javax.net.ssl.X509TrustManager

data class AdbEndpoint(val host: String, val port: Int, val serviceName: String)

/**
 * Pure-Kotlin local Wireless Debugging (ADB-over-TLS) discovery & shell execution client.
 * Discovers Android's own `_adb-tls-connect._tcp` and `_adb-tls-pairing._tcp` mDNS services,
 * manages an app-private RSA-2048 X.509 identity, and executes shell commands on localhost
 * so LinkMyDroid can run & recover its background clipboard-agent DEX.
 */
class WirelessAdbClient(private val context: Context) {
    private val keyDir = File(context.filesDir, "adb-keys").apply { mkdirs() }
    private val _connectEndpoint = MutableStateFlow<AdbEndpoint?>(null)
    val connectEndpoint: StateFlow<AdbEndpoint?> = _connectEndpoint

    private val _pairingEndpoint = MutableStateFlow<AdbEndpoint?>(null)
    val pairingEndpoint: StateFlow<AdbEndpoint?> = _pairingEndpoint

    private var nsdManager: NsdManager? = null
    private var connectListener: NsdManager.DiscoveryListener? = null
    private var pairingListener: NsdManager.DiscoveryListener? = null

    fun startDiscovery() {
        stopDiscovery()
        val mgr = context.getSystemService(Context.NSD_SERVICE) as? NsdManager ?: return
        nsdManager = mgr
        connectListener = makeListener(mgr, "_adb-tls-connect._tcp.") { _connectEndpoint.value = it }
        pairingListener = makeListener(mgr, "_adb-tls-pairing._tcp.") { _pairingEndpoint.value = it }
        try { mgr.discoverServices("_adb-tls-connect._tcp.", NsdManager.PROTOCOL_DNS_SD, connectListener) } catch (_: Throwable) {}
        try { mgr.discoverServices("_adb-tls-pairing._tcp.", NsdManager.PROTOCOL_DNS_SD, pairingListener) } catch (_: Throwable) {}
    }

    fun stopDiscovery() {
        try { connectListener?.let { nsdManager?.stopServiceDiscovery(it) } } catch (_: Throwable) {}
        try { pairingListener?.let { nsdManager?.stopServiceDiscovery(it) } } catch (_: Throwable) {}
        connectListener = null
        pairingListener = null
    }

    private fun makeListener(
        mgr: NsdManager,
        type: String,
        onFound: (AdbEndpoint) -> Unit
    ): NsdManager.DiscoveryListener = object : NsdManager.DiscoveryListener {
        override fun onDiscoveryStarted(serviceType: String) {}
        override fun onServiceFound(serviceInfo: NsdServiceInfo) {
            if (!serviceInfo.serviceType.contains(type.removeSuffix("."))) return
            @Suppress("DEPRECATION")
            mgr.resolveService(serviceInfo, object : NsdManager.ResolveListener {
                override fun onResolveFailed(info: NsdServiceInfo, errorCode: Int) {}
                override fun onServiceResolved(info: NsdServiceInfo) {
                    val host = info.host?.hostAddress ?: "127.0.0.1"
                    onFound(AdbEndpoint(host, info.port, info.serviceName))
                }
            })
        }
        override fun onServiceLost(serviceInfo: NsdServiceInfo) {}
        override fun onDiscoveryStopped(serviceType: String) {}
        override fun onStartDiscoveryFailed(serviceType: String, errorCode: Int) {}
        override fun onStopDiscoveryFailed(serviceType: String, errorCode: Int) {}
    }

    fun ensureIdentity(): Pair<KeyPair, X509Certificate> {
        val privFile = File(keyDir, "adb.priv")
        val pubFile = File(keyDir, "adb.pub")
        val certFile = File(keyDir, "adb.crt")

        if (privFile.exists() && pubFile.exists() && certFile.exists()) {
            val kf = KeyFactory.getInstance("RSA")
            val priv = kf.generatePrivate(PKCS8EncodedKeySpec(privFile.readBytes()))
            val pub = kf.generatePublic(X509EncodedKeySpec(pubFile.readBytes()))
            val cert = CertificateFactory.getInstance("X.509")
                .generateCertificate(certFile.inputStream()) as X509Certificate
            return KeyPair(pub, priv) to cert
        }

        val kpg = KeyPairGenerator.getInstance("RSA")
        kpg.initialize(2048, SecureRandom())
        val kp = kpg.generateKeyPair()

        val now = System.currentTimeMillis()
        val subject = X500Name("CN=LinkMyDroid Self-ADB,O=Kenny")
        val builder = JcaX509v3CertificateBuilder(
            subject,
            BigInteger.valueOf(now),
            Date(now - 86_400_000L),
            Date(now + 3650L * 86_400_000L),
            subject,
            kp.public
        )
        val signer = JcaContentSignerBuilder("SHA256withRSA").build(kp.private)
        val cert = JcaX509CertificateConverter().getCertificate(builder.build(signer))

        privFile.writeBytes(kp.private.encoded)
        pubFile.writeBytes(kp.public.encoded)
        certFile.writeBytes(cert.encoded)
        return kp to cert
    }

    private fun buildTlsContext(privateKey: PrivateKey, cert: X509Certificate): SSLContext {
        val ks = java.security.KeyStore.getInstance(java.security.KeyStore.getDefaultType())
        ks.load(null, null)
        ks.setKeyEntry("adb", privateKey, CharArray(0), arrayOf(cert))
        val kmf = KeyManagerFactory.getInstance(KeyManagerFactory.getDefaultAlgorithm())
        kmf.init(ks, CharArray(0))

        val trustAll = arrayOf<TrustManager>(object : X509TrustManager {
            override fun checkClientTrusted(chain: Array<X509Certificate>?, authType: String?) {}
            override fun checkServerTrusted(chain: Array<X509Certificate>?, authType: String?) {}
            override fun getAcceptedIssuers(): Array<X509Certificate> = emptyArray()
        })
        return SSLContext.getInstance("TLSv1.3").apply {
            init(kmf.keyManagers, trustAll, SecureRandom())
        }
    }

    /**
     * Connects to the local Wireless Debugging port over ADB-over-TLS and executes a single shell command.
     */
    suspend fun runShellCommand(host: String, port: Int, command: String): Result<String> =
        withContext(Dispatchers.IO) {
            runCatching {
                val (kp, cert) = ensureIdentity()
                val raw = Socket(host, port).apply { soTimeout = 6000 }
                try {
                    val out = raw.getOutputStream()
                    val inp = raw.getInputStream()

                    // ADB CNXN -> STLS upgrade handshake
                    writeAdbPacket(out, A_CNXN, 0x01000001, 256 * 1024, "host::features=shell_v2,cmd\u0000".toByteArray())
                    val resp = readAdbPacket(inp)
                    val activeOut: OutputStream
                    val activeIn: InputStream
                    var tlsSock: SSLSocket? = null

                    if (resp.command == A_STLS) {
                        writeAdbPacket(out, A_STLS, 0x01000000, 0, ByteArray(0))
                        val ctx = buildTlsContext(kp.private, cert)
                        tlsSock = (ctx.socketFactory.createSocket(raw, host, port, true) as SSLSocket).apply {
                            enabledProtocols = arrayOf("TLSv1.3", "TLSv1.2")
                            startHandshake()
                        }
                        activeOut = tlsSock.outputStream
                        activeIn = tlsSock.inputStream
                        val cnxn = readAdbPacket(activeIn)
                        require(cnxn.command == A_CNXN) { "ADB TLS rejected (pair device first)" }
                    } else {
                        require(resp.command == A_CNXN) { "ADB daemon requires authorization" }
                        activeOut = out
                        activeIn = inp
                    }

                    val localId = 1
                    writeAdbPacket(activeOut, A_OPEN, localId, 0, "shell:$command\u0000".toByteArray())
                    val output = StringBuilder()
                    var remoteId = 0
                    while (true) {
                        val pkt = readAdbPacket(activeIn)
                        when (pkt.command) {
                            A_OKAY -> remoteId = pkt.arg0
                            A_WRTE -> {
                                output.append(String(pkt.payload, Charsets.UTF_8))
                                writeAdbPacket(activeOut, A_OKAY, localId, pkt.arg0, ByteArray(0))
                            }
                            A_CLSE -> {
                                writeAdbPacket(activeOut, A_CLSE, localId, remoteId, ByteArray(0))
                                break
                            }
                        }
                    }
                    tlsSock?.close()
                    output.toString()
                } finally {
                    raw.close()
                }
            }
        }

    private data class AdbPacket(val command: Int, val arg0: Int, val arg1: Int, val payload: ByteArray)

    private fun writeAdbPacket(out: OutputStream, command: Int, arg0: Int, arg1: Int, payload: ByteArray) {
        var checksum = 0
        for (b in payload) checksum += (b.toInt() and 0xFF)
        val header = ByteBuffer.allocate(24).order(ByteOrder.LITTLE_ENDIAN).apply {
            putInt(command)
            putInt(arg0)
            putInt(arg1)
            putInt(payload.size)
            putInt(checksum)
            putInt(command xor -1)
        }.array()
        out.write(header)
        if (payload.isNotEmpty()) out.write(payload)
        out.flush()
    }

    private fun readAdbPacket(inp: InputStream): AdbPacket {
        val hdr = ByteArray(24)
        readExact(inp, hdr)
        val bb = ByteBuffer.wrap(hdr).order(ByteOrder.LITTLE_ENDIAN)
        val cmd = bb.int
        val arg0 = bb.int
        val arg1 = bb.int
        val len = bb.int
        bb.int // checksum
        bb.int // magic
        val payload = ByteArray(len)
        if (len > 0) readExact(inp, payload)
        return AdbPacket(cmd, arg0, arg1, payload)
    }

    private fun readExact(inp: InputStream, buf: ByteArray) {
        var off = 0
        while (off < buf.size) {
            val n = inp.read(buf, off, buf.size - off)
            if (n < 0) throw java.io.EOFException("ADB stream closed")
            off += n
        }
    }

    companion object {
        private const val A_CNXN = 0x4e584e43
        private const val A_STLS = 0x534c5453
        private const val A_OPEN = 0x4e45504f
        private const val A_OKAY = 0x59414b4f
        private const val A_CLSE = 0x45534c43
        private const val A_WRTE = 0x45545257
    }
}
