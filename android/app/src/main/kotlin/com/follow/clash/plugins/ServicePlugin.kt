package com.follow.clash.plugins

import com.follow.clash.ServiceState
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
    internal lateinit var serviceChannel: ServiceChannel
        private set
    private lateinit var scope: CoroutineScope

    @Volatile
    private var dartSession = 0L

    override fun onAttachedToEngine(binding: FlutterPlugin.FlutterPluginBinding) {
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
