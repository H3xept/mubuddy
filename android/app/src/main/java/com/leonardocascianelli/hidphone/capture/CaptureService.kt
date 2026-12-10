package com.leonardocascianelli.hidphone.capture

import android.app.Activity
import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.Context
import android.content.Intent
import android.content.pm.ServiceInfo
import android.graphics.PixelFormat
import android.hardware.display.DisplayManager
import android.hardware.display.VirtualDisplay
import android.media.ImageReader
import android.media.projection.MediaProjection
import android.media.projection.MediaProjectionManager
import android.os.Handler
import android.os.HandlerThread
import android.os.IBinder
import android.os.Looper
import android.util.Log
import android.view.Display
import android.view.WindowManager
import androidx.core.content.IntentCompat
import com.leonardocascianelli.hidphone.framekit.CaptureSize
import com.leonardocascianelli.hidphone.framekit.FrameAuth
import com.leonardocascianelli.hidphone.framekit.FrameConfig
import com.leonardocascianelli.hidphone.framekit.FrameOrientation
import com.leonardocascianelli.hidphone.framekit.FrameServer
import com.leonardocascianelli.hidphone.framekit.FrameStore
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.cancel
import kotlinx.coroutines.launch
import kotlin.coroutines.cancellation.CancellationException

/**
 * The screen capture: a foreground service of type `mediaProjection` that mirrors the default display into an
 * [ImageReader] and serves the frames with a [FrameServer] on port 8765 (`docs/protocol.md` section 2). Started by
 * [Capture.start] with the consent dialog's result; ends on [Capture.stop], on the notification's Stop action, or when
 * the system stops the projection.
 */
class CaptureService : Service() {
    /** One capture: everything [onStartCommand] builds and [end] tears down. */
    private class Session(
        val projection: MediaProjection,
        val callback: MediaProjection.Callback,
        val server: FrameServer,
        val pipeline: CapturePipeline,
        val scope: CoroutineScope,
    ) {
        var display: VirtualDisplay? = null
        var reader: ImageReader? = null
        var size: CaptureSize? = null
    }

    private val store = FrameStore()
    private lateinit var thread: HandlerThread
    private lateinit var handler: Handler
    private lateinit var displays: DisplayManager
    private lateinit var screen: Context
    private var session: Session? = null

    /** Why the capture ended early; reported by [onDestroy]. */
    private var failure: String? = null

    private val displayListener = object : DisplayManager.DisplayListener {
        override fun onDisplayAdded(displayId: Int) = Unit
        override fun onDisplayRemoved(displayId: Int) = Unit
        override fun onDisplayChanged(displayId: Int) {
            if (displayId == Display.DEFAULT_DISPLAY) handler.post { follow() }
        }
    }

