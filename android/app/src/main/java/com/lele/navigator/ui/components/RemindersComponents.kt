package com.lele.navigator.ui.components

import android.graphics.BitmapFactory
import androidx.compose.animation.animateColorAsState
import androidx.compose.animation.core.Spring
import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.animation.core.spring
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.gestures.detectTapGestures
import androidx.compose.foundation.gestures.detectTransformGestures
import androidx.compose.foundation.interaction.MutableInteractionSource
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.ChevronLeft
import androidx.compose.material.icons.rounded.ChevronRight
import androidx.compose.material.icons.rounded.Close
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.Icon
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableFloatStateOf
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.scale
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.StrokeCap
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.hapticfeedback.HapticFeedbackType
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.LocalHapticFeedback
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.compose.ui.window.Dialog
import androidx.compose.ui.window.DialogProperties
import com.lele.navigator.model.SyncStatus
import com.lele.navigator.ui.theme.RemindersTheme
import java.text.SimpleDateFormat
import java.util.Date
import java.util.Locale

/**
 * Apple Reminders circular checkbox (empty ring when unchecked, inner filled dot + colored ring when checked).
 */
@Composable
fun ReminderCheckbox(
    checked: Boolean,
    onCheckedChange: () -> Unit,
    modifier: Modifier = Modifier,
    tint: Color? = null,
    size: Dp = 19.dp
) {
    val c = RemindersTheme.colors
    val activeTint = tint ?: c.accentBlue
    val haptic = LocalHapticFeedback.current

    val borderColor by animateColorAsState(
        targetValue = if (checked) activeTint else c.checkboxBorder,
        label = "cbBorder"
    )
    val scale by animateFloatAsState(
        targetValue = if (checked) 1f else 0.98f,
        animationSpec = spring(
            dampingRatio = Spring.DampingRatioMediumBouncy,
            stiffness = Spring.StiffnessMedium
        ),
        label = "cbScale"
    )

    Box(
        modifier = modifier
            .size(32.dp)
            .clickable(
                interactionSource = remember { MutableInteractionSource() },
                indication = null
            ) {
                haptic.performHapticFeedback(HapticFeedbackType.LongPress)
                onCheckedChange()
            },
        contentAlignment = Alignment.Center
    ) {
        Box(
            modifier = Modifier
                .size(size)
                .scale(scale)
                .clip(CircleShape)
                .border(width = 1.5.dp, color = borderColor, shape = CircleShape),
            contentAlignment = Alignment.Center
        ) {
            if (checked) {
                Box(
                    modifier = Modifier
                        .size(size - 6.dp)
                        .clip(CircleShape)
                        .background(activeTint)
                )
            }
        }
    }
}

/**
 * Tiny circular progress pie/ring for tree subtask progress.
 */
@Composable
fun MiniProgressRing(
    done: Int,
    total: Int,
    modifier: Modifier = Modifier
) {
    val c = RemindersTheme.colors
    val fraction = if (total > 0) (done.toFloat() / total.toFloat()).coerceIn(0f, 1f) else 0f
    val trackColor = c.checkboxBorder.copy(alpha = 0.6f)
    val fillColor = if (done == total && total > 0) c.successGreen else c.accentBlue

    Canvas(modifier = modifier.size(11.dp)) {
        val stroke = 1.5.dp.toPx()
        drawCircle(
            color = trackColor,
            style = Stroke(width = stroke)
        )
        if (fraction > 0f) {
            drawArc(
                color = fillColor,
                startAngle = -90f,
                sweepAngle = 360f * fraction,
                useCenter = false,
                style = Stroke(width = stroke, cap = StrokeCap.Round)
            )
        }
    }
}

/**
 * Compact pill badge used across task rows, inspector sheets, and capture sheets.
 */
@Composable
fun ReminderPill(
    text: String,
    textColor: Color,
    backgroundColor: Color,
    modifier: Modifier = Modifier,
    icon: ImageVector? = null,
    dotColor: Color? = null,
    onClick: (() -> Unit)? = null
) {
    val shape = RoundedCornerShape(7.dp)
    val base = modifier
        .clip(shape)
        .background(backgroundColor)
        .let { if (onClick != null) it.clickable(onClick = onClick) else it }
        .padding(horizontal = 7.dp, vertical = 3.5.dp)

    Row(
        modifier = base,
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(3.5.dp)
    ) {
        if (dotColor != null) {
            Box(
                Modifier
                    .size(5.5.dp)
                    .clip(CircleShape)
                    .background(dotColor)
            )
        }
        if (icon != null) {
            Icon(
                imageVector = icon,
                contentDescription = null,
                tint = textColor,
                modifier = Modifier.size(11.5.dp)
            )
        }
        Text(
            text = text,
            color = textColor,
            fontSize = 11.5.sp,
            fontWeight = FontWeight.Medium,
            lineHeight = 14.sp
        )
    }
}

