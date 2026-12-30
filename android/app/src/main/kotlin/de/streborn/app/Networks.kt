package de.streborn.app

import android.content.Context
import android.net.ConnectivityManager
import android.net.LinkProperties
import android.net.Network
import android.net.NetworkCapabilities
import android.net.NetworkRequest
import android.os.Build
import android.os.Handler
import android.os.Looper

/**
 * The networks the phone is on, for the app's Wi-Fi hint
 * (lib/src/platform/home_network.dart). Android calls when one comes or goes.
 * It needs no permission beyond ACCESS_NETWORK_STATE, because neither the name
 * of a Wi-Fi nor anything else about it is read.
 */
class Networks(context: Context, private val onChange: (List<Map<String, Any>>) -> Unit) {
    private class Known(var kind: String?, var link: String, var signIn: Boolean = false)

    private val manager = context.getSystemService(ConnectivityManager::class.java)
    private val main = Handler(Looper.getMainLooper())
    private val known = mutableMapOf<Network, Known>()
    private var callback: ConnectivityManager.NetworkCallback? = null
    private var defaultCallback: ConnectivityManager.NetworkCallback? = null

    /** Where the app's own traffic goes: mobile data until a new Wi-Fi is checked. */
    private var default: Network? = null
    private var last: List<Map<String, Any>>? = null

    /** The networks right now, and from here on every change. Null: unknown. */
    @Suppress("DEPRECATION")
    fun start(): List<Map<String, Any>>? {
        val manager = manager ?: return null
        if (callback == null) {
            // Any network, also one without internet, and VPNs.
            val request = NetworkRequest.Builder()
                .removeCapability(NetworkCapabilities.NET_CAPABILITY_NOT_VPN)
                .build()
            val cb = Watcher()
            try {
                manager.registerNetworkCallback(request, cb)
                callback = cb
                val dcb = DefaultWatcher()
                manager.registerDefaultNetworkCallback(dcb)
                defaultCallback = dcb
                default = manager.activeNetwork
                // Without any network there is never a call, and otherwise they
                // come one by one: start from what there is.
                known.clear()
                for (n in manager.allNetworks) {
                    val caps = manager.getNetworkCapabilities(n) ?: continue
                    if (!reported(caps)) continue
                    known[n] = Known(
                        kindOf(caps), manager.getLinkProperties(n)?.interfaceName ?: "", signIn(caps)
                    )
                }
            } catch (_: RuntimeException) {
                stop()
                return null
            }
        }
        return list().also { last = it }
    }

    fun stop() {
        val cb = callback ?: return
        callback = null
        val dcb = defaultCallback
        defaultCallback = null
        default = null
        known.clear()
        for (c in listOfNotNull(cb, dcb)) {
            try {
                manager?.unregisterNetworkCallback(c)
            } catch (_: RuntimeException) {
            }
        }
    }

    private fun list(): List<Map<String, Any>> = known.mapNotNull { (network, k) ->
        k.kind?.let {
            mapOf(
                "kind" to it, "interface" to k.link, "default" to (network == default),
                "signIn" to k.signIn
            )
        }
    }

    /** Android calls on a thread of its own; everything here is on the main one. */
    private fun change(from: ConnectivityManager.NetworkCallback, what: () -> Unit) {
        main.post {
            if (from !== callback && from !== defaultCallback) return@post
            what()
            val now = list()
            // Capabilities also change with every bar of the signal.
            if (now != last) {
                last = now
                onChange(now)
            }
        }
    }

    /**
     * Whether the callback also covers this network, so that its end is told.
     * Mobile ones may stay: they never count as a home network.
     */
    private fun reported(caps: NetworkCapabilities) =
        kindOf(caps) == "mobile" ||
            caps.hasCapability(NetworkCapabilities.NET_CAPABILITY_NOT_RESTRICTED) &&
            caps.hasCapability(NetworkCapabilities.NET_CAPABILITY_TRUSTED) &&
            !caps.hasCapability(LOCAL_NETWORK)

    /**
     * Android found a sign-in page on it. Deliberately not "no internet"
     * (NET_CAPABILITY_VALIDATED): speakers need none.
     */
    private fun signIn(caps: NetworkCapabilities) =
        caps.hasCapability(NetworkCapabilities.NET_CAPABILITY_CAPTIVE_PORTAL)

    /** A VPN also carries what it runs on, so it is asked for first. */
    private fun kindOf(caps: NetworkCapabilities): String? = when {
        caps.hasTransport(NetworkCapabilities.TRANSPORT_VPN) -> "vpn"
        caps.hasTransport(NetworkCapabilities.TRANSPORT_WIFI) -> "wifi"
        caps.hasTransport(NetworkCapabilities.TRANSPORT_ETHERNET) ||
            caps.hasTransport(NetworkCapabilities.TRANSPORT_BLUETOOTH) ||
            caps.hasTransport(TRANSPORT_USB) -> "wired"
        caps.hasTransport(NetworkCapabilities.TRANSPORT_CELLULAR) ||
            caps.hasTransport(TRANSPORT_SATELLITE) -> "mobile"
        // Links between gadgets, no home network: Wi-Fi Aware, LoWPAN, Thread.
        NOT_HOME.any { caps.hasTransport(it) } -> null
        else -> "other"
    }

    private inner class DefaultWatcher : ConnectivityManager.NetworkCallback() {
        override fun onAvailable(network: Network) = change(this) { default = network }

        override fun onLost(network: Network) = change(this) {
            if (default == network) default = null
        }
    }

    private inner class Watcher : ConnectivityManager.NetworkCallback() {
        /** Only from Android 8 on do the two calls below always follow this one. */
        override fun onAvailable(network: Network) {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) return
            change(this) {
                val caps = manager?.getNetworkCapabilities(network) ?: return@change
                known[network] = Known(
                    kindOf(caps), manager.getLinkProperties(network)?.interfaceName ?: "", signIn(caps)
                )
            }
        }

        override fun onCapabilitiesChanged(network: Network, caps: NetworkCapabilities) {
            change(this) {
                val k = known.getOrPut(network) { Known(null, "") }
                k.kind = kindOf(caps)
                k.signIn = signIn(caps)
            }
        }

        override fun onLinkPropertiesChanged(network: Network, link: LinkProperties) {
            change(this) {
                known.getOrPut(network) { Known(null, "") }.link = link.interfaceName ?: ""
            }
        }

        override fun onLost(network: Network) {
            change(this) { known.remove(network) }
        }
    }

    /** Constants of newer Android versions; an older one just answers no. */
    private companion object {
        const val TRANSPORT_USB = 8
        const val TRANSPORT_SATELLITE = 10
        const val LOCAL_NETWORK = 36
        val NOT_HOME = listOf(5, 6, 9)
    }
}
