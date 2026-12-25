// Immich Fork: decodes a photo with its HDR gain map and draws it in a native view.
// Flutter only shows 8-bit SDR images on Android, so the HDR version has to be drawn by Android.
package app.alextran.immich.fork

import android.animation.ValueAnimator
import android.app.Activity
import android.content.ContentUris
import android.content.Context
import android.content.pm.ActivityInfo
import android.graphics.Bitmap
import android.graphics.Canvas
import android.graphics.ImageDecoder
import android.graphics.Rect
import android.os.Build
import android.os.CancellationSignal
import android.os.Handler
import android.os.Looper
import android.os.Process
import android.provider.MediaStore
import android.util.Size
import android.view.Display
import android.view.MotionEvent
import android.view.View
import android.widget.ImageView
import androidx.annotation.RequiresApi
import app.alextran.immich.NativeBuffer
import app.alextran.immich.images.ImageFetcherManager
import io.flutter.embedding.android.FlutterView
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import io.flutter.plugin.common.StandardMessageCodec
import io.flutter.plugin.platform.PlatformView
import io.flutter.plugin.platform.PlatformViewFactory
import java.io.IOException
import java.io.InputStream
import java.nio.ByteBuffer
import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.Executors
import java.util.function.Consumer
import kotlin.math.max
import kotlin.math.roundToInt

private const val CHANNEL = "immich.fork/hdr"
private const val MIN_SDK = Build.VERSION_CODES.UPSIDE_DOWN_CAKE

// Android refuses to draw bitmaps over 100 MB. 4096 x 3072 is 50 MB. ForkHdrDetail.kt has the rest.
private const val MAX_SIDE = 4096

// Switching the window in and out of HDR is slow, so it stays in HDR between two HDR photos.
private const val HDR_OFF_DELAY_MS = 2000L

// The boost changes on every frame while the screen ramps up; each update redraws the number.
private const val BOOST_INTERVAL_MS = 250L

// For a photo that wasn't ready when it came on screen.
private const val FADE_MS = 150L

// Enough for the segments before a JPEG's picture data, which tell if there's HDR data at all.
private const val HEAD_BYTES = 512 * 1024

class ForkHdr(private val activity: Activity, engine: FlutterEngine) {
  private val channel = MethodChannel(engine.dartExecutor.binaryMessenger, CHANNEL)
  private val main = Handler(Looper.getMainLooper())
  private val executor = Executors.newFixedThreadPool(2) {
    Thread({
      Process.setThreadPriority(Process.THREAD_PRIORITY_BACKGROUND)
      it.run()
    }, "fork-hdr")
  }

  // On its own, so that a zoom never waits for the neighbors to be decoded.
  private val detailExecutor = Executors.newSingleThreadExecutor {
    Thread({
      Process.setThreadPriority(Process.THREAD_PRIORITY_DEFAULT + Process.THREAD_PRIORITY_LESS_FAVORABLE)
      it.run()
    }, "fork-hdr-detail")
  }

  // Requests that Flutter hasn't released yet.
  private val wanted = ConcurrentHashMap.newKeySet<Int>()
  private val downloads = ConcurrentHashMap<Int, CancellationSignal>()
  private val detailDownloads = ConcurrentHashMap<Int, CancellationSignal>()

  // Detail thread only. Just the last photo zoomed into stays open.
  private var openSource: Pair<Int, ForkHdrSource>? = null

