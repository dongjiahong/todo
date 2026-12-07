package com.lele.navigator.ui.components

import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.util.LruCache
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import java.io.File

/**
 * Memory-bounded, downsampling thumbnail cache for Android.
 * Prevents full-resolution BitmapFactory decoding and GC thrashing during LazyColumn scrolling.
 */
object ThumbnailCache {
    private val maxKb: Int = ((Runtime.getRuntime().maxMemory() / 1024L) / 8L)
        .toInt()
        .coerceIn(8 * 1024, 24 * 1024)

    private val cache = object : LruCache<String, Bitmap>(maxKb) {
        override fun sizeOf(key: String, value: Bitmap): Int {
            return (value.byteCount / 1024).coerceAtLeast(1)
        }
    }

    fun getCached(path: String, reqPx: Int): Bitmap? = cache.get("$path#$reqPx")

    suspend fun loadDownsampled(path: String, reqPx: Int = 160): Bitmap? {
        if (path.isBlank()) return null
        val key = "$path#$reqPx"
        cache.get(key)?.let { return it }
        return withContext(Dispatchers.IO) {
            val file = File(path)
            if (!file.exists()) return@withContext null
            val bounds = BitmapFactory.Options().apply { inJustDecodeBounds = true }
            BitmapFactory.decodeFile(path, bounds)
            val w = bounds.outWidth
            val h = bounds.outHeight
            if (w <= 0 || h <= 0) return@withContext null

            var sample = 1
            while ((w / sample) > reqPx * 2 && (h / sample) > reqPx * 2) {
                sample *= 2
            }
            val opts = BitmapFactory.Options().apply {
                inSampleSize = sample
                inPreferredConfig = Bitmap.Config.RGB_565
            }
            val bmp = runCatching { BitmapFactory.decodeFile(path, opts) }.getOrNull()
            if (bmp != null) {
                cache.put(key, bmp)
            }
            bmp
        }
    }
}
