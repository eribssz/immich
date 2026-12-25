package app.alextran.immich.fork

import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.Canvas
import android.graphics.ImageDecoder
import android.graphics.Paint
import android.graphics.Picture
import android.graphics.Rect
import android.graphics.RectF
import android.os.ParcelFileDescriptor
import android.os.SystemClock
import android.util.Log
import android.util.Size
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import org.json.JSONArray
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith
import java.io.File
import java.nio.ByteBuffer
import kotlin.math.abs
import kotlin.math.max
import kotlin.math.min

@RunWith(AndroidJUnit4::class)
class ForkHdrDetailTest {
  private val dir = InstrumentationRegistry.getInstrumentation().targetContext.filesDir
  private fun say(text: String) = Log.i("FORKHDR", text)

  /** Draws with the GPU pipeline, like the app's view, and reads the pixels back. */
  private fun render(width: Int, height: Int, draw: (Canvas) -> Unit): Bitmap {
    val picture = Picture()
    draw(picture.beginRecording(width, height))
    picture.endRecording()
    return Bitmap.createBitmap(picture, width, height, Bitmap.Config.HARDWARE).copy(Bitmap.Config.ARGB_8888, false)
  }

  /** Mean difference per color channel, 0 to 255. */
  private fun difference(a: Bitmap, b: Bitmap): Double {
    assertEquals("width", b.width, a.width)
    assertEquals("height", b.height, a.height)
    val rowA = IntArray(a.width)
    val rowB = IntArray(a.width)
    var sum = 0L
    for (y in 0 until a.height) {
      a.getPixels(rowA, 0, a.width, 0, y, a.width, 1)
      b.getPixels(rowB, 0, a.width, 0, y, a.width, 1)
      for (x in rowA.indices) for (shift in intArrayOf(0, 8, 16)) {
        sum += abs((rowA[x] shr shift and 255) - (rowB[x] shr shift and 255))
      }
    }
    return sum / (3.0 * a.width * a.height)
  }

  /**
   * Android rounds the part it takes from the HDR data up or down when the photo's size isn't a
   * multiple of the HDR data's, and differently per version. So [slack] is how many pixels it may be off.
   */
  private fun gainDifference(a: Bitmap, b: Bitmap, slack: Int): Double {
    assertTrue("${a.width}x${a.height} for ${b.width}x${b.height}", abs(a.width - b.width) <= slack && abs(a.height - b.height) <= slack)
    val (width, height) = min(a.width, b.width) - slack to min(a.height, b.height) - slack
    val places = (-slack..slack).flatMap { x -> (-slack..slack).map { y -> x to y } }
    return places.minOf { (x, y) ->
      difference(
        Bitmap.createBitmap(a, max(x, 0), max(y, 0), width, height),
        Bitmap.createBitmap(b, max(-x, 0), max(-y, 0), width, height)
      )
    }
  }

  private fun png(name: String) = BitmapFactory.decodeFile(File(dir, "photos/$name.png").path)

