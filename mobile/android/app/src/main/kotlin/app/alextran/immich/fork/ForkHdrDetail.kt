// Immich Fork: the part of a big HDR photo on screen, decoded from the original at full detail.
// A whole 50 MP photo is 200 MB, more than Android draws, so ForkHdr.kt shows a reduced one and
// this one goes on top of it once the zoom asks for more than the reduced one has.
package app.alextran.immich.fork

import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.BitmapRegionDecoder
import android.graphics.Canvas
import android.graphics.Matrix
import android.graphics.Paint
import android.graphics.Rect
import android.graphics.RectF
import android.os.ParcelFileDescriptor
import android.system.Os
import android.system.OsConstants
import androidx.annotation.RequiresApi
import androidx.exifinterface.media.ExifInterface
import java.nio.ByteBuffer
import kotlin.math.ceil
import kotlin.math.floor
import kotlin.math.max

private const val GRID = 64

/** An open photo file. Closes [file] itself; the decoder keeps the file mapped until [close]. */
@RequiresApi(34)
internal class ForkHdrSource(file: ParcelFileDescriptor) : AutoCloseable {
  private val decoder: BitmapRegionDecoder

  // The decoder gives the pixels as stored. This turns them into the photo as it's shown.
  private val upright = Matrix()
  val width: Int
  val height: Int

  init {
    val exif: ExifInterface
    file.use {
      exif = ExifInterface(it.fileDescriptor)
      decoder = BitmapRegionDecoder.newInstance(it)
    }
    if (exif.isFlipped) upright.postScale(-1f, 1f)
    upright.postRotate(exif.rotationDegrees.toFloat())
    val bounds = RectF(0f, 0f, decoder.width.toFloat(), decoder.height.toFloat())
    upright.mapRect(bounds)
    upright.postTranslate(-bounds.left, -bounds.top)
    width = bounds.width().toInt()
    height = bounds.height().toInt()
  }

  /** Decodes at least [region], in pixels of the upright photo, taking one in [sample] pixels. */
  fun decode(region: Rect, sample: Int): ForkHdrDetail {
    val stored = RectF(region)
    val inverse = Matrix().also { check(upright.invert(it)) }
    inverse.mapRect(stored)
    // Whole numbers in the smaller gain map and in the sampled pixels, so that both line up.
    val grid = GRID * sample
    val rect = Rect(
      floor(stored.left / grid).toInt() * grid,
      floor(stored.top / grid).toInt() * grid,
      ceil(stored.right / grid).toInt() * grid,
      ceil(stored.bottom / grid).toInt() * grid
    )
    check(rect.intersect(0, 0, decoder.width, decoder.height)) { "outside the photo" }
    val bitmap = decoder.decodeRegion(rect, BitmapFactory.Options().apply {
      inSampleSize = sample
      // Already on the GPU when it comes to drawing, so that frame isn't late.
      inPreferredConfig = Bitmap.Config.HARDWARE
    }) ?: error("nothing decoded")
    // At the edge of the photo, the last pixels may not fill a whole sample.
    val covered = RectF(
      rect.left.toFloat(),
      rect.top.toFloat(),
      rect.left.toFloat() + bitmap.width * sample,
      rect.top.toFloat() + bitmap.height * sample
    )
    return ForkHdrDetail(bitmap, covered, upright, width, height)
  }

  override fun close() = decoder.recycle()

  companion object {
    /** Puts a downloaded photo in a file that only exists in memory. */
    fun of(photo: ByteBuffer): ForkHdrSource {
      val fd = Os.memfd_create("fork-hdr", 0)
      val file = try {
        while (photo.hasRemaining()) Os.write(fd, photo)
        // The EXIF reader starts where the file was left.
        Os.lseek(fd, 0, OsConstants.SEEK_SET)
        ParcelFileDescriptor.dup(fd)
      } finally {
        Os.close(fd)
      }
      return ForkHdrSource(file)
    }
  }
}

internal class ForkHdrDetail(
  val bitmap: Bitmap,
  private val stored: RectF,
  private val upright: Matrix,
  private val photoWidth: Int,
  private val photoHeight: Int,
) {
  private val paint = Paint(Paint.FILTER_BITMAP_FLAG)

  /** Draws it in its place on a photo that is [width] x [height] on the canvas. */
  fun draw(canvas: Canvas, width: Float, height: Float, alpha: Int = 255) {
    paint.alpha = alpha
    val saved = canvas.save()
    canvas.scale(width / photoWidth, height / photoHeight)
    canvas.concat(upright)
    canvas.drawBitmap(bitmap, null, stored, paint)
    canvas.restoreToCount(saved)
  }
}

/**
 * [photo] at half its width and height, for when it isn't zoomed. Android skips pixels when it draws
 * a picture at less than half its size, which gives fine patterns jagged edges.
 */
@RequiresApi(34)
internal fun halfSize(photo: Bitmap): Bitmap {
  val pixels = photo.copy(Bitmap.Config.ARGB_8888, false)
  val half = Bitmap.createScaledBitmap(pixels, max(1, photo.width / 2), max(1, photo.height / 2), true)
  pixels.recycle()
  val result = half.copy(Bitmap.Config.HARDWARE, false)
  half.recycle()
  // The same HDR data fits: it's stretched over the whole photo.
  return result.apply { gainmap = photo.gainmap }
}
