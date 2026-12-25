// Immich Fork (HDR test): decodes a photo with its HDR gain map and draws it in a native view.
// Flutter only shows 8-bit SDR images on Android, so the HDR version has to be drawn by Android.
package app.alextran.immich.fork

import android.animation.ValueAnimator
import android.app.Activity
import android.content.ContentUris
import android.content.Context
import android.content.pm.ActivityInfo
import android.graphics.Bitmap
import android.graphics.ImageDecoder
import android.net.ConnectivityManager
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.os.Process
import android.provider.MediaStore
import android.view.Display
import android.view.MotionEvent
import android.view.View
import android.widget.ImageView
import androidx.annotation.RequiresApi
import app.alextran.immich.core.HttpClientManager
import io.flutter.embedding.android.FlutterView
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import io.flutter.plugin.common.StandardMessageCodec
import io.flutter.plugin.platform.PlatformView
import io.flutter.plugin.platform.PlatformViewFactory
import okhttp3.Call
import okhttp3.Request
import java.io.IOException
import java.nio.ByteBuffer
import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.Executors
import java.util.function.Consumer
import kotlin.math.max
import kotlin.math.roundToInt

private const val CHANNEL = "immich.fork/hdr"
private const val MIN_SDK = Build.VERSION_CODES.UPSIDE_DOWN_CAKE

// Android refuses to draw bitmaps over 100 MB. 4096 x 3072 is 50 MB.
private const val MAX_SIDE = 4096

// Switching the window in and out of HDR is slow, so it stays in HDR between two HDR photos.
private const val HDR_OFF_DELAY_MS = 2000L

// The boost changes on every frame while the screen ramps up; each update redraws the label.
private const val BOOST_INTERVAL_MS = 250L

// For a photo that wasn't ready when it came on screen.
private const val FADE_MS = 150L

class ForkHdr(private val activity: Activity, engine: FlutterEngine) {
  private val channel = MethodChannel(engine.dartExecutor.binaryMessenger, CHANNEL)
  private val main = Handler(Looper.getMainLooper())
  private val executor = Executors.newFixedThreadPool(2) {
    Thread({
      Process.setThreadPriority(Process.THREAD_PRIORITY_BACKGROUND)
      it.run()
    }, "fork-hdr")
  }

  // Requests that Flutter hasn't released yet.
  private val wanted = ConcurrentHashMap.newKeySet<Int>()
  private val downloads = ConcurrentHashMap<Int, Call>()

  // Main thread only.
  private val photos = HashMap<Int, Bitmap>()
  private var attachedViews = 0
  private var flutterView: FlutterView? = null
  private var routingTouch = false
  private var ratioListener: Consumer<Display>? = null
  private var ratioPending = false
  private val hdrOff = Runnable { activity.window.colorMode = ActivityInfo.COLOR_MODE_DEFAULT }

  init {
    channel.setMethodCallHandler(::onCall)
    engine.platformViewsController.registry.registerViewFactory(
      CHANNEL,
      object : PlatformViewFactory(StandardMessageCodec.INSTANCE) {
        override fun create(context: Context, viewId: Int, args: Any?): PlatformView {
          val params = args as Map<*, *>
          return HdrPhotoView(context, photos[(params["id"] as Number).toInt()], params["fade"] == true)
        }
      }
    )
  }

  private fun onCall(call: MethodCall, result: MethodChannel.Result) {
    val id = call.argument<Int>("id")!!
    when (call.method) {
      "load" -> {
        if (Build.VERSION.SDK_INT < MIN_SDK) {
          return result.success(mapOf("reason" to "needs Android 14"))
        }
        wanted.add(id)
        val localId = call.argument<String>("localId")
        val url = call.argument<String>("url")
        if (localId == null && call.argument<Boolean>("unmeteredOnly") == true && isMetered()) {
          wanted.remove(id)
          return result.success(mapOf("reason" to "metered"))
        }
        executor.execute { load(id, localId, url, result) }
      }

      "release" -> {
        wanted.remove(id)
        downloads.remove(id)?.cancel()
        photos.remove(id)
        result.success(null)
      }

      else -> result.notImplemented()
    }
  }

  private fun isMetered() =
    activity.getSystemService(ConnectivityManager::class.java).isActiveNetworkMetered

  @RequiresApi(MIN_SDK)
  private fun load(id: Int, localId: String?, url: String?, result: MethodChannel.Result) {
    var bitmap: Bitmap? = null
    var reason: String? = null
    if (id in wanted) {
      try {
        val source = if (localId != null) {
          val uri = ContentUris.withAppendedId(MediaStore.Images.Media.EXTERNAL_CONTENT_URI, localId.toLong())
          ImageDecoder.createSource(activity.contentResolver, uri)
        } else {
          ImageDecoder.createSource(ByteBuffer.wrap(download(id, url!!)))
        }
        bitmap = decode(source)
        if (!bitmap.hasGainmap()) {
          bitmap = null
          reason = "no HDR data in this photo"
        }
      } catch (e: Throwable) {
        reason = "failed: ${e.javaClass.simpleName} ${e.message.orEmpty()}".take(120)
      }
    }
    main.post {
      if (id !in wanted) return@post result.success(mapOf("reason" to "cancelled"))
      val photo = bitmap ?: return@post result.success(mapOf("reason" to reason))
      photos[id] = photo
      result.success(
        mapOf(
          "width" to photo.width,
          "height" to photo.height,
          "hdrScreen" to (activity.display?.isHdr == true)
        )
      )
    }
  }