    override fun onCreate() {
        super.onCreate()
        thread = HandlerThread("capture").also { it.start() }
        handler = Handler(thread.looper)
        displays = getSystemService(DisplayManager::class.java)
        screen = createDisplayContext(displays.getDisplay(Display.DEFAULT_DISPLAY))
        displays.registerDisplayListener(displayListener, handler)
    }

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        if (intent?.action == ACTION_STOP) {
            stopSelf()
            return START_NOT_STICKY
        }
        // Android requires the foreground state, with its type, before it hands out the projection.
        startForeground(NOTIFICATION_ID, notification(), ServiceInfo.FOREGROUND_SERVICE_TYPE_MEDIA_PROJECTION)
        val resultCode = intent?.getIntExtra(EXTRA_RESULT_CODE, Activity.RESULT_CANCELED) ?: Activity.RESULT_CANCELED
        val data = intent?.let { IntentCompat.getParcelableExtra(it, EXTRA_DATA, Intent::class.java) }
        val projection = data?.takeIf { resultCode == Activity.RESULT_OK }?.let {
            getSystemService(MediaProjectionManager::class.java).getMediaProjection(resultCode, it)
        }
        if (projection == null) {
            fail("The screen capture was not allowed.")
            return START_NOT_STICKY
        }
        // A second start replaces the capture that runs.
        session?.let(::end)
        begin(projection)
        return START_NOT_STICKY
    }

    override fun onDestroy() {
        displays.unregisterDisplayListener(displayListener)
        session?.let(::end)
        store.setLive(false)
        handler.post { thread.quitSafely() }
        Capture.ended(failure)
        super.onDestroy()
    }

    private fun fail(reason: String) {
        Log.w(TAG, reason)
        failure = reason
        stopSelf()
    }

    private fun begin(projection: MediaProjection) {
        val callback = object : MediaProjection.Callback() {
            // The user stopped the sharing from the system UI, or the system revoked it. A replaced projection
            // also reports its stop, posted before it was unregistered: that one must not end the new capture.
            override fun onStop() {
                if (session?.projection === projection) stopSelf()
            }
        }
        // Android 14 and later refuse a virtual display without a registered callback.
        projection.registerCallback(callback, Handler(Looper.getMainLooper()))
        lateinit var pipeline: CapturePipeline
        val server = FrameServer(
            store,
            FrameServer.Options(auth = FrameAuth.Token(FrameToken.get(this))),
            onConfigChange = { config -> configChanged(pipeline, config) },
        )
        pipeline = CapturePipeline(store, handler, server.config)
        val scope = CoroutineScope(SupervisorJob() + Dispatchers.Main.immediate)
        val session = Session(projection, callback, server, pipeline, scope)
        this.session = session
        store.setLive(true)
        scope.launch {
            try {
                server.start()
            } catch (error: CancellationException) {
                throw error
            } catch (error: Exception) {
                fail("The frame server did not start: ${error.message ?: error}")
                return@launch
            }
            handler.post { mirror(session) }
        }
    }

    private fun configChanged(pipeline: CapturePipeline, config: FrameConfig) {
        val before = pipeline.config
        pipeline.config = config
        // The server opens and closes the LAN listener itself. A new size or quality needs a new encode of the
        // current screen, which may stay still for a long time.
        if (config.maxEdge != before.maxEdge || config.quality != before.quality) handler.post { pipeline.republish() }
    }

    /** Creates the virtual display. On the capture thread. */
    private fun mirror(session: Session) {
        if (this.session !== session) return
        val size = screenSize()
        val reader = reader(session, size)
        session.pipeline.orientation = orientation()
        session.display = try {
            session.projection.createVirtualDisplay(
                "HIDPhone capture",
                size.width,
                size.height,
                screen.resources.configuration.densityDpi,
                DisplayManager.VIRTUAL_DISPLAY_FLAG_AUTO_MIRROR,
                reader.surface,
                null,
                handler,
            )
        } catch (error: SecurityException) {
            reader.close()
            failOnMain("The screen capture could not start: ${error.message ?: error}")
            return
        }
        session.reader = reader
        session.size = size
    }

    /** Follows a rotation: the orientation, and a virtual display and reader of the new size. On the capture thread. */
    private fun follow() {
        val session = session ?: return
        val display = session.display ?: return
        session.pipeline.orientation = orientation()
        val size = screenSize()
        if (size == session.size) return
        session.pipeline.reset()
        val reader = reader(session, size)
        display.resize(size.width, size.height, screen.resources.configuration.densityDpi)
        display.surface = reader.surface
        session.reader?.close()
        session.reader = reader
        session.size = size
    }

    private fun reader(session: Session, size: CaptureSize): ImageReader =
        ImageReader.newInstance(size.width, size.height, PixelFormat.RGBA_8888, 2).also {
            it.setOnImageAvailableListener(session.pipeline::onImage, handler)
        }

    private fun screenSize(): CaptureSize {
        val bounds = screen.getSystemService(WindowManager::class.java).maximumWindowMetrics.bounds
        return CaptureSize(bounds.width(), bounds.height())
    }

    private fun orientation(): FrameOrientation =
        FrameOrientation.fromDisplayRotation(displays.getDisplay(Display.DEFAULT_DISPLAY).rotation)

    private fun failOnMain(reason: String) {
        Handler(Looper.getMainLooper()).post { fail(reason) }
    }

    /** Tears [session] down. On the main thread; the capture thread releases the reader and the held image. */
    private fun end(session: Session) {
        if (this.session === session) this.session = null
        session.scope.cancel()
        session.server.stop()
        session.projection.unregisterCallback(session.callback)
        session.projection.stop()
        handler.post {
            // Released here, on the thread that creates and resizes them, so they cannot race a rotation.
            session.display?.release()
            session.display = null
            session.pipeline.release()
            session.reader?.close()
            session.reader = null
        }
    }

    private fun notification(): Notification {
        val manager = getSystemService(NotificationManager::class.java)
        manager.createNotificationChannel(
            NotificationChannel(CHANNEL, "Screen capture", NotificationManager.IMPORTANCE_LOW).apply {
                description = "Shown while HIDPhone shares the screen with its agent."
            },
        )
        val stop = PendingIntent.getService(
            this,
            0,
            Intent(this, CaptureService::class.java).setAction(ACTION_STOP),
            PendingIntent.FLAG_IMMUTABLE,
        )
        val open = packageManager.getLaunchIntentForPackage(packageName)?.let {
            PendingIntent.getActivity(this, 0, it, PendingIntent.FLAG_IMMUTABLE)
        }
        return Notification.Builder(this, CHANNEL)
            .setSmallIcon(android.R.drawable.presence_video_online)
            .setContentTitle("HIDPhone")
            .setContentText("Sharing the screen")
            .setContentIntent(open)
            .setOngoing(true)
            .addAction(
                Notification.Action.Builder(null, "Stop", stop).build(),
            )
            .build()
    }

    companion object {
        private const val TAG = "HIDPhone"
        private const val CHANNEL = "capture"
        /**
         * Apart from [com.leonardocascianelli.hidphone.run.RunNotifier]'s ids 1 to 3: a run's status posted under this
         * id would replace the capture's notification, and its cancel at the run's end would not remove it.
         */
        private const val NOTIFICATION_ID = 10
        private const val ACTION_STOP = "com.leonardocascianelli.hidphone.capture.STOP"
        private const val EXTRA_RESULT_CODE = "resultCode"
        private const val EXTRA_DATA = "data"

        internal fun startIntent(context: Context, resultCode: Int, data: Intent): Intent =
            Intent(context, CaptureService::class.java)
                .putExtra(EXTRA_RESULT_CODE, resultCode)
                .putExtra(EXTRA_DATA, data)
    }
}