/**
 * Hairline inset divider matching Apple Reminders rhythm.
 */
/**
 * Compact live sync status pill shared between the main task list bar and the navigation drawer.
 * Reflects both LAN peer sync and Cloudflare R2 cloud sync states.
 */
@Composable
fun SyncStatusPill(
    syncStatus: SyncStatus,
    isSyncing: Boolean,
    containerColor: Color,
    onClick: () -> Unit,
    modifier: Modifier = Modifier
) {
    val c = RemindersTheme.colors
    val activeSyncing = isSyncing || (syncStatus.cloud?.syncing == true)
    val onlinePaired = syncStatus.pairedPeers.count { it.online }
    val cloudEnabled = syncStatus.cloud?.enabled == true
    val latestSyncedAt = maxOf(syncStatus.syncedAt, syncStatus.cloud?.syncedAt ?: 0L)

    val (dotColor, syncText) = when {
        activeSyncing -> c.accentBlue to "同步中…"
        !syncStatus.lastError.isNullOrBlank() -> c.danger to "同步异常"
        cloudEnabled && !syncStatus.cloud?.lastError.isNullOrBlank() -> c.danger to "云同步异常"
        syncStatus.pairedPeers.isNotEmpty() || cloudEnabled -> {
            if (latestSyncedAt > 0L) {
                val timeStr = remember(latestSyncedAt) {
                    SimpleDateFormat("HH:mm", Locale.getDefault()).format(Date(latestSyncedAt))
                }
                when {
                    onlinePaired > 0 -> c.successGreen to "已同步 · $timeStr"
                    cloudEnabled -> c.successGreen to "云端已同步 · $timeStr"
                    else -> c.successGreen.copy(alpha = 0.72f) to "已同步 · $timeStr"
                }
            } else if (onlinePaired > 0) {
                c.successGreen to "$onlinePaired 台在线"
            } else if (cloudEnabled) {
                c.accentBlue to "云同步就绪"
            } else {
                c.inkTertiary to "已配对 · 离线"
            }
        }
        syncStatus.discoveredPeers.isNotEmpty() -> c.flaggedOrange to "发现 ${syncStatus.discoveredPeers.size} 台设备"
        else -> (if (syncStatus.running) c.accentBlue else c.inkTertiary) to "未配对"
    }

    Row(
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(5.dp),
        modifier = modifier
            .clip(RoundedCornerShape(14.dp))
            .background(containerColor)
            .clickable(onClick = onClick)
            .padding(horizontal = 9.dp, vertical = 4.dp)
    ) {
        if (activeSyncing) {
            CircularProgressIndicator(
                strokeWidth = 1.6.dp,
                color = c.accentBlue,
                modifier = Modifier.size(11.dp)
            )
        } else {
            Box(
                Modifier
                    .size(6.5.dp)
                    .clip(CircleShape)
                    .background(dotColor)
            )
        }
        Text(
            text = syncText,
            fontSize = 11.5.sp,
            color = c.inkPrimary,
            fontWeight = FontWeight.Medium,
            maxLines = 1,
            overflow = TextOverflow.Ellipsis,
            style = androidx.compose.ui.text.TextStyle(fontFeatureSettings = "tnum")
        )
    }
}

@Composable
fun ReminderDivider(
    insetStart: Dp = 0.dp,
    modifier: Modifier = Modifier
) {
    val c = RemindersTheme.colors
    Box(
        modifier = modifier
            .fillMaxWidth()
            .padding(start = insetStart)
            .height(0.6.dp)
            .background(c.divider)
    )
}

/**
 * Full-screen zoomable & pannable image preview dialog (pinch-to-zoom, double-tap, +/- controls).
 */
@Composable
fun ZoomableImageDialog(
    imagePath: String,
    onDismiss: () -> Unit
) {
    ZoomableImageDialog(
        imagePaths = listOf(imagePath),
        initialIndex = 0,
        onDismiss = onDismiss
    )
}