  private fun download(id: Int, url: String): ByteArray {
    val call = HttpClientManager.getClient().newCall(Request.Builder().url(url).build())
    downloads[id] = call
    if (id !in wanted) call.cancel()
    try {
      call.execute().use { response ->
        if (!response.isSuccessful) throw IOException("HTTP ${response.code}")
        return response.body?.bytes() ?: throw IOException("Empty response")
      }
    } finally {
      downloads.remove(id)
    }
  }

  @RequiresApi(MIN_SDK)
  private fun decode(source: ImageDecoder.Source): Bitmap =
    ImageDecoder.decodeBitmap(source) { decoder, info, _ ->
      val longSide = max(info.size.width, info.size.height)
      if (longSide > MAX_SIDE) {
        val scale = MAX_SIDE.toDouble() / longSide
        decoder.setTargetSize(
          max(1, (info.size.width * scale).roundToInt()),
          max(1, (info.size.height * scale).roundToInt())
        )
      }
    }

  /**
   * While the HDR view is up it would sit between the finger and Flutter. Hand touches straight to
   * Flutter instead, so a swipe or pinch isn't cut off when the view moves or goes away.
   */
  fun routeTouch(event: MotionEvent): Boolean {
    if (event.actionMasked == MotionEvent.ACTION_DOWN) routingTouch = attachedViews > 0
    val target = flutterView
    if (!routingTouch || target == null) return false

    val location = IntArray(2)
    target.getLocationInWindow(location)
    val copy = MotionEvent.obtain(event)
    copy.offsetLocation(-location[0].toFloat(), -location[1].toFloat())
    target.onTouchEvent(copy)
    copy.recycle()
    return true
  }

  private fun onViewAttached(view: View) {
    var parent = view.parent
    while (parent != null && parent !is FlutterView) parent = parent.parent
    (parent as? FlutterView)?.let { flutterView = it }
    if (attachedViews++ > 0 || Build.VERSION.SDK_INT < MIN_SDK) return

    main.removeCallbacks(hdrOff)
    if (activity.window.colorMode != ActivityInfo.COLOR_MODE_HDR) {
      activity.window.colorMode = ActivityInfo.COLOR_MODE_HDR
    }
    val display = activity.display ?: return
    sendRatio(display)
    if (display.isHdrSdrRatioAvailable) {
      val listener = Consumer<Display> {
        if (!ratioPending) {
          ratioPending = true
          main.postDelayed({
            ratioPending = false
            sendRatio(it)
          }, BOOST_INTERVAL_MS)
        }
      }
      ratioListener = listener
      display.registerHdrSdrRatioChangedListener(activity.mainExecutor, listener)
    }
  }

  private fun onViewDetached() {
    if (--attachedViews > 0 || Build.VERSION.SDK_INT < MIN_SDK) return
    ratioListener?.let { activity.display?.unregisterHdrSdrRatioChangedListener(it) }
    ratioListener = null
    main.postDelayed(hdrOff, HDR_OFF_DELAY_MS)
  }

  @RequiresApi(MIN_SDK)
  private fun sendRatio(display: Display) {
    channel.invokeMethod("ratio", if (display.isHdrSdrRatioAvailable) display.hdrSdrRatio.toDouble() else null)
  }

  private inner class HdrPhotoView(context: Context, photo: Bitmap?, fade: Boolean) : PlatformView {
    // The same photo in SDR is right below, so this brightens the highlights and nothing else.
    // It fades the picture and not the view, which could go through an SDR buffer.
    private val fadeIn = if (!fade) null else ValueAnimator.ofInt(0, 255).apply {
      duration = FADE_MS
      addUpdateListener { image.imageAlpha = it.animatedValue as Int }
    }

    private val image: ImageView = object : ImageView(context) {
      override fun onAttachedToWindow() {
        super.onAttachedToWindow()
        onViewAttached(this)
        fadeIn?.start()
      }

      override fun onDetachedFromWindow() {
        super.onDetachedFromWindow()
        fadeIn?.end()
        onViewDetached()
      }
    }.apply {
      scaleType = ImageView.ScaleType.FIT_XY
      setImageBitmap(photo)
      if (fade) imageAlpha = 0
    }

    override fun getView(): View = image

    override fun dispose() = image.setImageDrawable(null)
  }
}