  // Main thread only.
  private val photos = HashMap<Int, Photo>()
  private val details = HashMap<Int, ForkHdrDetail>()
  private val views = HashSet<HdrPhotoView>()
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
          val id = (params["id"] as Number).toInt()
          return HdrPhotoView(context, id, photos[id], params["fade"] == true, params["zoomed"] == true)
        }
      }
    )
  }

  private fun onCall(call: MethodCall, result: MethodChannel.Result) {
    val id = call.argument<Int>("id")!!
    when (call.method) {
      "load" -> {
        if (Build.VERSION.SDK_INT < MIN_SDK || activity.display?.isHdrSdrRatioAvailable != true) {
          return result.success(mapOf("reason" to "no HDR on this screen"))
        }
        wanted.add(id)
        val localId = call.argument<String>("localId")
        if (localId != null) {
          executor.execute { finish(id, result) { decodeLocal(localId) } }
        } else {
          download(id, call.argument<String>("url")!!, result)
        }
      }

      "zoomed" -> {
        views.forEach { if (it.photoId == id) it.show(call.argument<Boolean>("zoomed")!!) }
        result.success(null)
      }

      "detail" -> loadDetail(id, call, result)

      "detailOff" -> {
        setDetail(id, null)
        result.success(null)
      }

      "release" -> {
        wanted.remove(id)
        downloads.remove(id)?.cancel()
        detailDownloads.remove(id)?.cancel()
        photos.remove(id)
        setDetail(id, null)
        detailExecutor.execute { if (openSource?.first == id) closeSource() }
        result.success(null)
      }

      else -> result.notImplemented()
    }
  }

  /** Goes through the viewer's own downloader and its disk cache, so a photo isn't downloaded twice. */
  @RequiresApi(MIN_SDK)
  private fun download(id: Int, url: String, result: MethodChannel.Result) {
    val signal = CancellationSignal()
    downloads[id] = signal
    ImageFetcherManager.fetch(
      url,
      signal,
      onSuccess = { buffer, _ ->
        downloads.remove(id)
        executor.execute {
          try {
            finish(id, result) { decodeDownloaded(NativeBuffer.wrap(buffer.pointer, buffer.offset)) }
          } finally {
            buffer.free()
          }
        }
      },
      onFailure = { e ->
        downloads.remove(id)
        finish(id, result) { throw e }
      }
    )
  }

  /** Decodes the part on screen at full detail and shows it. Flutter asks for one at a time. */
  private fun loadDetail(id: Int, call: MethodCall, result: MethodChannel.Result) {
    if (Build.VERSION.SDK_INT < MIN_SDK) return result.success(mapOf("error" to "Android is too old"))
    val region = Rect(
      call.argument<Int>("left")!!, call.argument<Int>("top")!!,
      call.argument<Int>("right")!!, call.argument<Int>("bottom")!!
    )
    val sample = call.argument<Int>("sample")!!
    val localId = call.argument<String>("localId")

    detailExecutor.execute {
      if (localId != null || openSource?.first == id) {
        return@execute finishDetail(id, result, region, sample) { openLocal(localId!!) }
      }
      // The viewer has just downloaded it, so this comes from the disk cache.
      val signal = CancellationSignal()
      detailDownloads[id] = signal
      ImageFetcherManager.fetch(
        call.argument<String>("url")!!,
        signal,
        onSuccess = { buffer, _ ->
          detailDownloads.remove(id)
          detailExecutor.execute {
            try {
              finishDetail(id, result, region, sample) {
                ForkHdrSource.of(NativeBuffer.wrap(buffer.pointer, buffer.offset))
              }
            } finally {
              buffer.free()
            }
          }
        },
        onFailure = { e ->
          detailDownloads.remove(id)
          detailExecutor.execute { finishDetail(id, result, region, sample) { throw e } }
        }
      )
    }
  }

  @RequiresApi(MIN_SDK)
  private fun finishDetail(
    id: Int,
    result: MethodChannel.Result,
    region: Rect,
    sample: Int,
    open: () -> ForkHdrSource
  ) {
    var detail: ForkHdrDetail? = null
    var error = "cancelled"
    if (id in wanted) {
      try {
        val source = openSource?.takeIf { it.first == id }?.second ?: open().also {
          closeSource()
          openSource = id to it
        }
        detail = source.decode(region, sample)
      } catch (e: Throwable) {
        error = describe(e)
      }
    }
    main.post {
      if (detail == null || id !in wanted) return@post result.success(mapOf("error" to error))
      setDetail(id, detail)
      result.success(emptyMap<String, Any>())
    }
  }

  @RequiresApi(MIN_SDK)
  private fun openLocal(localId: String) = ForkHdrSource(
    activity.contentResolver.openFileDescriptor(localUri(localId), "r") ?: throw IOException("no file")
  )

  private fun closeSource() {
    openSource?.second?.close()
    openSource = null
  }

  private fun setDetail(id: Int, detail: ForkHdrDetail?) {
    val old = if (detail == null) details.remove(id) else details.put(id, detail)
    if (old == null && detail == null) return
    views.forEach { if (it.photoId == id) it.view.invalidate() }
    // Up to 100 MB, so don't wait for the garbage collector.
    old?.bitmap?.recycle()
  }

  private fun describe(e: Throwable) = "${e.javaClass.simpleName} ${e.message.orEmpty()}".take(120)

  /** Runs [decode] and answers Flutter. A null photo is one without HDR. */
  private fun finish(id: Int, result: MethodChannel.Result, decode: () -> Photo?) {
    var decoded: Photo? = null
    var error: String? = null
    if (id in wanted) {
      try {
        decoded = decode()
      } catch (e: Throwable) {
        error = describe(e)
      }
    }
    main.post {
      if (id !in wanted) return@post result.success(mapOf("reason" to "cancelled"))
      if (error != null) return@post result.success(mapOf("error" to error))
      val photo = decoded ?: return@post result.success(mapOf("reason" to "no HDR in this photo"))
      photos[id] = photo
      result.success(
        mapOf(
          "width" to photo.bitmap.width,
          "height" to photo.bitmap.height,
          "fullWidth" to photo.fullWidth,
          "fullHeight" to photo.fullHeight
        )
      )
    }
  }

  private fun localUri(localId: String) =
    ContentUris.withAppendedId(MediaStore.Images.Media.EXTERNAL_CONTENT_URI, localId.toLong())

  @RequiresApi(MIN_SDK)
  private fun decodeLocal(localId: String): Photo? {
    val uri = localUri(localId)
    val head = activity.contentResolver.openInputStream(uri)?.use(::readHead) ?: return null
    return if (mayHaveHdr(head)) decode(ImageDecoder.createSource(activity.contentResolver, uri), isJpeg(head)) else null
  }

  @RequiresApi(MIN_SDK)
  private fun decodeDownloaded(file: ByteBuffer): Photo? {
    val head = ByteArray(minOf(HEAD_BYTES, file.remaining()))
    file.duplicate().get(head)
    return if (mayHaveHdr(head)) decode(ImageDecoder.createSource(file), isJpeg(head)) else null
  }

  private fun readHead(stream: InputStream): ByteArray {
    val head = ByteArray(HEAD_BYTES)
    var size = 0
    while (size < head.size) {
      val read = stream.read(head, size, head.size - size)
      if (read < 0) break
      size += read
    }
    return head.copyOf(size)
  }

  private fun isJpeg(head: ByteArray) =
    head.size >= 2 && head[0] == 0xFF.toByte() && head[1] == 0xD8.toByte()

  /**
   * Most photos have no HDR data, and decoding a big one to find out is slow. A JPEG says so in the
   * segments before the picture. Anything unclear counts as maybe: the decoder has the last word.
   */
  private fun mayHaveHdr(head: ByteArray): Boolean {
    fun at(index: Int) = head[index].toInt() and 0xFF
    if (head.size < 12) return true
    if (String(head, 0, 4, Charsets.ISO_8859_1) == "RIFF") return false // WebP
    if (!isJpeg(head)) return true

    var pos = 2
    while (pos + 4 <= head.size) {
      if (at(pos) != 0xFF) return true
      val marker = at(pos + 1)
      if (marker == 0xDA) return false // the picture starts here
      val end = pos + 2 + (at(pos + 2) shl 8) + at(pos + 3)
      if (end < pos + 4 || end > head.size) return true
      if (marker == 0xE1 || marker == 0xE2) {
        val segment = String(head, pos + 4, end - pos - 4, Charsets.ISO_8859_1)
        // Ultra HDR, ISO 21496-1, or an index of more pictures in the same file.
        if ("hdrgm" in segment || "21496" in segment || segment.startsWith("MPF")) return true
      }
      pos = end
    }
    return true
  }

  @RequiresApi(MIN_SDK)
  private fun decode(source: ImageDecoder.Source, jpeg: Boolean): Photo? {
    var full: Size? = null
    val bitmap = ImageDecoder.decodeBitmap(source) { decoder, info, _ ->
      val longSide = max(info.size.width, info.size.height)
      if (longSide > MAX_SIDE) {
        // Other formats don't say reliably which way up the stored pixels are.
        if (jpeg) full = info.size
        val scale = MAX_SIDE.toDouble() / longSide
        decoder.setTargetSize(
          max(1, (info.size.width * scale).roundToInt()),
          max(1, (info.size.height * scale).roundToInt())
        )
      }
    }
    return if (bitmap.hasGainmap()) Photo(bitmap, halfSize(bitmap), full?.width, full?.height) else null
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

  /** The full size is only there when the photo had to be reduced and can be decoded in parts. */
  private class Photo(val bitmap: Bitmap, val half: Bitmap, val fullWidth: Int?, val fullHeight: Int?)

  private inner class HdrPhotoView(
    context: Context,
    // Not "id", which inside the view below is the view's own.
    val photoId: Int,
    private val photo: Photo?,
    fade: Boolean,
    zoomed: Boolean
  ) : PlatformView {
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

      override fun onDraw(canvas: Canvas) {
        super.onDraw(canvas)
        // The zoom is applied outside this view, so this is drawn with all its pixels.
        details[photoId]?.draw(canvas, width.toFloat(), height.toFloat(), imageAlpha)
      }
    }.apply {
      scaleType = ImageView.ScaleType.FIT_XY
      if (fade) imageAlpha = 0
    }

    init {
      views.add(this)
      show(zoomed)
    }

    fun show(zoomed: Boolean) = image.setImageBitmap(if (zoomed) photo?.bitmap else photo?.half)

    override fun getView(): View = image

    override fun dispose() {
      views.remove(this)
      image.setImageDrawable(null)
    }
  }
}
