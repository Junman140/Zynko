package dev.zynko.camera

import android.os.Build
import android.os.Handler
import android.os.Looper
import java.io.BufferedReader
import java.io.InputStreamReader
import java.io.OutputStream
import java.net.InetSocketAddress
import java.net.Socket
import java.net.SocketTimeoutException
import java.security.SecureRandom
import java.security.cert.CertificateException
import java.security.cert.X509Certificate
import java.util.concurrent.LinkedBlockingQueue
import javax.net.ssl.SSLContext
import javax.net.ssl.SSLSocket
import javax.net.ssl.X509TrustManager
import org.json.JSONObject

/**
 * The phone's end of the control link (see zynko-link on the hub).
 *
 * The first time, any hub certificate is accepted and both screens show
 * a code made from it; the operator compares them on the hub. After that
 * the certificate is pinned and the token reconnects without pairing.
 */
class HubLink(private val prefs: Prefs, private val listener: Listener) {

    sealed class State {
        data class Connecting(val host: String) : State()
        data class Pairing(val code: String) : State()
        data class Connected(val welcome: HubMsg.Welcome, val host: String) : State()
        data class Rejected(val reason: String) : State()
        data class Lost(val why: String) : State()
    }

    interface Listener {
        fun onState(state: State)
        fun onMessage(msg: HubMsg)
    }

    private val main = Handler(Looper.getMainLooper())
    private val outbox = LinkedBlockingQueue<JSONObject>()
    @Volatile private var running = false
    @Volatile private var socket: SSLSocket? = null
    private var thread: Thread? = null

    fun start(host: String, port: Int) {
        stop()
        running = true
        thread = Thread({ loop(host, port) }, "zynko-link").also { it.start() }
    }

    fun stop() {
        running = false
        try { socket?.close() } catch (_: Exception) {}
        thread?.join(1000)
        thread = null
    }

    fun send(msg: JSONObject) {
        outbox.offer(msg)
    }

    private fun post(state: State) = main.post { listener.onState(state) }
    private fun post(msg: HubMsg) = main.post { listener.onMessage(msg) }

    private fun loop(host: String, port: Int) {
        var backoffMs = 500L
        while (running) {
            post(State.Connecting(host))
            val keepTrying = try {
                session(host, port)
            } catch (e: Exception) {
                if (running) post(State.Lost(e.message ?: e.javaClass.simpleName))
                true
            }
            if (!keepTrying || !running) break
            Thread.sleep(backoffMs)
            backoffMs = (backoffMs * 2).coerceAtMost(4000)
        }
    }

    /** One connection. Returns false when it should not retry (rejected). */
    private fun session(host: String, port: Int): Boolean {
        val pinned = prefs.hubFingerprint
        var seen: String? = null
        val trust = object : X509TrustManager {
            override fun checkClientTrusted(chain: Array<out X509Certificate>, authType: String) {
                throw CertificateException("no client certificates")
            }
            override fun checkServerTrusted(chain: Array<out X509Certificate>, authType: String) {
                val fp = Protocol.sha256Hex(chain[0].encoded)
                if (pinned != null && fp != pinned) {
                    throw CertificateException("This is not the hub this phone paired with")
                }
                seen = fp
            }
            override fun getAcceptedIssuers(): Array<X509Certificate> = arrayOf()
        }
        val ctx = SSLContext.getInstance("TLS").apply { init(null, arrayOf(trust), SecureRandom()) }
        val raw = Socket()
        raw.connect(InetSocketAddress(host, port), 4000)
        raw.tcpNoDelay = true
        val s = ctx.socketFactory.createSocket(raw, host, port, true) as SSLSocket
        socket = s
        s.soTimeout = 50
        s.startHandshake()
        val fp = seen ?: throw CertificateException("no hub certificate")
        val out: OutputStream = s.outputStream
        val input = BufferedReader(InputStreamReader(s.inputStream, Charsets.UTF_8))
        fun write(j: JSONObject) {
            out.write((j.toString() + "\n").toByteArray())
            out.flush()
        }
        val nonce = ByteArray(16).also { SecureRandom().nextBytes(it) }.joinToString("") { "%02x".format(it) }
        write(Protocol.hello(prefs.deviceId, prefs.cameraName, "${Build.MANUFACTURER} ${Build.MODEL}", prefs.hubToken?.takeIf { pinned != null }, nonce))

        var lastHeard = System.currentTimeMillis()
        var lastPing = lastHeard
        var pingN = 0L
        val line = StringBuilder()
        while (running) {
            while (true) {
                val m = outbox.poll() ?: break
                write(m)
            }
            val now = System.currentTimeMillis()
            if (now - lastPing > 2000) {
                write(Protocol.ping(++pingN))
                lastPing = now
            }
            // Read whatever is there, line by line, without blocking long.
            val c = try { input.read() } catch (_: SocketTimeoutException) { -2 }
            when {
                c == -1 -> throw java.io.IOException("The hub closed the connection")
                c == -2 -> {
                    if (System.currentTimeMillis() - lastHeard > 6000) {
                        throw java.io.IOException("The hub stopped answering")
                    }
                }
                c.toChar() == '\n' -> {
                    lastHeard = System.currentTimeMillis()
                    val msg = HubMsg.parse(line.toString())
                    line.setLength(0)
                    when (msg) {
                        is HubMsg.Pairing -> {
                            // Show the code computed here, from the certificate
                            // this phone saw; the hub shows its own.
                            post(State.Pairing(Protocol.pairingCode(fp, nonce)))
                        }
                        is HubMsg.Welcome -> {
                            if (msg.token != null) {
                                prefs.hubToken = msg.token
                                prefs.hubFingerprint = fp
                            }
                            prefs.hubName = msg.hubName
                            prefs.lastHost = host
                            prefs.lastPort = port
                            post(State.Connected(msg, host))
                        }
                        is HubMsg.Rejected -> {
                            post(State.Rejected(msg.reason))
                            return false
                        }
                        is HubMsg.Ping -> write(Protocol.pong(msg.n))
                        is HubMsg.Pong -> {}
                        null -> {}
                        else -> post(msg)
                    }
                }
                else -> line.append(c.toChar())
            }
        }
        s.close()
        return false
    }
}