  private fun check(photo: JSONObject) {
    val name = photo.getString("name")
    val file = File(dir, "photos/$name.jpg")
    var start = SystemClock.elapsedRealtime()
    fun took() = "${SystemClock.elapsedRealtime() - start} ms".also { start = SystemClock.elapsedRealtime() }

    // The reduced photo, made the way ForkHdr.kt does.
    var full: Size? = null
    // From memory, like a downloaded photo. The Android 14 emulator misses the HDR data of a big file.
    val mapped = java.io.RandomAccessFile(file, "r").use {
      it.channel.map(java.nio.channels.FileChannel.MapMode.READ_ONLY, 0, file.length())
    }
    val small = ImageDecoder.OnHeaderDecodedListener { decoder, _, _ -> decoder.setTargetSampleSize(8) }
    val fromFile = ImageDecoder.decodeBitmap(ImageDecoder.createSource(file), small).hasGainmap()
    say("$name: HDR data found when read as a file: $fromFile")
    took()
    val reduced = ImageDecoder.decodeBitmap(ImageDecoder.createSource(mapped)) { decoder, info, _ ->
      full = info.size
      val scale = 4096.0 / max(info.size.width, info.size.height)
      decoder.setTargetSize((info.size.width * scale).toInt(), (info.size.height * scale).toInt())
    }
    say("$name ${file.length() / 1_000_000} MB: reduced ${reduced.width}x${reduced.height} in ${took()}")
    assertTrue("$name: Android sees the HDR data", reduced.hasGainmap())

    // The whole photo across a 1440 pixels wide screen.
    val half = halfSize(reduced)
    say("$name half size made in ${took()}")
    assertEquals(reduced.width / 2, half.width)
    assertEquals(Bitmap.Config.HARDWARE, half.config)
    assertTrue("$name: the half size is HDR too", half.hasGainmap())
    val fit = png("$name-fit")
    fun unzoomed(photo: Bitmap) = difference(render(fit.width, fit.height) {
      it.drawBitmap(photo, null, Rect(0, 0, fit.width, fit.height), Paint(Paint.FILTER_BITMAP_FLAG))
    }, fit)
    val (withHalf, withWhole) = unzoomed(half) to unzoomed(reduced)
    say("$name unzoomed: difference $withHalf with the half size, $withWhole without")
    assertTrue("$name: cleaner unzoomed ($withHalf, $withWhole)", withHalf < withWhole)

    took()
    ForkHdrSource(ParcelFileDescriptor.open(file, ParcelFileDescriptor.MODE_READ_ONLY)).use { source ->
      say("$name opened in ${took()}")
      assertEquals(photo.getInt("width"), source.width)
      assertEquals(photo.getInt("height"), source.height)
      assertEquals(source.width, full!!.width)
      assertEquals(source.height, full!!.height)

      val regions = photo.getJSONArray("regions")
      for (i in 0 until regions.length()) {
        val r = regions.getJSONObject(i)
        val region = Rect(r.getInt("left"), r.getInt("top"), r.getInt("right"), r.getInt("bottom"))
        val sample = r.getInt("sample")
        val expected = png("$name-$i")
        fun onScreen(draw: (Canvas, Float, Float) -> Unit) = render(expected.width, expected.height) {
          it.translate(-region.left.toFloat() / sample, -region.top.toFloat() / sample)
          draw(it, source.width.toFloat() / sample, source.height.toFloat() / sample)
        }

        took()
        val detail = source.decode(region, sample)
        val time = took()
        assertEquals(Bitmap.Config.HARDWARE, detail.bitmap.config)
        val sharp = difference(onScreen { canvas, w, h -> detail.draw(canvas, w, h) }, expected)
        val soft = difference(onScreen { canvas, w, h ->
          canvas.drawBitmap(reduced, null, RectF(0f, 0f, w, h), Paint(Paint.FILTER_BITMAP_FLAG))
        }, expected)

        val gain = detail.bitmap.gainmap ?: error("$name $i lost its HDR data")
        assertTrue("$name $i: brightness range", gain.ratioMax[0] > 4)
        val gainDifference = gainDifference(
          gain.gainmapContents.copy(Bitmap.Config.ARGB_8888, false),
          png("$name-$i-gain"),
          if (source.width % 4 == 0 && source.height % 4 == 0) 0 else 1
        )
        say("$name $region /$sample decoded in $time, difference $sharp (reduced photo: $soft), HDR data $gainDifference")
        assertTrue("$name $i: shows the right pixels ($sharp)", sharp < 3)
        assertTrue("$name $i: sharper than the reduced photo ($sharp, $soft)", sample > 1 || sharp * 3 < soft)
        assertTrue("$name $i: HDR data in place ($gainDifference)", gainDifference < 6)
        detail.bitmap.recycle()
      }
    }
  }

