package com.sergeym.telegram_music_player

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.Context
import android.content.Intent
import android.content.pm.ServiceInfo
import android.media.AudioAttributes
import android.media.AudioFocusRequest
import android.media.AudioManager
import android.os.Build
import android.os.IBinder
import android.os.PowerManager
import android.support.v4.media.MediaMetadataCompat
import android.support.v4.media.session.MediaSessionCompat
import android.support.v4.media.session.PlaybackStateCompat
import androidx.core.app.NotificationCompat
import androidx.core.app.ServiceCompat
import androidx.media.app.NotificationCompat.MediaStyle

/**
 * Keeps the process alive while music is playing in the background, exposes
 * lock-screen / Bluetooth / notification controls through a MediaSession and
 * handles audio focus (ducking during navigation prompts, pausing for calls).
 *
 * Playback itself stays in Flutter/media_kit; this service sends commands to
 * the Flutter isolate over [PlaybackBridge].
 */
class PlaybackService : Service() {
    companion object {
        const val CHANNEL_ID = "tg_music_playback"
        const val NOTIFICATION_ID = 1001

        const val ACTION_UPDATE = "com.sergeym.telegram_music_player.PLAYBACK_UPDATE"
        const val ACTION_TOGGLE = "com.sergeym.telegram_music_player.PLAYBACK_TOGGLE"
        const val ACTION_NEXT = "com.sergeym.telegram_music_player.PLAYBACK_NEXT"
        const val ACTION_PREVIOUS = "com.sergeym.telegram_music_player.PLAYBACK_PREVIOUS"
        const val ACTION_STOP = "com.sergeym.telegram_music_player.PLAYBACK_STOP"

        const val EXTRA_TITLE = "title"
        const val EXTRA_ARTIST = "artist"
        const val EXTRA_PLAYING = "playing"
        const val EXTRA_POSITION = "position"
        const val EXTRA_DURATION = "duration"
        const val EXTRA_HAS_PREVIOUS = "hasPrevious"
        const val EXTRA_HAS_NEXT = "hasNext"
    }

    private lateinit var mediaSession: MediaSessionCompat
    private lateinit var audioManager: AudioManager
    private lateinit var notificationManager: NotificationManager
    private var wakeLock: PowerManager.WakeLock? = null
    private var focusRequest: AudioFocusRequest? = null

    private var title: String = "TG Music"
    private var artist: String = ""
    private var playing: Boolean = false
    private var positionMs: Long = 0L
    private var durationMs: Long = 0L
    private var hasPrevious: Boolean = false
    private var hasNext: Boolean = false

    private var focusHeld: Boolean = false
    private var focusTransient: Boolean = false
    private var resumeOnGain: Boolean = false
    private var ducked: Boolean = false

    private val legacyFocusListener =
        AudioManager.OnAudioFocusChangeListener { change -> onAudioFocusChange(change) }

