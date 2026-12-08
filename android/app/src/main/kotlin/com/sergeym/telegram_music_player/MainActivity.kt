package com.sergeym.telegram_music_player

import android.Manifest
import android.content.Intent
import android.content.pm.PackageManager
import android.os.Build
import androidx.core.app.ActivityCompat
import androidx.core.content.ContextCompat
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    companion object {
        private const val CHANNEL = "tg_music/playback"
        private const val NOTIFICATION_PERMISSION_REQUEST = 9001
    }

    private var methodChannel: MethodChannel? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)

        val channel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, CHANNEL)
        methodChannel = channel
        PlaybackBridge.attach(channel)
        channel.setMethodCallHandler { call, result ->
            handlePlaybackCall(call, result)
        }
    }

    override fun cleanUpFlutterEngine(flutterEngine: FlutterEngine) {
        methodChannel?.setMethodCallHandler(null)
        methodChannel = null
        PlaybackBridge.detach()
        super.cleanUpFlutterEngine(flutterEngine)
    }

    private fun handlePlaybackCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "update" -> {
                val args = call.arguments as? Map<*, *> ?: emptyMap<Any, Any>()
                val playing = args["playing"] as? Boolean ?: false
                val intent = Intent(this, PlaybackService::class.java).apply {
                    action = PlaybackService.ACTION_UPDATE
                    putExtra(PlaybackService.EXTRA_TITLE, args["title"] as? String ?: "")
                    putExtra(PlaybackService.EXTRA_ARTIST, args["artist"] as? String ?: "")
                    putExtra(PlaybackService.EXTRA_PLAYING, playing)
                    putExtra(
                        PlaybackService.EXTRA_POSITION,
                        (args["position"] as? Number)?.toLong() ?: 0L
                    )
                    putExtra(
                        PlaybackService.EXTRA_DURATION,
                        (args["duration"] as? Number)?.toLong() ?: 0L
                    )
                    putExtra(
                        PlaybackService.EXTRA_HAS_PREVIOUS,
                        args["hasPrevious"] as? Boolean ?: false
                    )
                    putExtra(
                        PlaybackService.EXTRA_HAS_NEXT,
                        args["hasNext"] as? Boolean ?: false
                    )
                }

                try {
                    if (PlaybackBridge.serviceRunning) {
                        // The service is already in the foreground, so this
                        // update is allowed even when the UI is backgrounded.
                        startService(intent)
                    } else if (playing) {
                        ContextCompat.startForegroundService(this, intent)
                        requestNotificationPermission()
                    }
                } catch (_: Exception) {
                    if (playing) {
                        try {
                            ContextCompat.startForegroundService(this, intent)
                        } catch (_: Exception) {
                            // Playback still works in the foreground; only the
                            // background service could not be started.
                        }
                    }
                }
                result.success(null)
            }
            "stop" -> {
                stopService(Intent(this, PlaybackService::class.java))
                result.success(null)
            }
            "requestNotificationPermission" -> {
                requestNotificationPermission()
                result.success(null)
            }
            else -> result.notImplemented()
        }
    }

    override fun onRequestPermissionsResult(
        requestCode: Int,
        permissions: Array<out String>,
        grantResults: IntArray
    ) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        if (requestCode == NOTIFICATION_PERMISSION_REQUEST &&
            grantResults.isNotEmpty() &&
            grantResults[0] == PackageManager.PERMISSION_GRANTED
        ) {
            // Re-post the foreground notification now that it can be shown.
            try {
                startService(Intent(this, PlaybackService::class.java))
            } catch (_: Exception) {
                // Ignore; the service will update on the next state change.
            }
        }
    }

    private fun requestNotificationPermission() {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.TIRAMISU) return
        if (ContextCompat.checkSelfPermission(
                this,
                Manifest.permission.POST_NOTIFICATIONS
            ) != PackageManager.PERMISSION_GRANTED
        ) {
            ActivityCompat.requestPermissions(
                this,
                arrayOf(Manifest.permission.POST_NOTIFICATIONS),
                NOTIFICATION_PERMISSION_REQUEST
            )
        }
    }
}