  /** Whether this Android reads HDR data at all, with a photo it wrote itself. */
  @Test
  fun androidsOwnPhoto() {
    val photo = Bitmap.createBitmap(1024, 768, Bitmap.Config.ARGB_8888)
    photo.gainmap = android.graphics.Gainmap(Bitmap.createBitmap(256, 192, Bitmap.Config.ARGB_8888))
    val file = java.io.ByteArrayOutputStream().also { photo.compress(Bitmap.CompressFormat.JPEG, 90, it) }.toByteArray()
    val text = String(file, Charsets.ISO_8859_1)
    Regex("<x:xmpmeta.*?</x:xmpmeta>", RegexOption.DOT_MATCHES_ALL).findAll(text).forEach { say(it.value.replace("\n", " ")) }
    val decoded = ImageDecoder.decodeBitmap(ImageDecoder.createSource(ByteBuffer.wrap(file)))
    say("own photo: ${file.size} bytes, HDR ${decoded.hasGainmap()}")
    assertTrue(decoded.hasGainmap())
    probe("own", file)
  }

  /** Which ways of decoding keep the HDR data. */
  private fun probe(name: String, file: ByteArray) {
    fun decode(setup: (ImageDecoder, Size) -> Unit) = runCatching {
      ImageDecoder.decodeBitmap(ImageDecoder.createSource(ByteBuffer.wrap(file))) { decoder, info, _ ->
        decoder.allocator = ImageDecoder.ALLOCATOR_SOFTWARE
        setup(decoder, info.size)
      }.hasGainmap()
    }.getOrElse { it.toString() }
    fun options(sample: Int) = BitmapFactory.Options().apply { inSampleSize = sample }
    val region = android.graphics.BitmapRegionDecoder.newInstance(file, 0, file.size)
    val all = Rect(0, 0, region.width, region.height)
    say(
      "probe $name: whole ${decode { _, _ -> }}, half ${decode { d, s -> d.setTargetSize(s.width / 2, s.height / 2) }}, " +
        "0.4 ${decode { d, s -> d.setTargetSize(s.width * 2 / 5, s.height * 2 / 5) }}, " +
        "sample 2 ${decode { d, _ -> d.setTargetSampleSize(2) }}, " +
        "factory whole ${BitmapFactory.decodeByteArray(file, 0, file.size, options(1)).hasGainmap()}, " +
        "factory sample 2 ${BitmapFactory.decodeByteArray(file, 0, file.size, options(2)).hasGainmap()}, " +
        "region sample 2 ${region.decodeRegion(all, options(2)).hasGainmap()}"
    )
    region.recycle()
  }

  @Test
  fun smallPhotos() {
    for (name in arrayOf("small-gray", "small-color")) probe(name, File(dir, "photos/$name.jpg").readBytes())
  }

  @Test
  fun photos() {
    val photos = JSONArray(File(dir, "photos/photos.json").readText())
    val failures = (0 until photos.length()).mapNotNull { i ->
      runCatching { check(photos.getJSONObject(i)) }.exceptionOrNull()?.also { Log.e("FORKHDR", "failed", it) }
    }
    if (failures.isNotEmpty()) throw AssertionError(failures.joinToString("\n") { it.toString() })
  }

  @Test
  fun aBigPartOfAPhoto() {
    // What a 1440 x 3120 screen needs at the zoom where the full detail starts.
    ForkHdrSource(ParcelFileDescriptor.open(File(dir, "photos/mp50-6.jpg"), ParcelFileDescriptor.MODE_READ_ONLY)).use {
      for (top in intArrayOf(0, 1920)) {
        val start = SystemClock.elapsedRealtime()
        val detail = it.decode(Rect(1600, top, 1600 + 2880, top + 6240), 1)
        say("18 MP part from $top decoded in ${SystemClock.elapsedRealtime() - start} ms")
        render(1440, 3120) { canvas -> detail.draw(canvas, 6120f / 2, 8160f / 2) }
        detail.bitmap.recycle()
      }
    }
  }

  @Test
  fun aDownloadedPhoto() {
    val bytes = File(dir, "photos/mp50-6.jpg").readBytes()
    val buffer = ByteBuffer.allocateDirect(bytes.size)
    buffer.put(bytes)
    buffer.flip()
    val start = SystemClock.elapsedRealtime()
    ForkHdrSource.of(buffer).use {
      say("downloaded photo opened in ${SystemClock.elapsedRealtime() - start} ms")
      assertEquals(6120, it.width)
      assertTrue(it.decode(Rect(0, 0, 1280, 960), 1).bitmap.hasGainmap())
    }
  }
}
