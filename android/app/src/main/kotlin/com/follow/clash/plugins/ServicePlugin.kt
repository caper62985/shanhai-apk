package com.follow.clash.plugins

import com.follow.clash.ServiceState
import android.content.Context
import android.net.ConnectivityManager
import android.net.NetworkCapabilities
import java.net.HttpURLConnection
import java.net.URL
import com.follow.clash.common.GlobalState
import com.follow.clash.core.Core
import com.follow.clash.core.NativeCore
import com.follow.clash.service.NetworkObserver
import com.follow.clash.service.VpnService
import io.flutter.embedding.engine.plugins.FlutterPlugin
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.cancel
import kotlinx.coroutines.launch
import java.net.InetAddress
import java.net.InetSocketAddress
import java.net.Socket

class ServicePlugin : FlutterPlugin, MethodChannel.MethodCallHandler {
    private lateinit var appContext: Context
    internal lateinit var serviceChannel: ServiceChannel
        private set
    private lateinit var scope: CoroutineScope

    @Volatile
    private var dartSession = 0L

    override fun onAttachedToEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        appContext = binding.applicationContext
        scope = CoroutineScope(SupervisorJob() + Dispatchers.Default)
        // The main thread is also Flutter's UI thread, where "init" would load it.
        scope.launch {
            runCatching { Core.load() }
                .onFailure { error -> GlobalState.log("Unable to load the Core: $error") }
        }
        serviceChannel =
            ServiceChannel(binding.binaryMessenger, ServiceState.machine, scope, onPluginCall = this)
        serviceChannel.reportUsageKept()
    }

    override fun onDetachedFromEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        serviceChannel.detach()
        scope.cancel()
        closeDartSession()
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "init" -> initialize(result)
            "session" -> attachSession(call, result)
            "probeEndpoint" -> probeEndpoint(call, result)
            "directHttp" -> directHttp(call, result)
            else -> result.notImplemented()
        }
    }

    private fun probeEndpoint(call: MethodCall, result: MethodChannel.Result) {
        val host = call.argument<String>("host")?.trim().orEmpty()
        val port = call.argument<Number>("port")?.toInt() ?: 0
        val timeout = (call.argument<Number>("timeoutMs")?.toInt() ?: 5000)
            .coerceIn(250, 15000)
        if (host.isEmpty() || port !in 1..65535) {
            result.error("INVALID_ENDPOINT", "Invalid node endpoint", null)
            return
        }
        scope.launch(Dispatchers.IO) {
            try {
                // Resolve before the timer: the returned value is TCP connect time only.
                val addresses = InetAddress.getAllByName(host)
                var connectedMs: Long? = null
                for (address in addresses) {
                    val socket = Socket()
                    try {
                        if (VpnService.protectProbeSocket(socket) == false) {
                            throw IllegalStateException("Unable to protect probe socket")
                        }
                        val started = System.nanoTime()
                        socket.connect(InetSocketAddress(address, port), timeout)
                        connectedMs = ((System.nanoTime() - started + 999_999L) / 1_000_000L)
                            .coerceAtLeast(1L)
                        break
                    } catch (_: Exception) {
                        // Try the next resolved address; never include DNS or later proxy work.
                    } finally {
                        runCatching { socket.close() }
                    }
                }
                if (connectedMs == null) {
                    result.error("ENTRY_CONNECT_FAILED", "Node entry is unreachable", null)
                } else {
                    result.success(connectedMs.toInt())
                }
            } catch (_: Exception) {
                result.error("ENTRY_RESOLVE_FAILED", "Unable to resolve node entry", null)
            }
        }
    }

    private fun directHttp(call: MethodCall, result: MethodChannel.Result) {
        val url = call.argument<String>("url")?.trim().orEmpty()
        val method = call.argument<String>("method")?.uppercase() ?: "GET"
        val headers = call.argument<Map<String, String>>("headers") ?: emptyMap()
        val body = call.argument<String>("body")
        val allowInsecure = call.argument<Boolean>("allowInsecure") ?: false
        val followRedirects = call.argument<Boolean>("followRedirects") ?: false
        val parsedUrl = runCatching { URL(url) }.getOrNull()
        val secureUrl = parsedUrl?.protocol == "https"
        val allowedHttpUrl = allowInsecure && parsedUrl?.protocol == "http"
        if (parsedUrl == null || (!secureUrl && !allowedHttpUrl) || method !in setOf("GET", "POST")) {
            result.error("INVALID_DIRECT_HTTP", "Direct requests require HTTP(S) GET/POST", null)
            return
        }
        scope.launch(Dispatchers.IO) {
            var connection: HttpURLConnection? = null
            try {
                val manager = appContext.getSystemService(Context.CONNECTIVITY_SERVICE) as ConnectivityManager
                val network = manager.allNetworks.firstOrNull { candidate ->
                    val caps = manager.getNetworkCapabilities(candidate)
                    caps != null &&
                        !caps.hasTransport(NetworkCapabilities.TRANSPORT_VPN) &&
                        (caps.hasTransport(NetworkCapabilities.TRANSPORT_WIFI) ||
                            caps.hasTransport(NetworkCapabilities.TRANSPORT_CELLULAR) ||
                            caps.hasTransport(NetworkCapabilities.TRANSPORT_ETHERNET))
                } ?: throw IllegalStateException("No underlying Wi-Fi/mobile network is available")
                val activeConnection = network.openConnection(URL(url)) as HttpURLConnection
                connection = activeConnection
                activeConnection.requestMethod = method
                activeConnection.connectTimeout = 15000
                activeConnection.readTimeout = 20000
                activeConnection.instanceFollowRedirects = followRedirects
                headers.forEach { (key, value) -> activeConnection.setRequestProperty(key, value) }
                if (body != null) {
                    activeConnection.doOutput = true
                    activeConnection.setRequestProperty("Content-Type", "application/json; charset=utf-8")
                    activeConnection.outputStream.use { it.write(body.toByteArray(Charsets.UTF_8)) }
                }
                val status = activeConnection.responseCode
                val finalProtocol = activeConnection.url.protocol
                if (finalProtocol != "https" && !(allowInsecure && finalProtocol == "http")) {
                    throw IllegalStateException("Direct request redirected to a disallowed URL")
                }
                val stream = if (status >= 400) activeConnection.errorStream else activeConnection.inputStream
                val responseText = stream?.bufferedReader(Charsets.UTF_8)?.use { it.readText() } ?: ""
                val responseHeaders = mutableMapOf<String, String>()
                activeConnection.getHeaderField("Content-Disposition")?.let {
                    responseHeaders["content-disposition"] = it
                }
                activeConnection.getHeaderField("subscription-userinfo")?.let {
                    responseHeaders["subscription-userinfo"] = it
                }
                result.success(
                    mapOf(
                        "statusCode" to status,
                        "body" to responseText,
                        "headers" to responseHeaders,
                    ),
                )
            } catch (error: Exception) {
                result.error("DIRECT_HTTP_FAILED", error.message ?: "Direct network request failed", null)
            } finally {
                connection?.disconnect()
            }
        }
    }

    private fun initialize(result: MethodChannel.Result) {
        NetworkObserver.start()
        scope.launch {
            runCatching { Core.load() }
                .onSuccess { result.success("") }
                .onFailure { error -> result.success(error.message.orEmpty()) }
        }
    }

    private fun attachSession(call: MethodCall, result: MethodChannel.Result) {
        dartSession = (call.arguments as? Number)?.toLong() ?: 0L
        result.success(null)
    }

    private fun closeDartSession() {
        val session = dartSession
        dartSession = 0L
        if (session != 0L) NativeCore.close(session)
    }
}
