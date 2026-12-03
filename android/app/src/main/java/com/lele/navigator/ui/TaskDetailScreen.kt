package com.lele.navigator.ui

import android.content.Intent
import android.graphics.BitmapFactory
import android.net.Uri
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.PickVisualMediaRequest
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyRow
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.BasicTextField
import androidx.compose.foundation.text.KeyboardActions
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.SolidColor
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextDecoration
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.compose.ui.window.Dialog
import androidx.compose.ui.window.DialogProperties
import com.lele.navigator.model.DateUtils
import com.lele.navigator.model.ListStyle
import com.lele.navigator.model.NOTES_MAX_LENGTH
import com.lele.navigator.model.TagColors
import com.lele.navigator.model.TagItem
import com.lele.navigator.model.TaskItem
import com.lele.navigator.model.TaskListItem
import com.lele.navigator.model.clampNotes
import com.lele.navigator.ui.components.ReminderCheckbox
import com.lele.navigator.ui.components.ReminderDivider
import com.lele.navigator.ui.components.ReminderPill
import com.lele.navigator.ui.theme.RemindersTheme
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import java.io.File

/**
 * Apple Reminders `(i)` Inspector ModalBottomSheet for Android.
 */
@OptIn(ExperimentalMaterial3Api::class, ExperimentalLayoutApi::class)
@Composable
fun TaskInspectorSheet(
    task: TaskItem,
    state: NavigatorUiState,
    lists: List<TaskListItem>,
    tags: List<TagItem>,
    vm: NavigatorViewModel,
    onDismiss: () -> Unit
) {
    val c = RemindersTheme.colors
    val context = LocalContext.current
    var title by remember(task.id) { mutableStateOf(task.title) }
    var notes by remember(task.id) { mutableStateOf(task.notes) }
    var urlText by remember(task.id) { mutableStateOf(task.url) }
    var newSubtask by remember(task.id) { mutableStateOf("") }
    var showDueSheet by remember { mutableStateOf(false) }
    var previewFile by remember { mutableStateOf<String?>(null) }

    val photoPicker = rememberLauncherForActivityResult(
        contract = ActivityResultContracts.PickVisualMedia()
    ) { uri ->
        if (uri != null) {
            runCatching {
                context.contentResolver.openInputStream(uri)?.use { it.readBytes() }
            }.getOrNull()?.let { bytes ->
                vm.attachImage(task.id, bytes, "jpg")
            }
        }
    }

    ModalBottomSheet(
        onDismissRequest = onDismiss,
        containerColor = c.hubBackground,
        shape = RoundedCornerShape(topStart = 22.dp, topEnd = 22.dp),
        dragHandle = { SheetDragHandle() }
    ) {
        Column(
            modifier = Modifier
                .fillMaxWidth()
                .verticalScroll(rememberScrollState())
                .imePadding()
                .navigationBarsPadding()
                .padding(horizontal = 16.dp, vertical = 6.dp),
            verticalArrangement = Arrangement.spacedBy(12.dp)
        ) {
            // Header bar
            Row(
                verticalAlignment = Alignment.CenterVertically,
                modifier = Modifier.fillMaxWidth()
            ) {
                Text("详细信息", fontSize = 18.sp, fontWeight = FontWeight.Bold, color = c.inkPrimary)
                Spacer(Modifier.weight(1f))
                Text(
                    text = "完成",
                    fontSize = 15.5.sp,
                    fontWeight = FontWeight.SemiBold,
                    color = c.accentBlue,
                    modifier = Modifier
                        .clip(RoundedCornerShape(8.dp))
                        .clickable(onClick = onDismiss)
                        .padding(horizontal = 8.dp, vertical = 4.dp)
                )
            }

            // Card 1: Title, Notes, URL
            Column(
                modifier = Modifier
                    .fillMaxWidth()
                    .clip(RoundedCornerShape(14.dp))
                    .background(c.cardSurface)
                    .padding(14.dp),
                verticalArrangement = Arrangement.spacedBy(10.dp)
            ) {
                BasicTextField(
                    value = title,
                    onValueChange = { valNext ->
                        title = valNext
                        vm.updateTask(task.id, debounced = true) { t, now ->
                            t.copy(title = valNext, stamps = t.stamps + ("title" to now))
                        }
                    },
                    textStyle = TextStyle(color = c.inkPrimary, fontSize = 17.sp, fontWeight = FontWeight.SemiBold),
                    cursorBrush = SolidColor(c.accentBlue),
                    modifier = Modifier.fillMaxWidth(),
                    decorationBox = { inner ->
                        if (title.isEmpty()) Text("标题", color = c.inkTertiary, fontSize = 17.sp)
                        inner()
                    }
                )
                ReminderDivider()
                Column(Modifier.fillMaxWidth()) {
                    BasicTextField(
                        value = notes,
                        onValueChange = { valNext ->
                            val capped = clampNotes(valNext)
                            notes = capped
                            vm.updateTask(task.id, debounced = true) { t, now ->
                                t.copy(notes = capped, stamps = t.stamps + ("notes" to now))
                            }
                        },
                        textStyle = TextStyle(color = c.inkSecondary, fontSize = 14.5.sp),
                        cursorBrush = SolidColor(c.accentBlue),
                        modifier = Modifier
                            .fillMaxWidth()
                            .heightIn(min = 44.dp),
                        decorationBox = { inner ->
                            if (notes.isEmpty()) Text("备注", color = c.inkTertiary, fontSize = 14.5.sp)
                            inner()
                        }
                    )
                    val noteCount = notes.codePointCount(0, notes.length)
                    if (noteCount >= 800) {
                        Text(
                            text = "$noteCount/$NOTES_MAX_LENGTH",
                            fontSize = 11.sp,
                            color = if (noteCount >= NOTES_MAX_LENGTH) c.danger else c.inkTertiary,
                            modifier = Modifier
                                .fillMaxWidth()
                                .padding(top = 3.dp),
                            textAlign = TextAlign.End
                        )
                    }
                }
                ReminderDivider()
                Row(verticalAlignment = Alignment.CenterVertically) {
                    BasicTextField(
                        value = urlText,
                        onValueChange = { valNext ->
                            urlText = valNext
                            vm.updateTask(task.id, debounced = true) { t, now ->
                                t.copy(url = valNext.trim(), stamps = t.stamps + ("url" to now))
                            }
                        },
                        singleLine = true,
                        textStyle = TextStyle(color = c.accentBlue, fontSize = 14.sp),
                        cursorBrush = SolidColor(c.accentBlue),
                        modifier = Modifier.weight(1f),
                        decorationBox = { inner ->
                            if (urlText.isEmpty()) Text("URL", color = c.inkTertiary, fontSize = 14.sp)
                            inner()
                        }
                    )
                    if (urlText.isNotBlank()) {
                        IconButton(
                            onClick = {
                                val raw = urlText.trim()
                                val uri = Uri.parse(if (raw.contains("://")) raw else "https://$raw")
                                runCatching { context.startActivity(Intent(Intent.ACTION_VIEW, uri)) }
                            },
                            modifier = Modifier.size(30.dp)
                        ) {
                            Icon(Icons.Rounded.OpenInNew, contentDescription = "打开链接", tint = c.accentBlue, modifier = Modifier.size(18.dp))
                        }
                    }
                }
            }

            // Card 2: Date/Time & Flag
            Column(
                modifier = Modifier
                    .fillMaxWidth()
                    .clip(RoundedCornerShape(14.dp))
                    .background(c.cardSurface)
            ) {
                Row(
                    verticalAlignment = Alignment.CenterVertically,
                    modifier = Modifier
                        .fillMaxWidth()
                        .clickable { showDueSheet = true }
                        .padding(horizontal = 14.dp, vertical = 12.dp)
                ) {
                    IconBox(Icons.Rounded.CalendarToday, c.scheduledRed)
                    Spacer(Modifier.width(12.dp))
                    Column(Modifier.weight(1f)) {
                        Text("日期与时间", fontSize = 15.sp, color = c.inkPrimary)
                        val label = DateUtils.dueLabel(task.dueAt, task.isDone)?.first
                        if (label != null) {
                            Text(
                                text = label + repeatLabel(task.repeatRule),
                                fontSize = 12.5.sp,
                                color = c.accentBlue
                            )
                        }
                    }
                    Icon(Icons.Rounded.ChevronRight, contentDescription = null, tint = c.inkTertiary)
                }

                ReminderDivider(insetStart = 54.dp)

                Row(
                    verticalAlignment = Alignment.CenterVertically,
                    modifier = Modifier
                        .fillMaxWidth()
                        .padding(horizontal = 14.dp, vertical = 8.dp)
                ) {
                    IconBox(Icons.Rounded.Flag, c.flaggedOrange)
                    Spacer(Modifier.width(12.dp))
                    Text("旗标", fontSize = 15.sp, color = c.inkPrimary, modifier = Modifier.weight(1f))
                    Switch(
                        checked = task.flagged,
                        onCheckedChange = { vm.toggleFlag(task.id) }
                    )
                }
            }

            // Card 3: Priority & List Picker
            Column(
                modifier = Modifier
                    .fillMaxWidth()
                    .clip(RoundedCornerShape(14.dp))
                    .background(c.cardSurface)
                    .padding(14.dp),
                verticalArrangement = Arrangement.spacedBy(12.dp)
            ) {
                Text("优先级", fontSize = 14.sp, fontWeight = FontWeight.SemiBold, color = c.inkSecondary)
                Row(horizontalArrangement = Arrangement.spacedBy(8.dp), modifier = Modifier.fillMaxWidth()) {
                    listOf(0 to "无", 1 to "低 !", 2 to "中 !!", 3 to "高 !!!").forEach { (p, lbl) ->
                        val active = task.priority == p
                        Box(
                            modifier = Modifier
                                .weight(1f)
                                .clip(RoundedCornerShape(9.dp))
                                .background(if (active) c.accentBlue else c.subtleFill)
                                .clickable { vm.setPriority(task.id, p) }
                                .padding(vertical = 8.dp),
                            contentAlignment = Alignment.Center
                        ) {
                            Text(
                                text = lbl,
                                fontSize = 13.sp,
                                fontWeight = if (active) FontWeight.SemiBold else FontWeight.Medium,
                                color = if (active) Color.White else c.inkPrimary
                            )
                        }
                    }
                }

                ReminderDivider()

                Text("列表", fontSize = 14.sp, fontWeight = FontWeight.SemiBold, color = c.inkSecondary)
                FlowRow(
                    horizontalArrangement = Arrangement.spacedBy(8.dp),
                    verticalArrangement = Arrangement.spacedBy(8.dp)
                ) {
                    lists.forEach { list ->
                        val active = task.effectiveListId == list.id
                        val lColor = ListStyle.colorFor(list.color)
                        ReminderPill(
                            text = list.name,
                            textColor = if (active) Color.White else c.inkPrimary,
                            backgroundColor = if (active) lColor else c.subtleFill,
                            dotColor = if (active) Color.White else lColor,
                            onClick = { vm.moveTaskToList(task.id, list.id) }
                        )
                    }
                }
            }

            // Card 4: Tags
            if (tags.isNotEmpty()) {
                Column(
                    modifier = Modifier
                        .fillMaxWidth()
                        .clip(RoundedCornerShape(14.dp))
                        .background(c.cardSurface)
                        .padding(14.dp),
                    verticalArrangement = Arrangement.spacedBy(10.dp)
                ) {
                    Text("标签", fontSize = 14.sp, fontWeight = FontWeight.SemiBold, color = c.inkSecondary)
                    FlowRow(
                        horizontalArrangement = Arrangement.spacedBy(8.dp),
                        verticalArrangement = Arrangement.spacedBy(8.dp)
                    ) {
                        tags.forEach { tag ->
                            val on = task.tagIds.contains(tag.id)
                            val col = TagColors.colorFor(tag.hue)
                            ReminderPill(
                                text = "#${tag.label}",
                                textColor = if (on) Color.White else col,
                                backgroundColor = if (on) col else col.copy(alpha = 0.14f),
                                onClick = {
                                    vm.updateTask(task.id) { cur, now ->
                                        val next = if (cur.tagIds.contains(tag.id)) cur.tagIds - tag.id else cur.tagIds + tag.id
                                        cur.copy(tagIds = next, stamps = cur.stamps + ("tagIds" to now))
                                    }
                                }
                            )
                        }
                    }
                }
            }

            // Card 5: Tree Subtasks (parentId)
            val childTasks = remember(state.tasks, task.id) {
                state.liveTasks.filter { it.effectiveParentId == task.id }.sortedBy { it.rank }
            }
            if (task.effectiveParentId == null) {
                Column(
                    modifier = Modifier
                        .fillMaxWidth()
                        .clip(RoundedCornerShape(14.dp))
                        .background(c.cardSurface)
                        .padding(14.dp),
                    verticalArrangement = Arrangement.spacedBy(8.dp)
                ) {
                    Row(verticalAlignment = Alignment.CenterVertically) {
                        Text("子任务", fontSize = 14.sp, fontWeight = FontWeight.SemiBold, color = c.inkSecondary)
                        if (childTasks.isNotEmpty()) {
                            Spacer(Modifier.width(6.dp))
                            Text(
                                "${childTasks.count { it.isDone }}/${childTasks.size}",
                                fontSize = 12.sp,
                                color = c.inkTertiary
                            )
                        }
                    }

                    childTasks.forEach { child ->
                        Row(verticalAlignment = Alignment.CenterVertically) {
                            ReminderCheckbox(
                                checked = child.isDone,
                                size = 18.dp,
                                onCheckedChange = { vm.toggleComplete(child.id) }
                            )
                            Text(
                                text = child.title.ifBlank { "未命名子任务" },
                                fontSize = 14.5.sp,
                                color = if (child.isDone) c.inkSecondary else c.inkPrimary,
                                textDecoration = if (child.isDone) TextDecoration.LineThrough else TextDecoration.None,
                                modifier = Modifier.weight(1f)
                            )
                            IconButton(
                                onClick = { vm.deleteTask(child.id) },
                                modifier = Modifier.size(28.dp)
                            ) {
                                Icon(Icons.Rounded.Close, contentDescription = "删除子任务", tint = c.inkTertiary, modifier = Modifier.size(16.dp))
                            }
                        }
                    }

                    Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                        Icon(Icons.Rounded.Add, contentDescription = null, tint = c.accentBlue, modifier = Modifier.size(18.dp))
                        BasicTextField(
                            value = newSubtask,
                            onValueChange = { newSubtask = it },
                            singleLine = true,
                            textStyle = TextStyle(color = c.inkPrimary, fontSize = 14.5.sp),
                            cursorBrush = SolidColor(c.accentBlue),
                            keyboardOptions = KeyboardOptions(imeAction = ImeAction.Done),
                            keyboardActions = KeyboardActions(onDone = {
                                if (newSubtask.isNotBlank()) {
                                    vm.createInlineTask(
                                        listId = task.effectiveListId,
                                        parentId = task.id,
                                        title = newSubtask,
                                        focusInline = false
                                    )
                                    newSubtask = ""
                                }
                            }),
                            modifier = Modifier.weight(1f),
                            decorationBox = { inner ->
                                if (newSubtask.isEmpty()) Text("添加子任务…", color = c.inkTertiary, fontSize = 14.5.sp)
                                inner()
                            }
                        )
                        if (newSubtask.isNotBlank()) {
                            Text(
                                text = "添加",
                                fontSize = 13.5.sp,
                                fontWeight = FontWeight.SemiBold,
                                color = c.accentBlue,
                                modifier = Modifier.clickable {
                                    vm.createInlineTask(
                                        listId = task.effectiveListId,
                                        parentId = task.id,
                                        title = newSubtask,
                                        focusInline = false
                                    )
                                    newSubtask = ""
                                }
                            )
                        }
                    }
                }
            }

            // Card 6: Images
            Column(
                modifier = Modifier
                    .fillMaxWidth()
                    .clip(RoundedCornerShape(14.dp))
                    .background(c.cardSurface)
                    .padding(14.dp),
                verticalArrangement = Arrangement.spacedBy(10.dp)
            ) {
                Row(
                    verticalAlignment = Alignment.CenterVertically,
                    modifier = Modifier
                        .fillMaxWidth()
                        .clickable {
                            photoPicker.launch(PickVisualMediaRequest(ActivityResultContracts.PickVisualMedia.ImageOnly))
                        }
                ) {
                    Icon(Icons.Rounded.AddPhotoAlternate, contentDescription = null, tint = c.accentBlue, modifier = Modifier.size(20.dp))
                    Spacer(Modifier.width(8.dp))
                    Text("添加图像…", fontSize = 15.sp, color = c.accentBlue, fontWeight = FontWeight.Medium)
                }

                if (task.attachments.isNotEmpty()) {
                    LazyRow(horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                        items(task.attachments, key = { it }) { name ->
                            val path = remember(name) { vm.assetPath(name) }
                            val bmp by produceState<android.graphics.Bitmap?>(initialValue = null, path) {
                                value = withContext(Dispatchers.IO) {
                                    if (path.isNotBlank() && File(path).exists()) BitmapFactory.decodeFile(path) else null
                                }
                            }
                            Box(modifier = Modifier.size(72.dp)) {
                                if (bmp != null) {
                                    Image(
                                        bitmap = bmp!!.asImageBitmap(),
                                        contentDescription = null,
                                        contentScale = ContentScale.Crop,
                                        modifier = Modifier
                                            .fillMaxSize()
                                            .clip(RoundedCornerShape(10.dp))
                                            .clickable { previewFile = path }
                                    )
                                }
                                Box(
                                    modifier = Modifier
                                        .align(Alignment.TopEnd)
                                        .size(20.dp)
                                        .clip(CircleShape)
                                        .background(Color.Black.copy(alpha = 0.6f))
                                        .clickable { vm.removeAttachment(task.id, name) },
                                    contentAlignment = Alignment.Center
                                ) {
                                    Icon(Icons.Rounded.Close, contentDescription = "删除图片", tint = Color.White, modifier = Modifier.size(13.dp))
                                }
                            }
                        }
                    }
                }
            }

            DateUtils.createdLabel(task.createdAt)?.let { created ->
                Text(
                    text = "创建于 $created",
                    fontSize = 11.5.sp,
                    color = c.inkTertiary,
                    modifier = Modifier.fillMaxWidth(),
                    textAlign = TextAlign.Center
                )
            }

            // Delete Button
            Button(
                onClick = {
                    vm.deleteTask(task.id)
                    onDismiss()
                },
                colors = ButtonDefaults.buttonColors(
                    containerColor = c.dangerSoft,
                    contentColor = c.danger
                ),
                shape = RoundedCornerShape(12.dp),
                modifier = Modifier
                    .fillMaxWidth()
                    .height(46.dp)
            ) {
                Icon(Icons.Rounded.DeleteOutline, contentDescription = null, modifier = Modifier.size(18.dp))
                Spacer(Modifier.width(6.dp))
                Text("删除提醒事项", fontSize = 15.sp, fontWeight = FontWeight.SemiBold)
            }

            Spacer(Modifier.height(12.dp))
        }
    }

    if (showDueSheet) {
        DueDateSheet(
            currentDue = task.dueAt,
            currentRepeat = task.repeatRule,
            onApply = { newDue, newRepeat ->
                vm.updateTask(task.id) { cur, now ->
                    cur.copy(
                        dueAt = newDue,
                        repeatRule = if (newDue == null) null else newRepeat,
                        stamps = cur.stamps + ("dueAt" to now) + ("repeatRule" to now)
                    )
                }
            },
            onDismiss = { showDueSheet = false }
        )
    }

    previewFile?.let { path ->
        com.lele.navigator.ui.components.ZoomableImageDialog(
            imagePath = path,
            onDismiss = { previewFile = null }
        )
    }
}

@Composable
private fun IconBox(icon: androidx.compose.ui.graphics.vector.ImageVector, bg: Color) {
    Box(
        modifier = Modifier
            .size(28.dp)
            .clip(RoundedCornerShape(7.dp))
            .background(bg),
        contentAlignment = Alignment.Center
    ) {
        Icon(icon, contentDescription = null, tint = Color.White, modifier = Modifier.size(16.dp))
    }
}

private fun repeatLabel(rule: String?): String = when (rule) {
    "daily" -> " · 每天"
    "weekdays" -> " · 工作日"
    "weekly" -> " · 每周"
    "monthly" -> " · 每月"
    "yearly" -> " · 每年"
    else -> ""
}