@Composable
fun ZoomableImageDialog(
    imagePaths: List<String>,
    initialIndex: Int = 0,
    onDismiss: () -> Unit
) {
    if (imagePaths.isEmpty()) return
    var currentIndex by remember(imagePaths, initialIndex) {
        mutableIntStateOf(initialIndex.coerceIn(0, imagePaths.lastIndex))
    }
    val activePath = imagePaths[currentIndex]
    val bmp = remember(activePath) { BitmapFactory.decodeFile(activePath) } ?: return
    var scale by remember(activePath) { mutableFloatStateOf(1f) }
    var offset by remember(activePath) { mutableStateOf(Offset.Zero) }

    Dialog(
        onDismissRequest = onDismiss,
        properties = DialogProperties(usePlatformDefaultWidth = false)
    ) {
        Box(
            modifier = Modifier
                .fillMaxSize()
                .background(Color.Black.copy(alpha = 0.94f))
                .pointerInput(activePath) {
                    detectTapGestures(
                        onDoubleTap = {
                            if (scale > 1.2f) {
                                scale = 1f
                                offset = Offset.Zero
                            } else {
                                scale = 2.5f
                            }
                        }
                    )
                }
                .pointerInput(activePath) {
                    detectTransformGestures { _, pan, zoom, _ ->
                        val nextScale = (scale * zoom).coerceIn(1f, 5f)
                        scale = nextScale
                        offset = if (nextScale <= 1.02f) Offset.Zero else offset + pan
                    }
                },
            contentAlignment = Alignment.Center
        ) {
            Image(
                bitmap = bmp.asImageBitmap(),
                contentDescription = null,
                contentScale = ContentScale.Fit,
                modifier = Modifier
                    .fillMaxSize()
                    .graphicsLayer(
                        scaleX = scale,
                        scaleY = scale,
                        translationX = offset.x,
                        translationY = offset.y
                    )
            )

            if (imagePaths.size > 1) {
                Box(
                    modifier = Modifier
                        .align(Alignment.TopStart)
                        .statusBarsPadding()
                        .padding(16.dp)
                        .clip(RoundedCornerShape(16.dp))
                        .background(Color.White.copy(alpha = 0.16f))
                        .padding(horizontal = 10.dp, vertical = 5.dp)
                ) {
                    Text(
                        text = "${currentIndex + 1} / ${imagePaths.size}",
                        color = Color.White,
                        fontSize = 12.5.sp,
                        fontWeight = FontWeight.SemiBold
                    )
                }

                Box(
                    modifier = Modifier
                        .align(Alignment.CenterStart)
                        .padding(start = 12.dp)
                        .size(38.dp)
                        .clip(CircleShape)
                        .background(Color.White.copy(alpha = 0.18f))
                        .clickable {
                            currentIndex = (currentIndex - 1 + imagePaths.size) % imagePaths.size
                        },
                    contentAlignment = Alignment.Center
                ) {
                    Icon(Icons.Rounded.ChevronLeft, contentDescription = "上一张", tint = Color.White)
                }

                Box(
                    modifier = Modifier
                        .align(Alignment.CenterEnd)
                        .padding(end = 12.dp)
                        .size(38.dp)
                        .clip(CircleShape)
                        .background(Color.White.copy(alpha = 0.18f))
                        .clickable {
                            currentIndex = (currentIndex + 1) % imagePaths.size
                        },
                    contentAlignment = Alignment.Center
                ) {
                    Icon(Icons.Rounded.ChevronRight, contentDescription = "下一张", tint = Color.White)
                }
            }

            Box(
                modifier = Modifier
                    .align(Alignment.TopEnd)
                    .statusBarsPadding()
                    .padding(16.dp)
                    .size(36.dp)
                    .clip(CircleShape)
                    .background(Color.White.copy(alpha = 0.16f))
                    .clickable(onClick = onDismiss),
                contentAlignment = Alignment.Center
            ) {
                Icon(
                    imageVector = Icons.Rounded.Close,
                    contentDescription = "关闭",
                    tint = Color.White,
                    modifier = Modifier.size(20.dp)
                )
            }

            Row(
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(12.dp),
                modifier = Modifier
                    .align(Alignment.BottomCenter)
                    .navigationBarsPadding()
                    .padding(bottom = 24.dp)
                    .clip(RoundedCornerShape(20.dp))
                    .background(Color.White.copy(alpha = 0.16f))
                    .padding(horizontal = 14.dp, vertical = 8.dp)
            ) {
                Text(
                    text = "－",
                    color = Color.White,
                    fontSize = 16.sp,
                    fontWeight = FontWeight.Bold,
                    modifier = Modifier
                        .clip(CircleShape)
                        .clickable {
                            scale = (scale - 0.5f).coerceAtLeast(1f)
                            if (scale <= 1.02f) offset = Offset.Zero
                        }
                        .padding(horizontal = 6.dp, vertical = 2.dp)
                )
                Text(
                    text = "${(scale * 100).toInt()}%",
                    color = Color.White,
                    fontSize = 13.sp,
                    fontWeight = FontWeight.Medium,
                    modifier = Modifier.clickable {
                        scale = 1f
                        offset = Offset.Zero
                    }
                )
                Text(
                    text = "＋",
                    color = Color.White,
                    fontSize = 16.sp,
                    fontWeight = FontWeight.Bold,
                    modifier = Modifier
                        .clip(CircleShape)
                        .clickable { scale = (scale + 0.5f).coerceAtMost(5f) }
                        .padding(horizontal = 6.dp, vertical = 2.dp)
                )
            }
        }
    }
}
