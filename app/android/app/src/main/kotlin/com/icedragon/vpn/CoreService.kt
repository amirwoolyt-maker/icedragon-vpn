package com.icedragon.vpn

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.Context
import android.content.Intent
import android.content.pm.ApplicationInfo
import android.content.pm.PackageManager
import android.content.pm.ServiceInfo
import android.net.ConnectivityManager
import android.net.Network
import android.net.NetworkCapabilities
import android.net.NetworkRequest
import android.net.VpnService
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.os.ParcelFileDescriptor
import android.util.Log
import android.widget.Toast
import org.json.JSONObject
import java.io.File
import java.util.Locale
import java.util.concurrent.Executors
import java.util.concurrent.atomic.AtomicBoolean

/**
 * The Go core (core/mobile, built into libs/core.aar by gomobile) runs in
 * this process. While the UI is open it runs with the proxy off, so the
 * settings and the accounts work. Turned on (the app's button, the Quick
 * Settings tile), this service keeps the core running in the foreground.
 * In VPN mode it is also the phone's VPN: it runs hev-socks5-tunnel on the
 * VPN's TUN device (Tun2Socks), which sends every app's traffic to the core; the
 * app itself is left out of the VPN, so the core's own connections go straight
 * out. In proxy mode there is no VPN: only apps set up to use the local
 * proxy (127.0.0.1 and the proxy port) go through it. The notification's
 * Stop action turns it off.
 */
class CoreService : VpnService() {
    private val main = Handler(Looper.getMainLooper())

    /** The country the notification shows; "" for "Connecting…", NO_NETWORK for none. */
    private var shownCountry: String? = null

    /** The local proxy the notification names (proxy mode); "" for none. */
    private var shownProxy = ""

    /** The speed the notification shows (the user's choice); "" for none. */
    private var shownSpeed = ""

    /** Android reported that no network is connected (no Wi-Fi, no mobile data). */
    @Volatile
    private var offline = false

    /** onDestroy ran: a network callback still in flight must not post again. */
    @Volatile
    private var destroyed = false

    /**
     * Keeps the notification on the country the traffic leaves from, and
     * the routing region's apps among the bypassed ones (checkSuggested).
     */
    private val watchCountry = object : Runnable {
        override fun run() {
            if (destroyed) return
            // Turned off: the notification goes with the service. Posting it
            // now, between Android removing it and onDestroy, would leave it
            // behind with no service.
            if (!on) return
            if (isDnsOnly) return
            if (!mobile.Mobile.running()) {
                Log.e(TAG, "the core stopped; turning the VPN off")
                turnOff(this@CoreService)
                return
            }
            // The core finished its attempts: the VPN and its notification go too.
            if (!mobile.Mobile.isOn()) {
                Log.w(TAG, "the connect was given up; turning the VPN off")
                turnOff(this@CoreService)
                return
            }
            // It could not start: without it the VPN would hold the phone's
            // traffic and carry none of it.
            if (Tun2Socks.ended()) {
                Log.e(TAG, "the VPN's tunnel ended; turning the VPN off")
                turnOff(this@CoreService)
                return
            }
            val isTgProxy = runCatching { mobile.Mobile.engineMode() == "tg_proxy" }.getOrDefault(false)
            val code = when {
                offline -> NO_NETWORK
                isTgProxy && mobile.Mobile.running() -> TG_PROXY
                mobile.Mobile.connectPending() -> ""
                mobile.Mobile.running() -> mobile.Mobile.exitCountry()
                else -> ""
            }
            connected = on && (code.length == 2 || code == TG_PROXY)
            exitCountryCode = if (code.length == 2) code else ""
            ConnectWidget.updateAll(this@CoreService)
            // Proxy mode names the address apps connect to; the VPN needs none.
            val proxy = if (usesVpn(this@CoreService) || !mobile.Mobile.running()) "" else mobile.Mobile.proxyAddress()
            val speed = if (showSpeed(this@CoreService) && !offline && mobile.Mobile.running()) speedText(mobile.Mobile.speed()) else ""
            if (code != shownCountry || proxy != shownProxy || speed != shownSpeed) {
                shownCountry = code
                shownProxy = proxy
                shownSpeed = speed
                getSystemService(NotificationManager::class.java).notify(NOTIFICATION_ID, notification(code))
            }
            if (on && usesVpn(this@CoreService) && appMode(this@CoreService) == MODE_EXCLUDE) {
                checkSuggested()
            }
            // The speed changes all the time: shown, it is read more often.
            main.postDelayed(this, if (showSpeed(this@CoreService)) SPEED_POLL_MS else COUNTRY_POLL_MS)
        }
    }

    private var networkCallback: ConnectivityManager.NetworkCallback? = null

