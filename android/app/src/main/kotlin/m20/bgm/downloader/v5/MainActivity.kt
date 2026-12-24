package m20.bgm.downloader.v5

import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.net.ConnectivityManager
import android.net.Proxy
import android.os.Build
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    companion object {
        private const val SYSTEM_PROXY_CHANNEL = "m20.bgm.downloader.v5/system_proxy"
    }

    private var proxyChannel: MethodChannel? = null
    private var proxyChangeReceiver: BroadcastReceiver? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        val channel = MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            SYSTEM_PROXY_CHANNEL,
        )
        proxyChannel = channel
        channel.setMethodCallHandler { call, result ->
            when (call.method) {
                "getSystemProxy" -> result.success(readSystemProxy())
                else -> result.notImplemented()
            }
        }
        registerProxyChangeReceiver()
    }

    override fun onResume() {
        super.onResume()
        notifySystemProxyChanged()
    }

    override fun cleanUpFlutterEngine(flutterEngine: FlutterEngine) {
        unregisterProxyChangeReceiver()
        proxyChannel?.setMethodCallHandler(null)
        proxyChannel = null
        super.cleanUpFlutterEngine(flutterEngine)
    }

    override fun onDestroy() {
        unregisterProxyChangeReceiver()
        proxyChannel?.setMethodCallHandler(null)
        proxyChannel = null
        super.onDestroy()
    }

    private fun registerProxyChangeReceiver() {
        if (proxyChangeReceiver != null) {
            return
        }
        val receiver = object : BroadcastReceiver() {
            override fun onReceive(context: Context?, intent: Intent?) {
                if (intent?.action == Proxy.PROXY_CHANGE_ACTION) {
                    notifySystemProxyChanged()
                }
            }
        }
        val filter = IntentFilter(Proxy.PROXY_CHANGE_ACTION)
        try {
            // Protected system broadcasts do not require export flags on Android 14+.
            registerReceiver(receiver, filter)
        } catch (_: SecurityException) {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                registerReceiver(receiver, filter, Context.RECEIVER_NOT_EXPORTED)
            } else {
                return
            }
        }
        proxyChangeReceiver = receiver
    }

    private fun unregisterProxyChangeReceiver() {
        val receiver = proxyChangeReceiver ?: return
        proxyChangeReceiver = null
        try {
            unregisterReceiver(receiver)
        } catch (_: IllegalArgumentException) {
            // Receiver was already unregistered.
        }
    }

    private fun notifySystemProxyChanged() {
        val channel = proxyChannel ?: return
        val proxy = readSystemProxy()
        runOnUiThread {
            channel.invokeMethod("onSystemProxyChanged", proxy)
        }
    }

    private fun readSystemProxy(): Map<String, Any>? {
        try {
            val connectivityManager =
                getSystemService(Context.CONNECTIVITY_SERVICE) as? ConnectivityManager
            val proxyInfo = connectivityManager?.defaultProxy
            val host = proxyInfo?.host?.trim()
            val port = proxyInfo?.port ?: -1
            if (!host.isNullOrEmpty() && port > 0) {
                val exclusions = proxyInfo?.exclusionList
                    ?.map { it.trim() }
                    ?.filter { it.isNotEmpty() }
                    ?: emptyList()
                return mapOf(
                    "host" to host,
                    "port" to port,
                    "exclusionList" to exclusions,
                )
            }
        } catch (_: SecurityException) {
            // Fall through to JVM system properties when network state access is unavailable.
        }

        val httpHost = System.getProperty("http.proxyHost")?.trim()
        val useHttp = !httpHost.isNullOrEmpty()
        val host = if (useHttp) httpHost else System.getProperty("https.proxyHost")?.trim()
        val rawPort = if (useHttp) {
            System.getProperty("http.proxyPort")
        } else {
            System.getProperty("https.proxyPort")
        }
        val port = rawPort?.trim()?.toIntOrNull()
        if (!host.isNullOrEmpty() && port != null && port > 0) {
            val exclusions = System.getProperty("http.nonProxyHosts")
                ?.split('|', ',')
                ?.map { it.trim() }
                ?.filter { it.isNotEmpty() }
                ?: emptyList()
            return mapOf(
                "host" to host,
                "port" to port,
                "exclusionList" to exclusions,
            )
        }

        return null
    }
}
