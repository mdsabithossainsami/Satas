package com.satas.phone

import android.app.Application

/** Starts before any screen, service or receiver, so the encryption is ready everywhere. */
class SatasApp : Application() {
    override fun onCreate() {
        super.onCreate()
        Vault.init(this)
        if (AppSpace.inside(this)) return // the small copy inside the app space does nothing else
        SecureBoxLock.watch(this)
        try { SatasVpn.init(this) } catch (_: Throwable) {}
        // seal anything still written in plain text (older versions), in the background
        Thread { try { Prefs.sealAll(this); Vault.sealFiles(this) } catch (_: Exception) {} }.start()
    }
}

/** The Secure Folder locks itself when the screen goes off. */
object SecureBoxLock {
    fun watch(app: Application) {
        app.registerReceiver(object : android.content.BroadcastReceiver() {
            override fun onReceive(c: android.content.Context, i: android.content.Intent) = SecureBox.lock()
        }, android.content.IntentFilter(android.content.Intent.ACTION_SCREEN_OFF))
    }
}
