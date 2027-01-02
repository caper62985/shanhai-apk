package com.follow.clash.plugins

import android.content.Context
import android.net.ConnectivityManager
import android.net.Network
import android.net.NetworkCapabilities
import java.io.File
import java.net.HttpURLConnection
import java.net.URL
import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.atomic.AtomicLong
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch

internal class DirectDownloadManager(
    private val application: Context,
    private val scope: CoroutineScope,
) {
    private data class State(
        val destination: File,
        @Volatile var received: Long = 0,
        @Volatile var total: Long = -1,
        @Volatile var status: Int = RUNNING,
        @Volatile var reason: String? = null,
        @Volatile var cancelled: Boolean = false,
    )

    private val ids = AtomicLong(1)
    private val states = ConcurrentHashMap<Long, State>()

    fun enqueue(url: String, destination: File): Long {
        require(URL(url).protocol == "https") { "APK 下载必须使用 HTTPS" }
        val id = ids.getAndIncrement()
        val state = State(destination)
        states[id] = state
        scope.launch(Dispatchers.IO) { download(url, state) }
        return id
    }

    fun query(id: Long): Map<String, Any>? {
        val state = states[id] ?: return null
        return mapOf(
            "received" to state.received,
            "total" to state.total,
            "status" to state.status,
            "reason" to (state.reason ?: ""),
        )
    }

    fun cancel(id: Long) {
        states[id]?.let {
            it.cancelled = true
            it.destination.delete()
            it.status = FAILED
            it.reason = "下载已取消"
        }
    }

    fun clear() {
        states.values.forEach {
            it.cancelled = true
            it.destination.delete()
        }
        states.clear()
    }

    private fun download(url: String, state: State) {
        var connection: HttpURLConnection? = null
        try {
            val manager = application.getSystemService(Context.CONNECTIVITY_SERVICE) as ConnectivityManager
            val network: Network = manager.allNetworks.firstOrNull { candidate ->
                val caps = manager.getNetworkCapabilities(candidate)
                caps != null &&
                    !caps.hasTransport(NetworkCapabilities.TRANSPORT_VPN) &&
                    (caps.hasTransport(NetworkCapabilities.TRANSPORT_WIFI) ||
                        caps.hasTransport(NetworkCapabilities.TRANSPORT_CELLULAR) ||
                        caps.hasTransport(NetworkCapabilities.TRANSPORT_ETHERNET))
            } ?: throw IllegalStateException("没有可用的直连网络")
            val active = network.openConnection(URL(url)) as HttpURLConnection
            connection = active
            active.connectTimeout = 15000
            active.readTimeout = 30000
            active.instanceFollowRedirects = true
            active.setRequestProperty("User-Agent", "YUNJI-724120")
            val status = active.responseCode
            if (active.url.protocol != "https") {
                throw IllegalStateException("APK 下载重定向到了非 HTTPS 地址")
            }
            if (status !in 200..299) {
                throw IllegalStateException("服务器返回 HTTP $status")
            }
            state.total = active.contentLengthLong
            state.destination.parentFile?.mkdirs()
            state.destination.delete()
            active.inputStream.use { input ->
                state.destination.outputStream().buffered().use { output ->
                    val buffer = ByteArray(64 * 1024)
                    while (true) {
                        if (state.cancelled) throw InterruptedException("下载已取消")
                        val count = input.read(buffer)
                        if (count < 0) break
                        output.write(buffer, 0, count)
                        state.received += count
                    }
                }
            }
            if (!state.cancelled) state.status = SUCCESS
        } catch (error: Exception) {
            state.destination.delete()
            state.reason = error.message ?: error.javaClass.simpleName
            state.status = FAILED
        } finally {
            connection?.disconnect()
        }
    }

    companion object {
        private const val RUNNING = 1
        private const val SUCCESS = 8
        private const val FAILED = 16
    }
}