    /**
     * Tells the core about the phone's network (apps may not read the route
     * table): lost, and back or another one, so the core reconnects to
     * Mozilla at once, and the app and the notification say at once when
     * there is none. The VPN follows it as its underlying network.
     *
     * The network watched is the best one that is not a VPN. This app's own
     * default network is no good for that on Android 12 and later: it can be
     * this VPN, whatever the app list says, and then a switch from Wi-Fi to
     * mobile data reached no one, the VPN stayed on the Wi-Fi that was gone,
     * and apps said "Waiting for network".
     */
    private fun watchNetwork() {
        if (networkCallback != null) return
        val callback = object : ConnectivityManager.NetworkCallback() {
            private var current: Network? = null
            private var lost = false

            override fun onAvailable(network: Network) {
                // This VPN's own network is no underlying one.
                val caps = getSystemService(ConnectivityManager::class.java).getNetworkCapabilities(network)
                if (caps?.hasTransport(NetworkCapabilities.TRANSPORT_VPN) == true) return
                // A "no network" report from an earlier run of the VPN is
                // taken back too, or the core would wait for a network.
                val changed = (current != null && current != network) || (current == null && lost) || reportedDown
                current = network
                lost = false
                setUnderlyingNetworks(arrayOf(network))
                if (changed) {
                    runCatching { mobile.Mobile.networkChanged(true) }
                    reportedDown = false
                }
                if (offline) {
                    offline = false
                    refreshNotification()
                }
            }

            override fun onLost(network: Network) {
                if (network != current) return // another one took over already
                current = null
                lost = true
                setUnderlyingNetworks(null)
                runCatching { mobile.Mobile.networkChanged(false) }
                reportedDown = true
                offline = true
                refreshNotification()
            }
        }
        try {
            val connectivity = getSystemService(ConnectivityManager::class.java)
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
                val request = NetworkRequest.Builder()
                    .addCapability(NetworkCapabilities.NET_CAPABILITY_INTERNET)
                    .addCapability(NetworkCapabilities.NET_CAPABILITY_NOT_VPN)
                    .build()
                connectivity.registerBestMatchingNetworkCallback(request, callback, main)
            } else {
                connectivity.registerDefaultNetworkCallback(callback)
            }
            networkCallback = callback
            // With no network at all the callback reports nothing: say so now.
            if (!hasNetwork(connectivity)) {
                runCatching { mobile.Mobile.networkChanged(false) }
                reportedDown = true
                offline = true
                refreshNotification()
            }
        } catch (e: Exception) {
            Log.w(TAG, "watching the network failed", e)
        }
    }

    /** Whether a network other than a VPN can reach the internet. */
    @Suppress("DEPRECATION") // allNetworks: the one way to list them all
    private fun hasNetwork(connectivity: ConnectivityManager): Boolean =
        connectivity.allNetworks.any { network ->
            val caps = connectivity.getNetworkCapabilities(network)
            caps != null &&
                caps.hasCapability(NetworkCapabilities.NET_CAPABILITY_INTERNET) &&
                !caps.hasTransport(NetworkCapabilities.TRANSPORT_VPN)
        }

    /** Shows the network state in the notification now, not at the next poll. */
    private fun refreshNotification() {
        if (destroyed) return
        main.removeCallbacks(watchCountry)
        main.post(watchCountry)
    }

    private fun stopWatchingNetwork() {
        val callback = networkCallback ?: return
        networkCallback = null
        try {
            getSystemService(ConnectivityManager::class.java).unregisterNetworkCallback(callback)
        } catch (e: Exception) {
            // Not registered.
        }
    }

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        if (intent?.action == ACTION_STOP) {
            turnOff(this)
            return START_NOT_STICKY
        }
        if (intent?.action == ACTION_RETRY) {
            if (on) {
                connected = false
                exitCountryCode = ""
                shownCountry = ""
                getSystemService(NotificationManager::class.java).notify(NOTIFICATION_ID, notification(""))
                ConnectWidget.updateAll(this)
                worker.execute {
                    try {
                        if (mobile.Mobile.running()) {
                            mobile.Mobile.reconnect()
                        }
                    } catch (e: Throwable) {
                        Log.w(TAG, "notification reconnect failed", e)
                    }
                    main.post { refreshNotification() }
                }
            }
            return START_STICKY
        }
        if (intent?.action == ACTION_RECONNECT) {
            // New settings: the apps left out of the VPN, or the mode.
            if (on) {
                if (isDnsOnly || usesVpn(this)) {
                    if (!startTunnel()) turnOff(this)
                } else {
                    stopTunnel()
                }
            }
            return START_STICKY
        }
        val prefs = getSharedPreferences(PREFS, MODE_PRIVATE)
        val dnsOnly = if (intent != null && intent.hasExtra("dns_only")) {
            intent.getBooleanExtra("dns_only", false)
        } else {
            prefs.getBoolean("last_dns_only", isDnsOnly)
        }
        isDnsOnly = dnsOnly
        prefs.edit().putBoolean("last_dns_only", dnsOnly).apply()
        startInForeground()

        if (dnsOnly) {
            if (!startTunnel()) {
                turnOff(this)
                return START_NOT_STICKY
            }
            on = true
            offline = reportedDown
            QuickTile.refresh(this)
            ConnectWidget.updateAll(this)
            watchNetwork()
            return START_STICKY
        }

        // Started by turnOn, or again by the system after it ended the
        // process: either way the VPN is on.
        startCore(this, on = true)
        // On already after the button (Connect, which a SetOn would cancel);
        // this turns it on after the system restarted the service.
        if (!mobile.Mobile.isOn()) {
            if (intent == null) {
                mobile.Mobile.setOn(true)
            } else {
                turnOff(this)
                return START_NOT_STICKY
            }
        }
        if (usesVpn(this) && !startTunnel()) {
            turnOff(this)
            return START_NOT_STICKY
        }
        on = true
        offline = reportedDown
        QuickTile.refresh(this)
        ConnectWidget.updateAll(this)
        main.removeCallbacks(watchCountry)
        main.post(watchCountry)
        watchNetwork()
        return START_STICKY
    }

    /** Another VPN took over, or the user ended this one in the settings. */
    override fun onRevoke() {
        turnOff(this)
    }

    override fun onDestroy() {
        destroyed = true
        main.removeCallbacks(watchCountry)
        // A notification posted at the last moment goes too.
        getSystemService(NotificationManager::class.java).cancel(NOTIFICATION_ID)
        stopWatchingNetwork()
        stopTunnel()
        on = false
        isDnsOnly = false
        connected = false
        exitCountryCode = ""
        setDnsSettingsActive(this, false)
        QuickTile.refresh(this)
        ConnectWidget.updateAll(this)
        super.onDestroy()
    }

    /** Sets up the VPN interface and runs the tunnel to the core on its device. */
    private fun startTunnel(): Boolean {
        if (prepare(this) != null) {
            // No permission (revoked since): the app asks again.
            Log.w(TAG, "the VPN has no permission")
            return false
        }
        return try {
            if (isDnsOnly) {
                val dnsServers = getDnsServers(this)
                val builder = Builder()
                    .setSession(getString(R.string.quick_tile_dns))
                    .setMtu(MTU)
                    .addAddress("172.19.0.1", 30)
                if (dnsServers.any { it.contains(":") }) {
                    builder.addAddress("fdfe:dcba:9876::1", 126)
                }
                for (dns in dnsServers) {
                    try {
                        builder.addDnsServer(dns)
                    } catch (e: Exception) {
                        Log.w(TAG, "failed to add DNS server: $dns", e)
                    }
                }
                // NOTE: Tun2Socks is stopped in DNS-only mode so nothing reads
                // packets from this TUN fd. Do NOT add routes for the real DNS
                // server IPs here (that would blackhole all DNS queries into an
                // unread TUN). Keep a non-conflicting dummy /32 route so Android
                // accepts establish() while real DNS traffic flows over the
                // underlying network to the configured dnsServers.
                builder.addRoute("172.19.0.2", 32)
                runCatching { builder.addDisallowedApplication(packageName) }
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) builder.setMetered(false)

                Tun2Socks.stop()
                try {
                    vpnInterface?.close()
                } catch (ignored: Throwable) {}
                vpnInterface = null
                val tun = builder.establish() ?: return false
                vpnInterface = tun
                tunnelUpAt = System.currentTimeMillis()
                true
            } else {
                // tun.mtu when the user set one, else the app's own.
                val mtu = mobile.Mobile.tunMTU().takeIf { it > 0 } ?: MTU
                val config = mobile.Mobile.tunConfig(mtu)
                val builder = Builder()
                    .setSession(getString(R.string.app_name))
                    .setMtu(mtu)
                    .addAddress("172.19.0.1", 30)
                    .addDnsServer("172.19.0.2")
                    .addRoute("0.0.0.0", 0)
                    .addAddress("fdfe:dcba:9876::1", 126)
                    .addRoute("::", 0)
                applyApps(builder)
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) builder.setMetered(false)

                Tun2Socks.stop()
                try {
                    vpnInterface?.close()
                } catch (ignored: Throwable) {}
                vpnInterface = null
                val tun = builder.establish() ?: return false
                vpnInterface = tun
                if (!Tun2Socks.start(config, tun)) {
                    Log.e(TAG, "the VPN's tunnel did not start")
                    return false
                }
                tunnelUpAt = System.currentTimeMillis()
                true
            }
        } catch (e: Throwable) { // An Error too: the native library may not load.
            Log.e(TAG, "the VPN did not start", e)
            Toast.makeText(this, e.message ?: e.toString(), Toast.LENGTH_LONG).show()
            false
        }
    }

    /**
     * Which apps use the VPN (Routing in the settings): only the chosen
     * ones (Proxy selected apps), or all but this app and the chosen ones
     * (Bypass selected apps). Apps no longer installed are skipped.
     */
    private fun applyApps(builder: Builder) {
        fun each(packages: Set<String>, add: (String) -> Unit) {
            for (pkg in packages) {
                try {
                    add(pkg)
                } catch (e: PackageManager.NameNotFoundException) {
                    // Uninstalled since.
                }
            }
        }
        // Only the chosen apps that are still installed: with none, the
        // allow list would be empty, and Android would send every app, this
        // one included, into the VPN (a loop). Then it is as if none were
        // chosen. The Builder keeps what was added, so the count decides.
        if (appMode(this) == MODE_INCLUDE) {
            var added = 0
            each(appSet(this, ONLY) - packageName) {
                builder.addAllowedApplication(it)
                added++
            }
            if (added > 0) return
        }
        builder.addDisallowedApplication(packageName)
        each(appSet(this, BYPASS) - packageName) { builder.addDisallowedApplication(it) }
    }

    /** When the VPN interface last came up. */
    @Volatile
    private var tunnelUpAt = 0L

    /** A look at the region's apps runs in the background (checkSuggested). */
    private val suggesting = AtomicBoolean(false)

    /**
     * Keeps the region's apps up to date (suggest), off the UI's thread and
     * never while the VPN connects. The first time, before the user chose
     * any app, as soon as the region's list is there, and the VPN takes
     * them at once; after that every 3 days, once the VPN has run a while,
     * and the next connect takes the change: the running VPN is not cut.
     */
    private fun checkSuggested() {
        val first = !hasAppChoice(this)
        if (!first && (!suggestDue(this) || System.currentTimeMillis() - tunnelUpAt < SUGGEST_SETTLE_MS)) return
        if (!suggesting.compareAndSet(false, true)) return
        worker.execute {
            try {
                if (suggest(this) && first) {
                    main.post { if (!destroyed && on && !isDnsOnly && !startTunnel()) turnOff(this) }
                }
            } finally {
                suggesting.set(false)
            }
        }
    }

    private fun startInForeground() {
        val manager = getSystemService(NotificationManager::class.java)
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            // No badge on the app icon: the notification is a state, not a
            // message (Samsung showed a "1"). A channel's badge setting is
            // fixed once created, so the old channel gives way to a new one.
            manager.deleteNotificationChannel(OLD_CHANNEL)
            manager.createNotificationChannel(
                NotificationChannel(CHANNEL, getString(R.string.notification_channel), NotificationManager.IMPORTANCE_LOW)
                    .apply { setShowBadge(false) },
            )
        }
        shownCountry = ""
        shownProxy = ""
        shownSpeed = ""
        val notification = notification("")
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.UPSIDE_DOWN_CAKE) {
            startForeground(NOTIFICATION_ID, notification, ServiceInfo.FOREGROUND_SERVICE_TYPE_SPECIAL_USE)
        } else {
            startForeground(NOTIFICATION_ID, notification)
        }
    }

    /**
     * The VPN's notification: the flag and name (in the phone's language) of
     * the country [code] the traffic leaves from, or "Connecting…" while it
     * is unknown; a Stop action.
     */
    private fun notification(code: String): Notification {
        val open = PendingIntent.getActivity(
            this, 0, Intent(this, MainActivity::class.java).addFlags(Intent.FLAG_ACTIVITY_SINGLE_TOP),
            PendingIntent.FLAG_IMMUTABLE,
        )
        val stop = PendingIntent.getService(
            this, 1, Intent(this, CoreService::class.java).setAction(ACTION_STOP),
            PendingIntent.FLAG_IMMUTABLE,
        )

        if (isDnsOnly) {
            val title = getString(R.string.quick_tile_dns)
            val dnsName = getDnsName(this)
            val text = "$title ($dnsName)"
            val builder = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                Notification.Builder(this, CHANNEL)
            } else {
                @Suppress("DEPRECATION")
                Notification.Builder(this)
            }
            return builder
                .setSmallIcon(R.drawable.ic_stat_logo)
                .setContentTitle(title)
                .setContentText(text)
                .setStyle(Notification.BigTextStyle().bigText(text))
                .setContentIntent(open)
                .setOngoing(true)
                .setOnlyAlertOnce(true)
                .addAction(Notification.Action.Builder(null, getString(R.string.notification_stop), stop).build())
                .build()
        }

        val state = when {
            code == NO_NETWORK -> getString(R.string.notification_no_network)
            code == TG_PROXY -> "Telegram Proxy · ${getString(R.string.widget_status_connected)}"
            code.length == 2 -> "${flag(code)}  ${Locale.Builder().setRegion(code).build().displayCountry}"
            else -> getString(R.string.notification_connecting)
        }
        // The speed beside the place, on the line shown when collapsed; the
        // proxy address (proxy mode) also while connecting, so the user sees
        // it is the proxy, not the VPN.
        val first = if (shownSpeed.isEmpty()) state else "$state  ·  $shownSpeed"
        val text = if (shownProxy.isEmpty()) first else "$first\n${getString(R.string.notification_proxy, shownProxy)}"
        val retry = PendingIntent.getService(
            this, 2, Intent(this, CoreService::class.java).setAction(ACTION_RETRY),
            PendingIntent.FLAG_IMMUTABLE,
        )
        val builder = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            Notification.Builder(this, CHANNEL)
        } else {
            @Suppress("DEPRECATION")
            Notification.Builder(this)
        }
        return builder
            .setSmallIcon(R.drawable.ic_stat_logo)
            .setContentTitle(getString(R.string.app_name))
            .setContentText(text)
            .setStyle(Notification.BigTextStyle().bigText(text))
            .setContentIntent(open)
            .setOngoing(true)
            .setOnlyAlertOnce(true)
            .addAction(Notification.Action.Builder(null, getString(R.string.notification_reconnect), retry).build())
            .addAction(Notification.Action.Builder(null, getString(R.string.notification_stop), stop).build())
            .build()
    }

    companion object {
        const val ACTION_STOP = "com.icedragon.vpn.STOP"
        private const val ACTION_RETRY = "com.icedragon.vpn.RETRY"
        private const val ACTION_RECONNECT = "com.icedragon.vpn.RECONNECT"
        private const val PREFS = "vpn"
        private const val MODE = "app_mode"
        const val MODE_EXCLUDE = "exclude"
        const val MODE_INCLUDE = "include"

        private const val CONNECTION = "connection_mode"

        /** The whole phone goes through the VPN. */
        const val MODE_VPN = "vpn"

        /** No VPN: only apps set up to use the local proxy. */
        const val MODE_PROXY = "proxy"

        private const val NO_NETWORK = "-"
        private const val TG_PROXY = "tg_proxy"

        private const val SHOW_SPEED = "show_speed"

        /** Whether the notification shows the speed (off unless chosen). */
        fun showSpeed(context: Context) = prefs(context).getBoolean(SHOW_SPEED, false)

        fun setShowSpeed(context: Context, on: Boolean) {
            prefs(context).edit().putBoolean(SHOW_SPEED, on).apply()
        }

        /** "↓ 1.2 MB/s  ↑ 35 KB/s" from the core's "down,up" in bytes per second. */
        fun speedText(downUp: String): String {
            val parts = downUp.split(",")
            val down = parts.getOrNull(0)?.toLongOrNull() ?: 0
            val up = parts.getOrNull(1)?.toLongOrNull() ?: 0
            return "↓ ${rate(down)}  ↑ ${rate(up)}"
        }

        private fun rate(bytes: Long): String = when {
            bytes >= 1024 * 1024 -> String.format(Locale.US, "%.1f MB/s", bytes / 1048576.0)
            bytes >= 1024 -> "${bytes / 1024} KB/s"
            else -> "$bytes B/s"
        }

        fun connectionMode(context: Context): String =
            prefs(context).getString(CONNECTION, MODE_VPN) ?: MODE_VPN

        fun usesVpn(context: Context): Boolean {
            if (connectionMode(context) == MODE_PROXY) return false
            val isTgProxyOnly = runCatching {
                mobile.Mobile.engineMode() == "tg_proxy"
            }.getOrDefault(false)
            return !isTgProxyOnly
        }

        /** Keeps the mode; a running service switches to it at once. */
        fun setConnectionMode(context: Context, mode: String) {
            prefs(context).edit().putString(CONNECTION, if (mode == MODE_PROXY) MODE_PROXY else MODE_VPN).apply()
            reconnect(context)
        }

        /** Apps left out of the VPN, by the user. */
        const val BYPASS = "bypass_apps"

        /** In MODE_INCLUDE, the only apps that use the VPN. */
        const val ONLY = "only_apps"

        /** The routing region's apps the user unchecked: never added again by themselves. */
        const val DECLINED = "declined_apps"

        /** When suggest last looked at the installed apps. */
        private const val SUGGESTED_AT = "suggested_at"

        /** How often suggest looks for newly installed apps of the region's list. */
        private const val SUGGEST_EVERY_MS = 3L * 24 * 60 * 60 * 1000

        /** How long the VPN runs before a later look (checkSuggested). */
        private const val SUGGEST_SETTLE_MS = 2L * 60 * 1000

        /** Where the looks at the installed apps run. */
        private val worker = Executors.newSingleThreadExecutor()

        /** The user has a choice of bypassed apps (or the first look made one). */
        fun hasAppChoice(context: Context) = prefs(context).contains(BYPASS)

        /** suggest would look now. */
        fun suggestDue(context: Context) =
            System.currentTimeMillis() - prefs(context).getLong(SUGGESTED_AT, 0) >= SUGGEST_EVERY_MS

        private fun prefs(context: Context) = context.getSharedPreferences(PREFS, Context.MODE_PRIVATE)

        private const val PRO_ACTIVE = "pro_active"
        private const val PRO_EXPIRES_AT = "pro_expires_at"
        private const val PRO_LIFETIME = "pro_lifetime"
        private const val PRO_LAST_KNOWN_TIME = "pro_last_known_server_time"

        fun isProActive(context: Context): Boolean {
            val p = prefs(context)
            if (!p.getBoolean(PRO_ACTIVE, false)) return false
            if (p.getBoolean(PRO_LIFETIME, false)) return true
            val expiresAt = p.getString(PRO_EXPIRES_AT, null) ?: return false
            return try {
                val exp = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                    java.time.Instant.parse(expiresAt).toEpochMilli()
                } else {
                    java.text.SimpleDateFormat("yyyy-MM-dd'T'HH:mm:ss", Locale.US).apply {
                        timeZone = java.util.TimeZone.getTimeZone("UTC")
                    }.parse(expiresAt.replace("Z", "+0000"))?.time ?: 0L
                }
                val lastKnownTime = p.getLong(PRO_LAST_KNOWN_TIME, 0L)
                val now = maxOf(System.currentTimeMillis(), lastKnownTime)
                now < exp
            } catch (e: Throwable) {
                false
            }
        }

        fun setProActive(context: Context, active: Boolean, expiresAt: String? = null, isLifetime: Boolean = false, lastKnownServerTimeMillis: Long = 0L) {
            val edit = prefs(context).edit()
                .putBoolean(PRO_ACTIVE, active)
                .putString(PRO_EXPIRES_AT, expiresAt)
                .putBoolean(PRO_LIFETIME, isLifetime)
            if (lastKnownServerTimeMillis > 0L) {
                val currentLast = prefs(context).getLong(PRO_LAST_KNOWN_TIME, 0L)
                if (lastKnownServerTimeMillis > currentLast) {
                    edit.putLong(PRO_LAST_KNOWN_TIME, lastKnownServerTimeMillis)
                }
            }
            edit.apply()
            QuickTile.refresh(context)
        }

        fun appMode(context: Context): String = prefs(context).getString(MODE, MODE_EXCLUDE) ?: MODE_EXCLUDE

        fun appSet(context: Context, key: String): Set<String> = prefs(context).getStringSet(key, emptySet()) ?: emptySet()

        /** Keeps the app choice: the mode and the sets. */
        fun setAppRouting(context: Context, mode: String, sets: Map<String, Set<String>>) {
            val edit = prefs(context).edit().putString(MODE, mode)
            for ((key, packages) in sets) edit.putStringSet(key, packages)
            edit.apply()
        }

        /**
         * Keeps the routing region's suggested apps (core/routing) among the
         * bypassed ones: those installed are added, unless the user
         * unchecked them (DECLINED), and those no longer installed leave the
         * list. It looks at most every 3 days, unless [force] (the routing
         * page opens). Reports whether the bypassed apps changed.
         */
        fun suggest(context: Context, force: Boolean = false): Boolean {
            val p = prefs(context)
            val now = System.currentTimeMillis()
            if (!force && now - p.getLong(SUGGESTED_AT, 0) < SUGGEST_EVERY_MS) return false
            val region = regionAppList().toSet()
            // The list comes with the core: look again once it is there.
            if (region.isEmpty()) return false
            val installed = installedPackages(context)
            val before = appSet(context, BYPASS)
            var declined = appSet(context, DECLINED)
            if (!p.contains(SUGGESTED_AT) && p.contains(BYPASS)) {
                // From a version that suggested the whole list once: what
                // the user unchecked then stays out.
                declined = declined + (region intersect installed) - before
            }
            val after = before - (region - installed) + ((region intersect installed) - declined)
            p.edit()
                .putStringSet(BYPASS, after)
                .putStringSet(DECLINED, declined)
                .putLong(SUGGESTED_AT, now)
                .apply()
            return after != before
        }

        /** The packages installed on the phone. */
        private fun installedPackages(context: Context): Set<String> {
            @Suppress("DEPRECATION")
            return context.packageManager.getInstalledApplications(0).map { it.packageName }.toSet()
        }

        /** The routing region's suggested apps (core/routing). */
        fun regionAppList(): List<String> =
            if (coreRunning()) runCatching { mobile.Mobile.directApps().lines().filter { it.isNotBlank() } }.getOrDefault(emptyList()) else emptyList()

        /** Sets the VPN interface up again, if on, with the current settings. */
        fun reconnect(context: Context) {
            if (!on) return
            runCatching {
                context.startService(Intent(context, CoreService::class.java).setAction(ACTION_RECONNECT))
            }.onFailure {
                Log.w(TAG, "reconnecting service failed", it)
            }
        }
        private const val CHANNEL = "status"
        private const val OLD_CHANNEL = "core"
        private const val NOTIFICATION_ID = 1
        private const val TAG = "CoreService"

        private const val COUNTRY_POLL_MS = 3000L
        private const val SPEED_POLL_MS = 2000L

        /** A country's flag emoji: its code in regional indicator letters. */
        fun flag(code: String): String =
            code.uppercase().filter { it in 'A'..'Z' }
                .map { String(Character.toChars(0x1F1E6 + (it - 'A'))) }
                .joinToString("")

        /** The VPN interface's MTU, which the tunnel gets too. */
        private const val MTU = 1500

        /** The core was last told that no network is connected. */
        @Volatile
        private var reportedDown = false

        /** The VPN is on: the service runs. */
        @Volatile
        var on = false
            private set

        @Volatile
        var isDnsOnly = false
            private set

        @Volatile
        private var vpnInterface: ParcelFileDescriptor? = null

        private val DOH_ENDPOINT_IP_FALLBACKS = mapOf(
            "cloudflare-dns.com" to listOf("1.1.1.1", "1.0.0.1"),
            "1.1.1.1" to listOf("1.1.1.1", "1.0.0.1"),
            "1.0.0.1" to listOf("1.0.0.1", "1.1.1.1"),
            "dns.google" to listOf("8.8.8.8", "8.8.4.4"),
            "8.8.8.8" to listOf("8.8.8.8", "8.8.4.4"),
            "dns.quad9.net" to listOf("9.9.9.9", "149.112.112.112"),
            "9.9.9.9" to listOf("9.9.9.9", "149.112.112.112"),
            "doh.opendns.com" to listOf("208.67.222.222", "208.67.220.220"),
            "doh.cleanbrowsing.org" to listOf("185.228.168.168", "185.228.169.168"),
            "dns.adguard-dns.com" to listOf("94.140.14.14", "94.140.15.15"),
            "family.adguard-dns.com" to listOf("94.140.14.15", "94.140.15.16"),
            "dns.nextdns.io" to listOf("45.90.28.167", "45.90.30.167"),
            "freedns.controld.com" to listOf("76.76.2.0", "76.76.10.0"),
            "anycast.uncensoreddns.org" to listOf("91.239.100.100", "89.233.43.71"),
            "dns.comss.one" to listOf("195.133.25.16", "92.223.109.31"),
            "free.shecan.ir" to listOf("178.22.122.100", "185.51.200.2"),
        )

        private fun isLiteralIp(s: String): Boolean {
            if (s.matches(Regex("""^\d{1,3}\.\d{1,3}\.\d{1,3}\.\d{1,3}$"""))) return true
            if (s.contains(":") && !s.contains("://")) {
                return runCatching { java.net.InetAddress.getByName(s) }.isSuccess
            }
            return false
        }

        private fun extractIpsFromServerEntry(raw: String): List<String> {
            val s = raw.trim()
            if (s.isEmpty()) return emptyList()
            if (isLiteralIp(s)) return listOf(s)
            val cleaned = s.removePrefix("udp://").removePrefix("tcp://")
            if (!cleaned.contains("://") && isLiteralIp(cleaned.substringBefore(":"))) {
                return listOf(cleaned.substringBefore(":"))
            }
            if (s.startsWith("https://") || s.startsWith("tls://")) {
                val host = runCatching { java.net.URI(s).host ?: "" }.getOrDefault("").lowercase()
                if (host.isNotEmpty()) {
                    DOH_ENDPOINT_IP_FALLBACKS[host]?.let { return it }
                    if (isLiteralIp(host)) return listOf(host)
                }
            }
            return emptyList()
        }

        fun getDnsServers(context: Context): List<String> {
            try {
                val file = File(dataDir(context), "app-settings.json")
                if (file.exists()) {
                    val json = JSONObject(file.readText())
                    val list = linkedSetOf<String>()
                    val serversJson = json.optJSONArray("home_dns_servers")
                    if (serversJson != null) {
                        for (i in 0 until serversJson.length()) {
                            list.addAll(extractIpsFromServerEntry(serversJson.optString(i)))
                        }
                    }
                    val fallbackJson = json.optJSONArray("home_dns_fallback_ips")
                    if (fallbackJson != null) {
                        for (i in 0 until fallbackJson.length()) {
                            val ip = fallbackJson.optString(i).trim()
                            if (isLiteralIp(ip)) list.add(ip)
                        }
                    }
                    if (list.isNotEmpty()) return list.toList()
                }
            } catch (ignored: Throwable) {}
            return listOf("1.1.1.1", "1.0.0.1")
        }

        fun getDnsName(context: Context): String {
            try {
                val file = File(dataDir(context), "app-settings.json")
                if (file.exists()) {
                    val json = JSONObject(file.readText())
                    val name = json.optString("home_dns_name")
                    if (name.isNotBlank()) return name
                }
            } catch (ignored: Throwable) {}
            return "Cloudflare"
        }

        private fun setDnsSettingsActive(context: Context, active: Boolean) {
            try {
                val file = File(dataDir(context), "app-settings.json")
                val json = if (file.exists()) JSONObject(file.readText()) else JSONObject()
                if (active) {
                    json.put("home_connection_mode", "dns")
                    json.put("home_dns_enabled", true)
                } else {
                    json.put("home_dns_enabled", false)
                }
                file.writeText(json.toString(2))
            } catch (ignored: Throwable) {}
        }

        private fun setVpnSettingsActive(context: Context) {
            try {
                val file = File(dataDir(context), "app-settings.json")
                val json = if (file.exists()) JSONObject(file.readText()) else JSONObject()
                json.put("home_connection_mode", "vpn")
                file.writeText(json.toString(2))
            } catch (ignored: Throwable) {}
        }

        /**
         * On and through: the exit country is known (the notification shows
         * it). On but not [connected] is "Connecting…", for the widget.
         */
        @Volatile
        var connected = false
            private set

        /** Two-letter exit country code while [connected], or "" otherwise. */
        @Volatile
        var exitCountryCode = ""
            private set

        /** The core's data folder: accounts, settings, logs, the local token. */
        fun dataDir(context: Context): File = File(context.filesDir, "core")

        /**
         * Turns the proxy on, and in VPN mode the VPN. For the VPN the user
         * must have given the permission ([VpnService.prepare] returns
         * null). It throws when Android does
         * not let the service start now (from the background on Android 12
         * and later).
         */
        fun turnOn(context: Context, dnsOnly: Boolean = false) {
            val wasOn = on
            val prevDnsOnly = isDnsOnly

            val intent = Intent(context, CoreService::class.java).apply {
                putExtra("dns_only", dnsOnly)
            }
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                context.startForegroundService(intent)
            } else {
                context.startService(intent)
            }

            if (wasOn && prevDnsOnly != dnsOnly) {
                stopTunnel()
                if (prevDnsOnly) {
                    setDnsSettingsActive(context, false)
                } else if (coreRunning()) {
                    runCatching { mobile.Mobile.setOn(false) }
                }
            }

            isDnsOnly = dnsOnly
            if (dnsOnly) {
                setDnsSettingsActive(context, true)
            } else {
                setVpnSettingsActive(context)
            }

            if (!dnsOnly) {
                startCore(context, on = true)
                runCatching { mobile.Mobile.connect() }.onFailure {
                    Log.w(TAG, "Mobile.connect failed", it)
                }
            }

            on = true
            connected = false
            exitCountryCode = ""
            QuickTile.refresh(context)
            ConnectWidget.updateAll(context)
        }

        private fun coreRunning(): Boolean =
            runCatching { mobile.Mobile.running() }.getOrDefault(false)

        /** Ends the VPN's tunnel and its device, and the core's side of it. */
        private fun stopTunnel() {
            Tun2Socks.stop()
            try {
                vpnInterface?.close()
            } catch (ignored: Throwable) {}
            vpnInterface = null
            if (coreRunning()) {
                runCatching { mobile.Mobile.stopTun() }
            }
        }

        /** Turns the VPN and the proxy off; the core keeps its API. */
        fun turnOff(context: Context) {
            stopTunnel()
            if (coreRunning()) {
                runCatching { mobile.Mobile.setOn(false) }
            }
            on = false
            isDnsOnly = false
            context.getSharedPreferences(PREFS, MODE_PRIVATE).edit().putBoolean("last_dns_only", false).apply()
            connected = false
            exitCountryCode = ""
            setDnsSettingsActive(context, false)
            context.stopService(Intent(context, CoreService::class.java))
            QuickTile.refresh(context)
            ConnectWidget.updateAll(context)
        }

        /** Last startup error caught on the JVM/JNI boundary, if any. */
        @Volatile
        var lastStartError: String? = null
            private set

        fun recordStartError(e: Throwable) {
            lastStartError = e.message?.takeIf { it.isNotBlank() } ?: e.toString()
        }

        /** Returns the core's last startup or exit error, or "" when none. */
        fun coreError(): String {
            val startErr = lastStartError
            if (!startErr.isNullOrBlank()) return startErr
            return try {
                mobile.Mobile.lastError()
            } catch (e: Throwable) {
                e.message?.takeIf { it.isNotBlank() } ?: e.toString()
            }
        }

        /** Starts the core, with the proxy [on] or off, if it does not run. */
        @Synchronized
        fun startCore(context: Context, on: Boolean) {
            try {
                if (mobile.Mobile.running()) return
                lastStartError = null
                if ((context.applicationInfo.flags and ApplicationInfo.FLAG_DEBUGGABLE) != 0) {
                    importFromComputer(context)
                } else {
                    // Shared storage is writable by other apps on older Android:
                    // a release build never takes data from there.
                    File(context.getExternalFilesDir(null), "import").takeIf { it.exists() }?.deleteRecursively()
                }
                mobile.Mobile.start(dataDir(context).absolutePath, on)
            } catch (e: Throwable) {
                recordStartError(e)
                Log.e(TAG, "the core did not start", e)
            }
        }

        /**
         * Takes a data folder copied from the computer (adb push to the
         * app's external files dir, `import/`): the accounts and the core's
         * settings, so the phone needs no new sign-in. A development aid in
         * debug builds only, until the app has its own export and import;
         * the copy is deleted.
         */
        private fun importFromComputer(context: Context) {
            val source = File(context.getExternalFilesDir(null), "import")
            if (!source.isDirectory) return
            val target = dataDir(context).apply { mkdirs() }
            try {
                for (name in listOf("config.json", "state.json", "selection.json")) {
                    val file = File(source, name)
                    if (file.isFile) file.copyTo(File(target, name), overwrite = true)
                }
                File(source, "accounts").takeIf { it.isDirectory }
                    ?.copyRecursively(File(target, "accounts"), overwrite = true)
                Log.i(TAG, "imported the data copied from the computer")
            } catch (e: Exception) {
                Log.e(TAG, "the import failed", e)
            } finally {
                source.deleteRecursively()
            }
        }

        @Synchronized
        fun stopCore() {
            Tun2Socks.stop()
            if (mobile.Mobile.running()) mobile.Mobile.stop()
        }
    }
}
