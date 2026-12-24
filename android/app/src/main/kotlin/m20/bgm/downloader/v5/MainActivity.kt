package m20.bgm.downloader.v5

import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.net.ConnectivityManager
import android.net.Proxy
import android.net.Uri
import android.os.Build
import androidx.core.content.FileProvider
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File

class MainActivity : FlutterActivity() {
    companion object {
        private const val SYSTEM_PROXY_CHANNEL = "m20.bgm.downloader.v5/system_proxy"
        private const val EXTERNAL_URL_CHANNEL = "m20.bgm.downloader.v5/external_url"
        private const val SHARE_CHANNEL = "m20.bgm.downloader.v5/share"
    }

    private var proxyChannel: MethodChannel? = null
    private var externalUrlChannel: MethodChannel? = null
    private var shareChannel: MethodChannel? = null
    private var proxyChangeReceiver: BroadcastReceiver? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        val messenger = flutterEngine.dartExecutor.binaryMessenger

        val channel = MethodChannel(messenger, SYSTEM_PROXY_CHANNEL)
        proxyChannel = channel
        channel.setMethodCallHandler { call, result ->
            when (call.method) {
                "getSystemProxy" -> result.success(readSystemProxy())
                else -> result.notImplemented()
            }
        }

        val urlChannel = MethodChannel(messenger, EXTERNAL_URL_CHANNEL)
        externalUrlChannel = urlChannel
        urlChannel.setMethodCallHandler { call, result ->
            when (call.method) {
                "openExternalUrl" -> {
                    val rawUrl = call.argument<String>("url")
                    result.success(openExternalUrl(rawUrl))
                }
                else -> result.notImplemented()
            }
        }

        val shareMethodChannel = MethodChannel(messenger, SHARE_CHANNEL)
        shareChannel = shareMethodChannel
        shareMethodChannel.setMethodCallHandler { call, result ->
            when (call.method) {
                "shareText" -> {
                    val text = call.argument<String>("text")
                    val title = call.argument<String>("title")
                    result.success(shareText(text, title))
                }
                "shareFile" -> {
                    val path = call.argument<String>("path")
                    val mimeType = call.argument<String>("mimeType")
                    val title = call.argument<String>("title")
                    result.success(shareFile(path, mimeType, title))
                }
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
        externalUrlChannel?.setMethodCallHandler(null)
        externalUrlChannel = null
        shareChannel?.setMethodCallHandler(null)
        shareChannel = null
        super.cleanUpFlutterEngine(flutterEngine)
    }

    override fun onDestroy() {
        unregisterProxyChangeReceiver()
        proxyChannel?.setMethodCallHandler(null)
        proxyChannel = null
        externalUrlChannel?.setMethodCallHandler(null)
        externalUrlChannel = null
        shareChannel?.setMethodCallHandler(null)
        shareChannel = null
        super.onDestroy()
    }

    private fun shareText(text: String?, title: String?): Boolean {
        if (text.isNullOrEmpty()) {
            return false
        }
        return try {
            val sendIntent = Intent(Intent.ACTION_SEND).apply {
                type = "text/plain"
                putExtra(Intent.EXTRA_TEXT, text)
            }
            val chooser = Intent.createChooser(sendIntent, title).apply {
                addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
            }
            startActivity(chooser)
            true
        } catch (_: Exception) {
            false
        }
    }

    private fun shareFile(path: String?, mimeType: String?, title: String?): Boolean {
        val trimmedPath = path?.trim()
        if (trimmedPath.isNullOrEmpty()) {
            return false
        }
        val file = File(trimmedPath)
        if (!file.isFile) {
            return false
        }
        return try {
            val uri = FileProvider.getUriForFile(this, "$packageName.fileprovider", file)
            val sendIntent = Intent(Intent.ACTION_SEND).apply {
                type = if (mimeType.isNullOrBlank()) "text/plain" else mimeType
                putExtra(Intent.EXTRA_STREAM, uri)
                addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
            }
            val chooser = Intent.createChooser(sendIntent, title).apply {
                addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
            }
            startActivity(chooser)
            true
        } catch (_: Exception) {
            false
        }
    }

    private fun openExternalUrl(rawUrl: String?): Boolean {
        val trimmed = rawUrl?.trim()
        if (trimmed.isNullOrEmpty()) {
            return false
        }
        return try {
            val intent = Intent(Intent.ACTION_VIEW, Uri.parse(trimmed)).apply {
                addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
            }
            startActivity(intent)
            true
        } catch (_: Exception) {
            false
        }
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
