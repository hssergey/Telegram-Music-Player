package com.sergeym.telegram_music_player

import android.os.Handler
import android.os.Looper
import io.flutter.plugin.common.MethodChannel

/**
 * Bridge between the Android playback service / MediaSession and the Flutter
 * isolate that actually owns the media_kit player and TDLib downloads.
 */
object PlaybackBridge {
    private val mainHandler = Handler(Looper.getMainLooper())
    private var channel: MethodChannel? = null

    @Volatile
    var serviceRunning: Boolean = false

    fun attach(value: MethodChannel) {
        channel = value
    }

    fun detach() {
        channel = null
    }

    fun send(method: String, argument: Any? = null) {
        mainHandler.post {
            try {
                channel?.invokeMethod(method, argument)
            } catch (_: Exception) {
                // The Flutter engine may already be gone (activity destroyed).
            }
        }
    }
}