    override fun onCreate() {
        super.onCreate()
        PlaybackBridge.serviceRunning = true

        audioManager = getSystemService(Context.AUDIO_SERVICE) as AudioManager
        notificationManager = getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
        wakeLock = (getSystemService(Context.POWER_SERVICE) as PowerManager)
            .newWakeLock(PowerManager.PARTIAL_WAKE_LOCK, "TGMusic:Playback")
            .apply { setReferenceCounted(false) }

        createNotificationChannel()

        mediaSession = MediaSessionCompat(this, "TGMusic").apply {
            setFlags(
                MediaSessionCompat.FLAG_HANDLES_MEDIA_BUTTONS or
                    MediaSessionCompat.FLAG_HANDLES_TRANSPORT_CONTROLS
            )
            setSessionActivity(contentPendingIntent())
            setCallback(object : MediaSessionCompat.Callback() {
                override fun onPlay() = PlaybackBridge.send("play")
                override fun onPause() = PlaybackBridge.send("pause")
                override fun onStop() = PlaybackBridge.send("pause")
                override fun onSkipToNext() = PlaybackBridge.send("next")
                override fun onSkipToPrevious() = PlaybackBridge.send("previous")
                override fun onSeekTo(pos: Long) {
                    PlaybackBridge.send("seek", pos)
                }
            })
            isActive = true
        }

        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            focusRequest = AudioFocusRequest.Builder(AudioManager.AUDIOFOCUS_GAIN)
                .setAudioAttributes(
                    AudioAttributes.Builder()
                        .setUsage(AudioAttributes.USAGE_MEDIA)
                        .setContentType(AudioAttributes.CONTENT_TYPE_MUSIC)
                        .build()
                )
                .setWillPauseWhenDucked(false)
                .setOnAudioFocusChangeListener { change -> onAudioFocusChange(change) }
                .build()
        }
    }

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        when (intent?.action) {
            ACTION_STOP -> {
                stopSelf()
                return START_NOT_STICKY
            }
            ACTION_TOGGLE -> {
                PlaybackBridge.send("toggle")
                return START_NOT_STICKY
            }
            ACTION_NEXT -> {
                PlaybackBridge.send("next")
                return START_NOT_STICKY
            }
            ACTION_PREVIOUS -> {
                PlaybackBridge.send("previous")
                return START_NOT_STICKY
            }
            else -> readState(intent)
        }

        updateSession()
        startForegroundWithNotification()
        updateFocusAndWakeLock()
        return START_NOT_STICKY
    }

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onDestroy() {
        PlaybackBridge.serviceRunning = false
        abandonFocus()
        releaseWakeLock()
        try {
            mediaSession.isActive = false
            mediaSession.release()
        } catch (_: Exception) {
            // Ignore teardown races.
        }
        stopForeground(STOP_FOREGROUND_REMOVE)
        super.onDestroy()
    }

    private fun readState(intent: Intent?) {
        if (intent == null) return
        title = intent.getStringExtra(EXTRA_TITLE) ?: title
        artist = intent.getStringExtra(EXTRA_ARTIST) ?: artist
        playing = intent.getBooleanExtra(EXTRA_PLAYING, playing)
        positionMs = intent.getLongExtra(EXTRA_POSITION, positionMs)
        durationMs = intent.getLongExtra(EXTRA_DURATION, durationMs)
        hasPrevious = intent.getBooleanExtra(EXTRA_HAS_PREVIOUS, hasPrevious)
        hasNext = intent.getBooleanExtra(EXTRA_HAS_NEXT, hasNext)
    }

    private fun updateSession() {
        val metadata = MediaMetadataCompat.Builder()
            .putString(MediaMetadataCompat.METADATA_KEY_TITLE, title)
            .putString(MediaMetadataCompat.METADATA_KEY_ARTIST, artist)
            .putString(MediaMetadataCompat.METADATA_KEY_ALBUM_ARTIST, artist)
            .putLong(MediaMetadataCompat.METADATA_KEY_DURATION, durationMs)
            .build()
        mediaSession.setMetadata(metadata)

        var actions = PlaybackStateCompat.ACTION_PLAY or
            PlaybackStateCompat.ACTION_PAUSE or
            PlaybackStateCompat.ACTION_PLAY_PAUSE or
            PlaybackStateCompat.ACTION_SEEK_TO
        if (hasPrevious) actions = actions or PlaybackStateCompat.ACTION_SKIP_TO_PREVIOUS
        if (hasNext) actions = actions or PlaybackStateCompat.ACTION_SKIP_TO_NEXT

        val state = if (playing) {
            PlaybackStateCompat.STATE_PLAYING
        } else {
            PlaybackStateCompat.STATE_PAUSED
        }
        mediaSession.setPlaybackState(
            PlaybackStateCompat.Builder()
                .setActions(actions)
                .setState(state, positionMs, if (playing) 1f else 0f)
                .setBufferedPosition(if (durationMs > 0) durationMs else positionMs)
                .build()
        )
    }

    private fun startForegroundWithNotification() {
        try {
            val type = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                ServiceInfo.FOREGROUND_SERVICE_TYPE_MEDIA_PLAYBACK
            } else {
                0
            }
            ServiceCompat.startForeground(
                this,
                NOTIFICATION_ID,
                buildNotification(),
                type
            )
        } catch (_: Exception) {
            // If the system refuses the foreground service, playback still
            // works while the app is in the foreground.
            stopSelf()
        }
    }

    private fun buildNotification(): Notification {
        val actions = mutableListOf<NotificationCompat.Action>()
        val compactIndices = mutableListOf<Int>()

        if (hasPrevious) {
            actions.add(
                NotificationCompat.Action(
                    android.R.drawable.ic_media_previous,
                    "Предыдущий",
                    servicePendingIntent(ACTION_PREVIOUS, 1)
                )
            )
            compactIndices.add(actions.size - 1)
        }

        actions.add(
            NotificationCompat.Action(
                if (playing) android.R.drawable.ic_media_pause else android.R.drawable.ic_media_play,
                if (playing) "Пауза" else "Играть",
                servicePendingIntent(ACTION_TOGGLE, 2)
            )
        )
        compactIndices.add(actions.size - 1)

        if (hasNext) {
            actions.add(
                NotificationCompat.Action(
                    android.R.drawable.ic_media_next,
                    "Следующий",
                    servicePendingIntent(ACTION_NEXT, 3)
                )
            )
            compactIndices.add(actions.size - 1)
        }

        val style = MediaStyle()
            .setMediaSession(mediaSession.sessionToken)
            .setShowActionsInCompactView(*compactIndices.toIntArray())

        val builder = NotificationCompat.Builder(this, CHANNEL_ID)
            .setSmallIcon(R.drawable.ic_stat_music)
            .setContentTitle(title.ifBlank { "TG Music" })
            .setContentText(artist)
            .setContentIntent(contentPendingIntent())
            .setVisibility(NotificationCompat.VISIBILITY_PUBLIC)
            .setCategory(NotificationCompat.CATEGORY_TRANSPORT)
            .setColor(0xFFA78BFA.toInt())
            .setOnlyAlertOnce(true)
            .setOngoing(true)
            .setShowWhen(false)
            .setStyle(style)

        for (action in actions) builder.addAction(action)
        return builder.build()
    }

    private fun createNotificationChannel() {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return
        val channel = NotificationChannel(
            CHANNEL_ID,
            "Воспроизведение",
            NotificationManager.IMPORTANCE_LOW
        ).apply {
            description = "Управление музыкой из уведомления"
            setShowBadge(false)
            lockscreenVisibility = Notification.VISIBILITY_PUBLIC
            setSound(null, null)
            enableVibration(false)
        }
        notificationManager.createNotificationChannel(channel)
    }

    private fun servicePendingIntent(action: String, requestCode: Int): PendingIntent {
        val intent = Intent(this, PlaybackService::class.java).setAction(action)
        return PendingIntent.getService(
            this,
            requestCode,
            intent,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
        )
    }

    private fun contentPendingIntent(): PendingIntent {
        val intent = Intent(this, MainActivity::class.java).apply {
            flags = Intent.FLAG_ACTIVITY_SINGLE_TOP or Intent.FLAG_ACTIVITY_CLEAR_TOP
        }
        return PendingIntent.getActivity(
            this,
            0,
            intent,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
        )
    }

    private fun updateFocusAndWakeLock() {
        if (playing) {
            requestFocusIfNeeded()
            acquireWakeLock()
        } else {
            releaseWakeLock()
            // Keep focus while paused by a transient interruption (navigation
            // voice / phone call) so we can resume when it ends.
            if (!focusTransient) {
                abandonFocus()
            }
        }
    }

    private fun requestFocusIfNeeded() {
        if (focusHeld) return
        val result = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            val request = focusRequest ?: return
            audioManager.requestAudioFocus(request)
        } else {
            @Suppress("DEPRECATION")
            audioManager.requestAudioFocus(
                legacyFocusListener,
                AudioManager.STREAM_MUSIC,
                AudioManager.AUDIOFOCUS_GAIN
            )
        }
        focusHeld = result == AudioManager.AUDIOFOCUS_REQUEST_GRANTED
    }

    private fun abandonFocus() {
        if (focusHeld) {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                focusRequest?.let { audioManager.abandonAudioFocusRequest(it) }
            } else {
                @Suppress("DEPRECATION")
                audioManager.abandonAudioFocus(legacyFocusListener)
            }
            focusHeld = false
        }
        if (ducked) {
            ducked = false
            PlaybackBridge.send("focusUnduck")
        }
        focusTransient = false
        resumeOnGain = false
    }

    private fun onAudioFocusChange(change: Int) {
        when (change) {
            AudioManager.AUDIOFOCUS_GAIN -> {
                focusTransient = false
                if (ducked) {
                    ducked = false
                    PlaybackBridge.send("focusUnduck")
                }
                if (resumeOnGain) {
                    resumeOnGain = false
                    PlaybackBridge.send("focusResume")
                }
            }
            AudioManager.AUDIOFOCUS_LOSS_TRANSIENT -> {
                focusTransient = true
                resumeOnGain = playing
                PlaybackBridge.send("focusPause")
            }
            AudioManager.AUDIOFOCUS_LOSS_TRANSIENT_CAN_DUCK -> {
                if (playing && !ducked) {
                    ducked = true
                    PlaybackBridge.send("focusDuck")
                }
            }
            AudioManager.AUDIOFOCUS_LOSS -> {
                focusHeld = false
                focusTransient = false
                resumeOnGain = false
                if (ducked) {
                    ducked = false
                    PlaybackBridge.send("focusUnduck")
                }
                PlaybackBridge.send("focusLoss")
            }
        }
    }

    private fun acquireWakeLock() {
        val lock = wakeLock ?: return
        if (!lock.isHeld) lock.acquire()
    }

    private fun releaseWakeLock() {
        val lock = wakeLock ?: return
        if (lock.isHeld) lock.release()
    }
}
