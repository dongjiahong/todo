package com.lele.navigator.ui

import android.content.Intent
import android.net.Uri
import android.util.Patterns
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.PickVisualMediaRequest
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.animation.AnimatedVisibility
import androidx.compose.animation.fadeIn
import androidx.compose.animation.fadeOut
import androidx.compose.animation.scaleIn
import androidx.compose.animation.scaleOut
import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.interaction.MutableInteractionSource
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.LazyRow
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.BasicTextField
import androidx.compose.foundation.text.KeyboardActions
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.draw.clip
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.SolidColor
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.hapticfeedback.HapticFeedbackType
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalFocusManager
import androidx.compose.ui.platform.LocalHapticFeedback
import androidx.compose.ui.text.LinkAnnotation
import androidx.compose.ui.text.SpanStyle
import androidx.compose.ui.text.TextLinkStyles
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.buildAnnotatedString
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.text.style.TextDecoration
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.lele.navigator.model.DateUtils
import com.lele.navigator.model.ListStyle
import com.lele.navigator.model.QuickTitleParser
import com.lele.navigator.model.TagColors
import com.lele.navigator.model.TaskDisplayRow
import com.lele.navigator.model.TaskItem
import com.lele.navigator.model.clampNotes
import com.lele.navigator.model.previewNotes
import com.lele.navigator.ui.components.MiniProgressRing
import com.lele.navigator.ui.components.ReminderCheckbox
import com.lele.navigator.ui.components.ReminderDivider
import com.lele.navigator.ui.components.ReminderPill
import com.lele.navigator.ui.components.SyncStatusPill
import com.lele.navigator.ui.components.ThumbnailCache
import com.lele.navigator.ui.theme.RemindersTheme
import kotlinx.coroutines.delay

@OptIn(ExperimentalMaterial3Api::class, ExperimentalLayoutApi::class)
@Composable
fun TaskListScreen(
    route: NavRoute,
    state: NavigatorUiState,
    vm: NavigatorViewModel,
    onOpenDrawer: () -> Unit,
    onNavigate: (NavRoute) -> Unit,
    onOpenInspector: (String) -> Unit,
    onOpenSync: () -> Unit
) {
    val c = RemindersTheme.colors
    val context = LocalContext.current
    val focusManager = LocalFocusManager.current
    val haptic = LocalHapticFeedback.current
    var showCompleted by remember(route) { mutableStateOf(false) }
    var showSortMenu by remember { mutableStateOf(false) }
    var dueSheetTaskId by remember { mutableStateOf<String?>(null) }
    var tagSheetTaskId by remember { mutableStateOf<String?>(null) }
    var photoTargetTaskId by remember { mutableStateOf<String?>(null) }
    var previewImages by remember { mutableStateOf<Pair<List<String>, Int>?>(null) }

    val inlinePhotoPicker = rememberLauncherForActivityResult(
        contract = ActivityResultContracts.PickVisualMedia()
    ) { uri ->
        val tid = photoTargetTaskId
        photoTargetTaskId = null
        if (uri != null && tid != null) {
            runCatching {
                context.contentResolver.openInputStream(uri)?.use { it.readBytes() }
            }.getOrNull()?.let { bytes ->
                vm.attachImage(tid, bytes, "jpg")
            }
        }
    }

    fun dismissEditing() {
        if (state.editingTaskId != null) {
            vm.setEditingTask(null)
            focusManager.clearFocus()
        }
    }

    val (pageTitle, titleColor) = when (route) {
        NavRoute.Today -> "今天" to c.accentBlue
        NavRoute.Scheduled -> "计划" to c.scheduledRed
        NavRoute.All -> "全部" to c.inkPrimary
        NavRoute.Flagged -> "旗标" to c.flaggedOrange
        NavRoute.Completed -> "完成" to c.completedGray
        is NavRoute.CustomList -> {
            val l = state.listFor(route.listId)
            l.name to ListStyle.colorFor(l.color)
        }
        NavRoute.AllTags -> "所有标签" to c.inkPrimary
        is NavRoute.Tag -> {
            val t = state.tagFor(route.tagId)
            "#${t?.label ?: "标签"}" to (t?.let { TagColors.colorFor(it.hue) } ?: c.accentBlue)
        }
    }

    val headerRemainingCount: Int? = when (route) {
        NavRoute.Today -> state.todayTasks.size
        NavRoute.Scheduled -> state.scheduledTasks.size
        NavRoute.All -> state.allActiveTasks.size
        NavRoute.Flagged -> state.flaggedTasks.size
        NavRoute.Completed -> null
        is NavRoute.CustomList -> state.activeTasksInList(route.listId).size
        NavRoute.AllTags -> state.allTaggedActiveTasks().size
        is NavRoute.Tag -> state.activeTasksForTag(route.tagId).size
    }

    val completedForSection = remember(route, state.tasks) {
        when (route) {
            NavRoute.All, NavRoute.Completed -> state.completedTasks
            NavRoute.Today -> state.completedTasks.filter { DateUtils.isCompletedToday(it.completedAt) }
            NavRoute.Scheduled -> state.completedTasks.filter { !it.dueAt.isNullOrBlank() }
            NavRoute.Flagged -> state.completedTasks.filter { it.flagged }
            is NavRoute.CustomList -> state.completedTasksInList(route.listId)
            NavRoute.AllTags -> state.completedTasks.filter { it.tagIds.isNotEmpty() }
            is NavRoute.Tag -> state.completedTasks.filter { it.tagIds.contains(route.tagId) }
        }
    }

    fun spawnInlineForRoute(listIdOverride: String? = null, parentId: String? = null) {
        val targetList = listIdOverride ?: when (route) {
            is NavRoute.CustomList -> route.listId
            else -> state.liveLists.first().id
        }
        val defaultDue = if (parentId == null && (route == NavRoute.Today || route == NavRoute.Scheduled)) {
            DateUtils.presetDue(0, 18)
        } else null
        val defaultFlag = parentId == null && route == NavRoute.Flagged
        val defaultTags = if (parentId == null && route is NavRoute.Tag) listOf(route.tagId) else emptyList()
        vm.createInlineTask(
            listId = targetList,
            parentId = parentId,
            dueAt = defaultDue,
            flagged = defaultFlag,
            tagIds = defaultTags,
            focusInline = true
        )
    }

    fun pickPhotoFor(taskId: String) {
        photoTargetTaskId = taskId
        inlinePhotoPicker.launch(PickVisualMediaRequest(ActivityResultContracts.PickVisualMedia.ImageOnly))
    }

    Box(
        modifier = Modifier
            .fillMaxSize()
            .background(c.listBackground)
            .statusBarsPadding()
            .imePadding()
    ) {
        Column(modifier = Modifier.fillMaxSize()) {
            // Top Utility Bar: Drawer Trigger + Live Sync Status + Sort/Filter + Add/Done
            Row(
                verticalAlignment = Alignment.CenterVertically,
                modifier = Modifier
                    .fillMaxWidth()
                    .clickable(
                        interactionSource = remember { MutableInteractionSource() },
                        indication = null
                    ) { dismissEditing() }
                    .padding(horizontal = 8.dp, vertical = 3.dp)
            ) {
                Row(
                    verticalAlignment = Alignment.CenterVertically,
                    modifier = Modifier
                        .clip(RoundedCornerShape(8.dp))
                        .clickable {
                            dismissEditing()
                            onOpenDrawer()
                        }
                        .padding(horizontal = 6.dp, vertical = 5.dp)
                ) {
                    Icon(
                        imageVector = Icons.Rounded.Menu,
                        contentDescription = "打开列表抽屉",
                        tint = c.accentBlue,
                        modifier = Modifier.size(21.dp)
                    )
                    Spacer(Modifier.width(4.dp))
                    Text(
                        text = "列表",
                        fontSize = 14.5.sp,
                        color = c.accentBlue,
                        fontWeight = FontWeight.Medium
                    )
                }

                Spacer(Modifier.width(6.dp))

                SyncStatusPill(
                    syncStatus = state.syncStatus,
                    isSyncing = state.isSyncing,
                    containerColor = c.subtleFill,
                    onClick = {
                        dismissEditing()
                        onOpenSync()
                    },
                    modifier = Modifier.widthIn(max = 165.dp)
                )

                Spacer(Modifier.weight(1f))

                if (state.editingTaskId != null) {
                    Text(
                        text = "完成",
                        fontSize = 15.sp,
                        fontWeight = FontWeight.SemiBold,
                        color = c.accentBlue,
                        modifier = Modifier
                            .clip(RoundedCornerShape(8.dp))
                            .clickable { dismissEditing() }
                            .padding(horizontal = 10.dp, vertical = 4.dp)
                    )
                } else if (route != NavRoute.Completed) {
                    val hasFilter = state.sortOrder != "manual" || state.priorityFilter != null
                    Box(
                        modifier = Modifier
                            .size(32.dp)
                            .clip(CircleShape)
                            .background(if (hasFilter) c.accentBlueSoft else Color.Transparent)
                            .clickable { showSortMenu = true },
                        contentAlignment = Alignment.Center
                    ) {
                        Icon(
                            imageVector = Icons.Rounded.SwapVert,
                            contentDescription = "排序与筛选",
                            tint = if (hasFilter) c.accentBlue else c.inkSecondary,
                            modifier = Modifier.size(20.dp)
                        )
                    }

                    IconButton(
                        onClick = { spawnInlineForRoute() },
                        modifier = Modifier.size(32.dp)
                    ) {
                        Icon(
                            imageVector = Icons.Rounded.Add,
                            contentDescription = "新建提醒事项",
                            tint = c.accentBlue,
                            modifier = Modifier.size(22.dp)
                        )
                    }
                }
            }

            // Title + Remaining Uncompleted Count
            Row(
                verticalAlignment = Alignment.Bottom,
                modifier = Modifier
                    .fillMaxWidth()
                    .clickable(
                        interactionSource = remember { MutableInteractionSource() },
                        indication = null
                    ) { dismissEditing() }
                    .padding(horizontal = 16.dp, vertical = 2.dp)
            ) {
                Text(
                    text = pageTitle,
                    fontSize = 24.sp,
                    fontWeight = FontWeight.Bold,
                    color = titleColor,
                    modifier = Modifier.weight(1f)
                )
                if (headerRemainingCount != null) {
                    Text(
                        text = "$headerRemainingCount",
                        fontSize = 21.sp,
                        fontWeight = FontWeight.Medium,
                        color = titleColor.copy(alpha = 0.8f)
                    )
                }
            }

            // Compact Quick-Switch Pills Bar (今天 / 全部 / 计划 / 旗标)
            Row(
                horizontalArrangement = Arrangement.spacedBy(7.dp),
                verticalAlignment = Alignment.CenterVertically,
                modifier = Modifier
                    .fillMaxWidth()
                    .horizontalScroll(rememberScrollState())
                    .padding(horizontal = 14.dp, vertical = 6.dp)
            ) {
                QuickSwitchPill(
                    label = "今天",
                    count = state.todayTasks.size,
                    tint = c.accentBlue,
                    selected = route == NavRoute.Today
                ) {
                    dismissEditing()
                    onNavigate(NavRoute.Today)
                }
                QuickSwitchPill(
                    label = "全部",
                    count = state.allActiveTasks.size,
                    tint = c.allDark,
                    selected = route == NavRoute.All
                ) {
                    dismissEditing()
                    onNavigate(NavRoute.All)
                }
                QuickSwitchPill(
                    label = "计划",
                    count = state.scheduledTasks.size,
                    tint = c.scheduledRed,
                    selected = route == NavRoute.Scheduled
                ) {
                    dismissEditing()
                    onNavigate(NavRoute.Scheduled)
                }
                QuickSwitchPill(
                    label = "旗标",
                    count = state.flaggedTasks.size,
                    tint = c.flaggedOrange,
                    selected = route == NavRoute.Flagged
                ) {
                    dismissEditing()
                    onNavigate(NavRoute.Flagged)
                }
            }

            // Completed Counter Bar ("N 项完成 • 清除" | "显示 / 隐藏")
            if (completedForSection.isNotEmpty() || route == NavRoute.Completed) {
                Row(
                    verticalAlignment = Alignment.CenterVertically,
                    modifier = Modifier
                        .fillMaxWidth()
                        .padding(horizontal = 16.dp, vertical = 3.dp)
                ) {
                    Text(
                        text = "${completedForSection.size} 项完成",
                        fontSize = 12.sp,
                        color = c.inkSecondary
                    )
                    if (completedForSection.isNotEmpty()) {
                        Text(" • ", fontSize = 12.sp, color = c.inkTertiary)
                        Text(
                            text = "清除",
                            fontSize = 12.sp,
                            color = c.accentBlue,
                            modifier = Modifier
                                .clip(RoundedCornerShape(4.dp))
                                .clickable {
                                    val listFilter = if (route is NavRoute.CustomList) route.listId else null
                                    vm.clearCompleted(listFilter)
                                }
                                .padding(horizontal = 2.dp)
                        )
                    }
                    Spacer(Modifier.weight(1f))
                    if (route != NavRoute.Completed && completedForSection.isNotEmpty()) {
                        Text(
                            text = if (showCompleted) "隐藏" else "显示",
                            fontSize = 12.sp,
                            fontWeight = FontWeight.Medium,
                            color = c.accentBlue,
                            modifier = Modifier
                                .clip(RoundedCornerShape(4.dp))
                                .clickable { showCompleted = !showCompleted }
                                .padding(horizontal = 4.dp, vertical = 2.dp)
                        )
                    }
                }
            }

            ReminderDivider(insetStart = 16.dp)

            // Main Scrollable Reminder Stream with smooth item animations
            LazyColumn(
                modifier = Modifier
                    .weight(1f)
                    .clickable(
                        interactionSource = remember { MutableInteractionSource() },
                        indication = null
                    ) { dismissEditing() },
                contentPadding = PaddingValues(bottom = 96.dp)
            ) {
                when (route) {
                    NavRoute.All -> {
                        state.liveLists.forEach { list ->
                            val listTint = ListStyle.colorFor(list.color)
                            val rows = state.orderedHierarchy(state.activeTasksInList(list.id), includeCompletedChildren = showCompleted)
                            item(key = "hdr_${list.id}") {
                                Text(
                                    text = list.name,
                                    fontSize = 15.sp,
                                    fontWeight = FontWeight.Bold,
                                    color = listTint,
                                    modifier = Modifier
                                        .animateItem()
                                        .padding(start = 16.dp, end = 16.dp, top = 11.dp, bottom = 2.dp)
                                )
                            }
                            items(rows, key = { it.task.id }) { row ->
                                ReminderRow(
                                    row = row,
                                    state = state,
                                    vm = vm,
                                    accentTint = listTint,
                                    showListBadge = false,
                                    modifier = Modifier.animateItem(),
                                    onOpenDue = { dueSheetTaskId = row.task.id },
                                    onOpenTags = { tagSheetTaskId = row.task.id },
                                    onPickPhoto = { pickPhotoFor(row.task.id) },
                                    onPreviewImages = { paths, idx -> previewImages = paths to idx },
                                    onOpenInspector = { onOpenInspector(row.task.id) },
                                    onAddSubtask = { spawnInlineForRoute(list.id, parentId = row.task.id) },
                                    onReturnKey = { spawnInlineForRoute(list.id, parentId = row.task.effectiveParentId) }
                                )
                            }
                            item(key = "phantom_${list.id}") {
                                Column(modifier = Modifier.animateItem()) {
                                    PhantomRow(onClick = { spawnInlineForRoute(list.id) })
                                    ReminderDivider(insetStart = 16.dp)
                                }
                            }
                        }
                    }

                    NavRoute.Scheduled -> {
                        val items = state.scheduledTasks
                        val grouped = items.groupBy { DateUtils.scheduledGroupLabel(it.dueAt) }
                        if (grouped.isEmpty()) {
                            item(key = "empty_sched") {
                                EmptyStreamHint("暂无已安排日期的提醒事项")
                            }
                        } else {
                            grouped.forEach { (dayLabel, dayTasks) ->
                                item(key = "sched_$dayLabel") {
                                    Text(
                                        text = dayLabel,
                                        fontSize = 13.5.sp,
                                        fontWeight = FontWeight.Bold,
                                        color = if (dayLabel == "已逾期") c.danger else c.inkPrimary,
                                        modifier = Modifier
                                            .animateItem()
                                            .padding(start = 16.dp, end = 16.dp, top = 10.dp, bottom = 2.dp)
                                    )
                                }
                                val rows = state.orderedHierarchy(dayTasks, includeCompletedChildren = showCompleted)
                                items(rows, key = { it.task.id }) { row ->
                                    val tint = ListStyle.colorFor(state.listFor(row.task.effectiveListId).color)
                                    ReminderRow(
                                        row = row,
                                        state = state,
                                        vm = vm,
                                        accentTint = tint,
                                        showListBadge = true,
                                        modifier = Modifier.animateItem(),
                                        onOpenDue = { dueSheetTaskId = row.task.id },
                                        onOpenTags = { tagSheetTaskId = row.task.id },
                                        onPickPhoto = { pickPhotoFor(row.task.id) },
                                        onPreviewImages = { paths, idx -> previewImages = paths to idx },
                                        onOpenInspector = { onOpenInspector(row.task.id) },
                                        onAddSubtask = { spawnInlineForRoute(row.task.effectiveListId, parentId = row.task.id) },
                                        onReturnKey = { spawnInlineForRoute(parentId = row.task.effectiveParentId) }
                                    )
                                }
                            }
                        }
                        item(key = "phantom_sched") {
                            PhantomRow(onClick = { spawnInlineForRoute() })
                        }
                    }

                    NavRoute.Completed -> {
                        val grouped = state.completedTasks.groupBy { DateUtils.completedDay(it.completedAt) }
                        if (grouped.isEmpty()) {
                            item(key = "empty_done") {
                                EmptyStreamHint("暂无已完成的提醒事项")
                            }
                        } else {
                            grouped.forEach { (dayLabel, dayTasks) ->
                                item(key = "done_$dayLabel") {
                                    Text(
                                        text = dayLabel,
                                        fontSize = 13.5.sp,
                                        fontWeight = FontWeight.Bold,
                                        color = c.inkSecondary,
                                        modifier = Modifier
                                            .animateItem()
                                            .padding(start = 16.dp, end = 16.dp, top = 10.dp, bottom = 2.dp)
                                    )
                                }
                                val rows = state.orderedHierarchy(dayTasks)
                                items(rows, key = { it.task.id }) { row ->
                                    val tint = ListStyle.colorFor(state.listFor(row.task.effectiveListId).color)
                                    ReminderRow(
                                        row = row,
                                        state = state,
                                        vm = vm,
                                        accentTint = tint,
                                        showListBadge = true,
                                        modifier = Modifier.animateItem(),
                                        onOpenDue = { dueSheetTaskId = row.task.id },
                                        onOpenTags = { tagSheetTaskId = row.task.id },
                                        onPickPhoto = { pickPhotoFor(row.task.id) },
                                        onPreviewImages = { paths, idx -> previewImages = paths to idx },
                                        onOpenInspector = { onOpenInspector(row.task.id) },
                                        onAddSubtask = {},
                                        onReturnKey = {}
                                    )
                                }
                            }
                        }
                    }

                    else -> {
                        val activeTasks = when (route) {
                            NavRoute.Today -> state.todayTasks
                            NavRoute.Flagged -> state.flaggedTasks
                            is NavRoute.CustomList -> state.activeTasksInList(route.listId)
                            NavRoute.AllTags -> state.allTaggedActiveTasks()
                            is NavRoute.Tag -> state.activeTasksForTag(route.tagId)
                            else -> emptyList()
                        }
                        val showBadge = route !is NavRoute.CustomList
                        val rows = state.orderedHierarchy(activeTasks, includeCompletedChildren = showCompleted)
                        if (rows.isEmpty()) {
                            item(key = "empty_flat") {
                                val msg = when {
                                    state.priorityFilter != null -> "当前优先级筛选下暂无提醒事项"
                                    route == NavRoute.Today -> "今天的事项已全部完成"
                                    route == NavRoute.Flagged -> "暂无标旗提醒事项"
                                    else -> "暂无提醒事项，点击右下角 + 快速新建"
                                }
                                EmptyStreamHint(msg)
                            }
                        } else {
                            items(rows, key = { it.task.id }) { row ->
                                val tint = ListStyle.colorFor(state.listFor(row.task.effectiveListId).color)
                                ReminderRow(
                                    row = row,
                                    state = state,
                                    vm = vm,
                                    accentTint = tint,
                                    showListBadge = showBadge,
                                    modifier = Modifier.animateItem(),
                                    onOpenDue = { dueSheetTaskId = row.task.id },
                                    onOpenTags = { tagSheetTaskId = row.task.id },
                                    onPickPhoto = { pickPhotoFor(row.task.id) },
                                    onPreviewImages = { paths, idx -> previewImages = paths to idx },
                                    onOpenInspector = { onOpenInspector(row.task.id) },
                                    onAddSubtask = { spawnInlineForRoute(row.task.effectiveListId, parentId = row.task.id) },
                                    onReturnKey = { spawnInlineForRoute(parentId = row.task.effectiveParentId) }
                                )
                            }
                        }
                        item(key = "phantom_flat") {
                            PhantomRow(onClick = { spawnInlineForRoute() })
                        }
                    }
                }

                if (route != NavRoute.Completed && showCompleted && completedForSection.isNotEmpty()) {
                    item(key = "done_divider_hdr") {
                        Text(
                            text = "已完成",
                            fontSize = 13.sp,
                            fontWeight = FontWeight.SemiBold,
                            color = c.inkSecondary,
                            modifier = Modifier
                                .animateItem()
                                .padding(start = 16.dp, top = 14.dp, bottom = 2.dp)
                        )
                    }
                    val doneRows = state.orderedHierarchy(completedForSection)
                    items(doneRows, key = { "done_${it.task.id}" }) { row ->
                        val tint = ListStyle.colorFor(state.listFor(row.task.effectiveListId).color)
                        ReminderRow(
                            row = row,
                            state = state,
                            vm = vm,
                            accentTint = tint,
                            showListBadge = route !is NavRoute.CustomList,
                            modifier = Modifier.animateItem(),
                            onOpenDue = { dueSheetTaskId = row.task.id },
                            onOpenTags = { tagSheetTaskId = row.task.id },
                            onPickPhoto = { pickPhotoFor(row.task.id) },
                            onPreviewImages = { paths, idx -> previewImages = paths to idx },
                            onOpenInspector = { onOpenInspector(row.task.id) },
                            onAddSubtask = {},
                            onReturnKey = {}
                        )
                    }
                }
            }
        }

        // One-handed bottom-end Floating Action Button for instant task creation
        AnimatedVisibility(
            visible = route != NavRoute.Completed && state.editingTaskId == null,
            enter = fadeIn() + scaleIn(initialScale = 0.85f),
            exit = fadeOut() + scaleOut(targetScale = 0.85f),
            modifier = Modifier
                .align(Alignment.BottomEnd)
                .navigationBarsPadding()
                .padding(end = 18.dp, bottom = 22.dp)
        ) {
            FloatingActionButton(
                onClick = {
                    haptic.performHapticFeedback(HapticFeedbackType.LongPress)
                    spawnInlineForRoute()
                },
                containerColor = titleColor.takeIf { it != c.inkPrimary } ?: c.accentBlue,
                contentColor = Color.White,
                shape = CircleShape,
                modifier = Modifier.size(52.dp)
            ) {
                Icon(
                    imageVector = Icons.Rounded.Add,
                    contentDescription = "快速新建提醒",
                    modifier = Modifier.size(26.dp)
                )
            }
        }
    }

    // Sort & Priority Filter Bottom Sheet (matches app-wide Apple Reminders sheet style)
    if (showSortMenu) {
        SortAndFilterSheet(
            sortOrder = state.sortOrder,
            priorityFilter = state.priorityFilter,
            onSelectSort = { vm.setSortOrder(it) },
            onSelectPriority = { vm.setPriorityFilter(it) },
            onReset = {
                vm.setSortOrder("manual")
                vm.setPriorityFilter(null)
            },
            onDismiss = { showSortMenu = false }
        )
    }

    // Inline Quick Date Picker Sheet
    dueSheetTaskId?.let { tid ->
        val t = state.taskById[tid]
        if (t != null) {
            DueDateSheet(
                currentDue = t.dueAt,
                currentRepeat = t.repeatRule,
                onApply = { newDue, newRepeat ->
                    vm.updateTask(tid) { cur, now ->
                        cur.copy(
                            dueAt = newDue,
                            repeatRule = if (newDue == null) null else newRepeat,
                            stamps = cur.stamps + ("dueAt" to now) + ("repeatRule" to now)
                        )
                    }
                },
                onDismiss = { dueSheetTaskId = null }
            )
        }
    }

    // Inline Quick Tag Picker Sheet
    tagSheetTaskId?.let { tid ->
        val t = state.taskById[tid]
        if (t != null) {
            ModalBottomSheet(
                onDismissRequest = { tagSheetTaskId = null },
                containerColor = c.cardSurface,
                shape = RoundedCornerShape(topStart = 20.dp, topEnd = 20.dp),
                dragHandle = { SheetDragHandle() }
            ) {
                Column(
                    modifier = Modifier
                        .fillMaxWidth()
                        .navigationBarsPadding()
                        .padding(horizontal = 18.dp, vertical = 10.dp),
                    verticalArrangement = Arrangement.spacedBy(10.dp)
                ) {
                    Text("选择标签", fontSize = 16.sp, fontWeight = FontWeight.Bold, color = c.inkPrimary)
                    if (state.liveTags.isEmpty()) {
                        Text("暂无标签，可在左侧抽屉标签栏添加", fontSize = 13.sp, color = c.inkTertiary)
                    } else {
                        FlowRow(
                            horizontalArrangement = Arrangement.spacedBy(7.dp),
                            verticalArrangement = Arrangement.spacedBy(7.dp)
                        ) {
                            state.liveTags.forEach { tag ->
                                val on = t.tagIds.contains(tag.id)
                                val col = TagColors.colorFor(tag.hue)
                                ReminderPill(
                                    text = "#${tag.label}",
                                    textColor = if (on) Color.White else col,
                                    backgroundColor = if (on) col else col.copy(alpha = 0.14f),
                                    onClick = {
                                        vm.updateTask(tid) { cur, now ->
                                            val next = if (cur.tagIds.contains(tag.id)) cur.tagIds - tag.id else cur.tagIds + tag.id
                                            cur.copy(tagIds = next, stamps = cur.stamps + ("tagIds" to now))
                                        }
                                    }
                                )
                            }
                        }
                    }
                    Spacer(Modifier.height(8.dp))
                }
            }
        }
    }

    // Multi-Image Zoomable Full-Screen Preview Dialog
    previewImages?.let { (paths, initialIdx) ->
        com.lele.navigator.ui.components.ZoomableImageDialog(
            imagePaths = paths,
            initialIndex = initialIdx,
            onDismiss = { previewImages = null }
        )
    }
}

@Composable
private fun QuickSwitchPill(
    label: String,
    count: Int,
    tint: Color,
    selected: Boolean,
    onClick: () -> Unit
) {
    val c = RemindersTheme.colors
    Row(
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(5.dp),
        modifier = Modifier
            .clip(RoundedCornerShape(16.dp))
            .background(if (selected) tint else c.subtleFill)
            .clickable(onClick = onClick)
            .padding(horizontal = 11.dp, vertical = 5.5.dp)
    ) {
        Text(
            text = label,
            fontSize = 12.5.sp,
            fontWeight = if (selected) FontWeight.SemiBold else FontWeight.Medium,
            color = if (selected) Color.White else c.inkPrimary
        )
        Text(
            text = "$count",
            fontSize = 11.5.sp,
            fontWeight = FontWeight.Medium,
            color = if (selected) Color.White.copy(alpha = 0.88f) else c.inkSecondary
        )
    }
}

@Composable
private fun EmptyStreamHint(text: String) {
    val c = RemindersTheme.colors
    Box(
        modifier = Modifier
            .fillMaxWidth()
            .padding(top = 42.dp, bottom = 14.dp),
        contentAlignment = Alignment.Center
    ) {
        Text(text, color = c.inkTertiary, fontSize = 13.5.sp)
    }
}

@OptIn(ExperimentalMaterial3Api::class, ExperimentalLayoutApi::class)
@Composable
private fun ReminderRow(
    row: TaskDisplayRow,
    state: NavigatorUiState,
    vm: NavigatorViewModel,
    accentTint: Color,
    showListBadge: Boolean,
    modifier: Modifier = Modifier,
    onOpenDue: () -> Unit,
    onOpenTags: () -> Unit,
    onPickPhoto: () -> Unit,
    onPreviewImages: (List<String>, Int) -> Unit,
    onOpenInspector: () -> Unit,
    onAddSubtask: () -> Unit,
    onReturnKey: () -> Unit
) {
    val task = row.task
    val isSubtask = row.isSubtask
    val childCount = row.childCount
    val isCollapsed = state.collapsedParentIds.contains(task.id)
    val isCompleting = state.completingTaskIds.contains(task.id)
    val c = RemindersTheme.colors
    val context = LocalContext.current
    val haptic = LocalHapticFeedback.current
    val isEditing = state.editingTaskId == task.id
    val taskTags = remember(task.tagIds, state.tags) {
        task.tagIds.mapNotNull { state.tagFor(it) }
    }

    val dismissState = rememberSwipeToDismissBoxState(
        confirmValueChange = { value ->
            when (value) {
                SwipeToDismissBoxValue.StartToEnd -> {
                    haptic.performHapticFeedback(HapticFeedbackType.LongPress)
                    vm.toggleCompleteAnimated(task.id)
                    false
                }
                SwipeToDismissBoxValue.EndToStart -> {
                    haptic.performHapticFeedback(HapticFeedbackType.LongPress)
                    vm.toggleFlag(task.id)
                    false
                }
                SwipeToDismissBoxValue.Settled -> false
            }
        }
    )

    SwipeToDismissBox(
        modifier = modifier,
        state = dismissState,
        enableDismissFromStartToEnd = !isEditing,
        enableDismissFromEndToStart = !isEditing && !task.isDone,
        backgroundContent = {
            val dir = dismissState.dismissDirection
            val bg = when (dir) {
                SwipeToDismissBoxValue.StartToEnd -> c.successGreen
                SwipeToDismissBoxValue.EndToStart -> c.flaggedOrange
                else -> Color.Transparent
            }
            val align = if (dir == SwipeToDismissBoxValue.StartToEnd) Alignment.CenterStart else Alignment.CenterEnd
            Box(
                modifier = Modifier
                    .fillMaxSize()
                    .background(bg)
                    .padding(horizontal = 20.dp),
                contentAlignment = align
            ) {
                if (dir == SwipeToDismissBoxValue.StartToEnd) {
                    Icon(Icons.Rounded.Check, contentDescription = "完成", tint = Color.White, modifier = Modifier.size(20.dp))
                } else if (dir == SwipeToDismissBoxValue.EndToStart) {
                    Icon(Icons.Rounded.Flag, contentDescription = "旗标", tint = Color.White, modifier = Modifier.size(20.dp))
                }
            }
        }
    ) {
        Column(
            modifier = Modifier
                .fillMaxWidth()
                .background(c.listBackground)
                .alpha(if (isCompleting) 0.36f else 1f)
                .clickable(enabled = !isEditing) { vm.setEditingTask(task.id) }
        ) {
            Box(modifier = Modifier.fillMaxWidth()) {
                // Subtle vertical tree guide line for subtasks
                if (isSubtask) {
                    Box(
                        modifier = Modifier
                            .align(Alignment.CenterStart)
                            .padding(start = 24.dp)
                            .width(1.5.dp)
                            .height(34.dp)
                            .background(accentTint.copy(alpha = 0.24f))
                    )
                }

                Row(
                    verticalAlignment = Alignment.Top,
                    modifier = Modifier
                        .fillMaxWidth()
                        .padding(start = if (isSubtask) 36.dp else 10.dp, end = 12.dp, top = 5.dp, bottom = 5.dp)
                ) {
                    ReminderCheckbox(
                        checked = task.isDone || isCompleting,
                        tint = accentTint,
                        onCheckedChange = { vm.toggleCompleteAnimated(task.id) }
                    )

                    Column(
                        modifier = Modifier
                            .weight(1f)
                            .padding(top = 5.dp, start = 4.dp),
                        verticalArrangement = Arrangement.spacedBy(3.dp)
                    ) {
                        if (isEditing) {
                            var draftTitle by remember(task.id) { mutableStateOf(task.title) }
                            var draftNotes by remember(task.id) { mutableStateOf(task.notes) }
                            val focusRequester = remember { FocusRequester() }

                            LaunchedEffect(task.id) {
                                if (task.title.isEmpty()) {
                                    delay(80)
                                    runCatching { focusRequester.requestFocus() }
                                }
                            }

                            Row(verticalAlignment = Alignment.CenterVertically) {
                                if (task.priorityPrefix.isNotEmpty()) {
                                    Text(
                                        text = "${task.priorityPrefix} ",
                                        color = accentTint,
                                        fontSize = 14.5.sp,
                                        fontWeight = FontWeight.Bold
                                    )
                                }
                                BasicTextField(
                                    value = draftTitle,
                                    onValueChange = { valNext ->
                                        draftTitle = valNext
                                        vm.updateTask(task.id, debounced = true) { t, now ->
                                            t.copy(title = valNext, stamps = t.stamps + ("title" to now))
                                        }
                                    },
                                    textStyle = TextStyle(
                                        color = c.inkPrimary,
                                        fontSize = 14.5.sp,
                                        fontWeight = FontWeight.Normal
                                    ),
                                    cursorBrush = SolidColor(c.accentBlue),
                                    keyboardOptions = KeyboardOptions(imeAction = ImeAction.Next),
                                    keyboardActions = KeyboardActions(onNext = {
                                        if (draftTitle.isBlank()) {
                                            vm.setEditingTask(null)
                                        } else {
                                            vm.applyQuickSyntaxIfNeeded(task.id)
                                            onReturnKey()
                                        }
                                    }),
                                    modifier = Modifier
                                        .weight(1f)
                                        .focusRequester(focusRequester),
                                    decorationBox = { inner ->
                                        if (draftTitle.isEmpty()) {
                                            Text("新提醒事项（支持 #标签 !1-3 明天）", color = c.inkTertiary, fontSize = 14.sp)
                                        }
                                        inner()
                                    }
                                )
                            }

                            // Live #tag autocomplete + quick-syntax preview while typing
                            val activeTagQ = remember(draftTitle) { QuickTitleParser.activeTagQuery(draftTitle) }
                            if (activeTagQ != null) {
                                val matches = remember(activeTagQ, state.tags) {
                                    state.liveTags.filter {
                                        activeTagQ.isEmpty() || it.label.lowercase().contains(activeTagQ.lowercase())
                                    }.take(6)
                                }
                                if (matches.isNotEmpty()) {
                                    Row(
                                        horizontalArrangement = Arrangement.spacedBy(5.dp),
                                        modifier = Modifier
                                            .horizontalScroll(rememberScrollState())
                                            .padding(top = 2.dp)
                                    ) {
                                        matches.forEach { tag ->
                                            val col = TagColors.colorFor(tag.hue)
                                            ReminderPill(
                                                text = "#${tag.label}",
                                                textColor = col,
                                                backgroundColor = col.copy(alpha = 0.14f),
                                                onClick = {
                                                    haptic.performHapticFeedback(HapticFeedbackType.TextHandleMove)
                                                    val next = QuickTitleParser.replacingActiveTagQuery(draftTitle, tag.label)
                                                    draftTitle = next
                                                    vm.updateTask(task.id, debounced = true) { t, now ->
                                                        t.copy(title = next, stamps = t.stamps + ("title" to now))
                                                    }
                                                }
                                            )
                                        }
                                    }
                                }
                            } else {
                                val parsed = remember(draftTitle, state.tags) {
                                    QuickTitleParser.parse(draftTitle, state.liveTags)
                                }
                                if (parsed.priority != null || parsed.dueAt != null || parsed.matchedTagIds.isNotEmpty()) {
                                    FlowRow(
                                        horizontalArrangement = Arrangement.spacedBy(5.dp),
                                        verticalArrangement = Arrangement.spacedBy(4.dp),
                                        modifier = Modifier.padding(top = 2.dp)
                                    ) {
                                        parsed.priority?.let { p ->
                                            val bang = when (p) { 3 -> "!!! 高"; 2 -> "!! 中"; else -> "! 低" }
                                            ReminderPill(
                                                text = bang,
                                                textColor = c.danger,
                                                backgroundColor = c.danger.copy(alpha = 0.12f)
                                            )
                                        }
                                        parsed.dueAt?.let { due ->
                                            DateUtils.dueLabel(due, false)?.let { (lbl, _) ->
                                                ReminderPill(
                                                    text = lbl,
                                                    textColor = c.accentBlue,
                                                    backgroundColor = c.accentBlueSoft,
                                                    icon = Icons.Rounded.CalendarToday
                                                )
                                            }
                                        }
                                        parsed.matchedTagIds.forEach { tid ->
                                            state.tagFor(tid)?.let { tag ->
                                                val col = TagColors.colorFor(tag.hue)
                                                ReminderPill(
                                                    text = "#${tag.label}",
                                                    textColor = col,
                                                    backgroundColor = col.copy(alpha = 0.12f)
                                                )
                                            }
                                        }
                                    }
                                }
                            }

                            BasicTextField(
                                value = draftNotes,
                                onValueChange = { valNext ->
                                    val capped = clampNotes(valNext)
                                    draftNotes = capped
                                    vm.updateTask(task.id, debounced = true) { t, now ->
                                        t.copy(notes = capped, stamps = t.stamps + ("notes" to now))
                                    }
                                },
                                textStyle = TextStyle(color = c.inkSecondary, fontSize = 13.sp, lineHeight = 18.sp),
                                cursorBrush = SolidColor(c.accentBlue),
                                minLines = 2,
                                maxLines = 8,
                                modifier = Modifier.fillMaxWidth(),
                                decorationBox = { inner ->
                                    if (draftNotes.isEmpty()) {
                                        Text("备注（支持多行）", color = c.inkTertiary, fontSize = 13.sp)
                                    }
                                    inner()
                                }
                            )

                            if (task.attachments.isNotEmpty()) {
                                InlineThumbnailsRow(
                                    attachments = task.attachments,
                                    vm = vm,
                                    editable = true,
                                    onPreview = onPreviewImages,
                                    onRemove = { name -> vm.removeAttachment(task.id, name) }
                                )
                            }

                            FlowRow(
                                horizontalArrangement = Arrangement.spacedBy(5.dp),
                                verticalArrangement = Arrangement.spacedBy(5.dp),
                                modifier = Modifier.padding(top = 3.dp)
                            ) {
                                val dueInfo = DateUtils.dueLabel(task.dueAt, task.isDone)
                                ReminderPill(
                                    text = dueInfo?.first ?: "添加日期",
                                    textColor = when (dueInfo?.second) {
                                        2 -> c.danger
                                        1 -> c.accentBlue
                                        else -> c.inkSecondary
                                    },
                                    backgroundColor = if (dueInfo != null) c.accentBlueSoft else c.subtleFill,
                                    icon = Icons.Rounded.CalendarToday,
                                    onClick = onOpenDue
                                )
                                ReminderPill(
                                    text = if (taskTags.isEmpty()) "#" else "# ${taskTags.size}",
                                    textColor = if (taskTags.isEmpty()) c.inkSecondary else c.accentBlue,
                                    backgroundColor = if (taskTags.isEmpty()) c.subtleFill else c.accentBlueSoft,
                                    onClick = onOpenTags
                                )
                                ReminderPill(
                                    text = if (task.flagged) "已标旗" else "旗标",
                                    textColor = if (task.flagged) c.flaggedOrange else c.inkSecondary,
                                    backgroundColor = if (task.flagged) c.flaggedOrangeSoft else c.subtleFill,
                                    icon = Icons.Rounded.Flag,
                                    onClick = {
                                        haptic.performHapticFeedback(HapticFeedbackType.TextHandleMove)
                                        vm.toggleFlag(task.id)
                                    }
                                )
                                ReminderPill(
                                    text = if (task.attachments.isEmpty()) "图片" else "图片 ${task.attachments.size}",
                                    textColor = if (task.attachments.isEmpty()) c.inkSecondary else c.accentBlue,
                                    backgroundColor = if (task.attachments.isEmpty()) c.subtleFill else c.accentBlueSoft,
                                    icon = Icons.Rounded.Image,
                                    onClick = onPickPhoto
                                )
                                if (!isSubtask && !task.isDone) {
                                    ReminderPill(
                                        text = "+ 子任务",
                                        textColor = c.inkSecondary,
                                        backgroundColor = c.subtleFill,
                                        onClick = onAddSubtask
                                    )
                                }
                                if (vm.canIndentTask(task.id)) {
                                    ReminderPill(
                                        text = "缩进",
                                        textColor = c.inkSecondary,
                                        backgroundColor = c.subtleFill,
                                        onClick = {
                                            haptic.performHapticFeedback(HapticFeedbackType.TextHandleMove)
                                            vm.indentTask(task.id)
                                        }
                                    )
                                }
                                if (vm.canOutdentTask(task.id)) {
                                    ReminderPill(
                                        text = "取消缩进",
                                        textColor = c.inkSecondary,
                                        backgroundColor = c.subtleFill,
                                        onClick = {
                                            haptic.performHapticFeedback(HapticFeedbackType.TextHandleMove)
                                            vm.outdentTask(task.id)
                                        }
                                    )
                                }
                                if (state.sortOrder == "manual" && !task.isDone) {
                                    ReminderPill(
                                        text = "↑ 上移",
                                        textColor = c.inkSecondary,
                                        backgroundColor = c.subtleFill,
                                        onClick = {
                                            haptic.performHapticFeedback(HapticFeedbackType.TextHandleMove)
                                            vm.moveTaskRelative(task.id, -1)
                                        }
                                    )
                                    ReminderPill(
                                        text = "↓ 下移",
                                        textColor = c.inkSecondary,
                                        backgroundColor = c.subtleFill,
                                        onClick = {
                                            haptic.performHapticFeedback(HapticFeedbackType.TextHandleMove)
                                            vm.moveTaskRelative(task.id, 1)
                                        }
                                    )
                                }
                            }
                        } else {
                            Row(verticalAlignment = Alignment.CenterVertically) {
                                if (task.priorityPrefix.isNotEmpty()) {
                                    Text(
                                        text = "${task.priorityPrefix} ",
                                        color = accentTint,
                                        fontSize = 14.5.sp,
                                        fontWeight = FontWeight.Bold
                                    )
                                }
                                Text(
                                    text = task.title.ifBlank { "未命名提醒" },
                                    fontSize = 14.5.sp,
                                    lineHeight = 19.sp,
                                    color = if (task.isDone || isCompleting) c.inkSecondary else c.inkPrimary,
                                    textDecoration = if (task.isDone || isCompleting) TextDecoration.LineThrough else TextDecoration.None
                                )
                            }

                            if (task.notes.isNotBlank()) {
                                InlineLinkedNotesText(
                                    text = previewNotes(task.notes.trim()),
                                    secondaryColor = c.inkSecondary,
                                    linkColor = c.accentBlue
                                )
                            }

                            if (task.attachments.isNotEmpty()) {
                                InlineThumbnailsRow(
                                    attachments = task.attachments,
                                    vm = vm,
                                    editable = false,
                                    onPreview = onPreviewImages,
                                    onRemove = {}
                                )
                            }

                            if (task.url.isNotBlank()) {
                                Text(
                                    text = task.url.trim(),
                                    fontSize = 12.sp,
                                    color = c.accentBlue,
                                    textDecoration = TextDecoration.Underline,
                                    maxLines = 1,
                                    overflow = TextOverflow.Ellipsis,
                                    modifier = Modifier.clickable {
                                        val raw = task.url.trim()
                                        val uri = Uri.parse(if (raw.contains("://")) raw else "https://$raw")
                                        runCatching { context.startActivity(Intent(Intent.ACTION_VIEW, uri)) }
                                    }
                                )
                            }

                            val dueInfo = DateUtils.dueLabel(task.dueAt, task.isDone)
                            val (progressDone, progressTotal) = if (isSubtask) 0 to 0 else state.subtaskProgress(task.id)
                            val hasMeta = dueInfo != null || taskTags.isNotEmpty() || progressTotal > 0 || showListBadge
                            if (hasMeta) {
                                FlowRow(
                                    horizontalArrangement = Arrangement.spacedBy(7.dp),
                                    verticalArrangement = Arrangement.spacedBy(3.dp),
                                    modifier = Modifier.padding(top = 1.dp)
                                ) {
                                    if (dueInfo != null) {
                                        Row(
                                            verticalAlignment = Alignment.CenterVertically,
                                            horizontalArrangement = Arrangement.spacedBy(3.dp)
                                        ) {
                                            Icon(
                                                imageVector = Icons.Rounded.CalendarToday,
                                                contentDescription = null,
                                                tint = when (dueInfo.second) {
                                                    2 -> c.danger
                                                    1 -> c.accentBlue
                                                    else -> c.inkSecondary
                                                },
                                                modifier = Modifier.size(11.dp)
                                            )
                                            Text(
                                                text = dueInfo.first,
                                                fontSize = 11.5.sp,
                                                color = when (dueInfo.second) {
                                                    2 -> c.danger
                                                    1 -> c.accentBlue
                                                    else -> c.inkSecondary
                                                }
                                            )
                                        }
                                    }

                                    if (showListBadge) {
                                        val l = state.listFor(task.effectiveListId)
                                        Row(
                                            verticalAlignment = Alignment.CenterVertically,
                                            horizontalArrangement = Arrangement.spacedBy(3.5.dp)
                                        ) {
                                            Box(
                                                Modifier
                                                    .size(5.5.dp)
                                                    .clip(CircleShape)
                                                    .background(ListStyle.colorFor(l.color))
                                            )
                                            Text(l.name, fontSize = 11.5.sp, color = c.inkSecondary)
                                        }
                                    }

                                    taskTags.forEach { tag ->
                                        Text(
                                            text = "#${tag.label}",
                                            fontSize = 11.5.sp,
                                            fontWeight = FontWeight.Medium,
                                            color = TagColors.colorFor(tag.hue)
                                        )
                                    }

                                    if (progressTotal > 0) {
                                        Row(
                                            verticalAlignment = Alignment.CenterVertically,
                                            horizontalArrangement = Arrangement.spacedBy(3.dp)
                                        ) {
                                            MiniProgressRing(done = progressDone, total = progressTotal)
                                            Text(
                                                text = "$progressDone/$progressTotal",
                                                fontSize = 11.sp,
                                                color = c.inkSecondary
                                            )
                                        }
                                    }
                                }
                            }
                        }
                    }

                    // Right side: Flag icon + (i) Inspector Button + Subtask Collapse Chevron
                    Row(
                        verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.spacedBy(2.dp),
                        modifier = Modifier.padding(top = 3.dp)
                    ) {
                        if (task.flagged && !isEditing) {
                            Icon(
                                imageVector = Icons.Rounded.Flag,
                                contentDescription = "已标旗",
                                tint = c.flaggedOrange,
                                modifier = Modifier.size(14.dp)
                            )
                        }
                        IconButton(
                            onClick = onOpenInspector,
                            modifier = Modifier.size(26.dp)
                        ) {
                            Icon(
                                imageVector = Icons.Rounded.Info,
                                contentDescription = "检查器详情",
                                tint = if (isEditing) c.flaggedOrange else c.inkTertiary,
                                modifier = Modifier.size(18.dp)
                            )
                        }
                        if (childCount > 0) {
                            Row(
                                verticalAlignment = Alignment.CenterVertically,
                                modifier = Modifier
                                    .clip(RoundedCornerShape(6.dp))
                                    .clickable {
                                        haptic.performHapticFeedback(HapticFeedbackType.TextHandleMove)
                                        vm.toggleCollapse(task.id)
                                    }
                                    .padding(horizontal = 3.dp, vertical = 2.dp)
                            ) {
                                if (isCollapsed) {
                                    Text("$childCount", fontSize = 11.5.sp, color = c.inkSecondary)
                                }
                                Icon(
                                    imageVector = if (isCollapsed) Icons.Rounded.ChevronRight else Icons.Rounded.ExpandMore,
                                    contentDescription = if (isCollapsed) "展开子任务" else "折叠子任务",
                                    tint = accentTint,
                                    modifier = Modifier.size(17.dp)
                                )
                            }
                        }
                    }
                }
            }
            ReminderDivider(insetStart = if (isSubtask) 72.dp else 46.dp)
        }
    }
}

@Composable
private fun InlineLinkedNotesText(
    text: String,
    secondaryColor: Color,
    linkColor: Color
) {
    val annotated = remember(text, linkColor) {
        buildAnnotatedString {
            append(text)
            val matcher = Patterns.WEB_URL.matcher(text)
            while (matcher.find()) {
                val start = matcher.start()
                val end = matcher.end()
                val raw = text.substring(start, end)
                val targetUrl = if (raw.contains("://")) raw else "https://$raw"
                addLink(
                    url = LinkAnnotation.Url(
                        url = targetUrl,
                        styles = TextLinkStyles(
                            style = SpanStyle(
                                color = linkColor,
                                textDecoration = TextDecoration.Underline
                            )
                        )
                    ),
                    start = start,
                    end = end
                )
            }
        }
    }
    Text(
        text = annotated,
        fontSize = 12.5.sp,
        lineHeight = 17.sp,
        color = secondaryColor,
        maxLines = 4,
        overflow = TextOverflow.Ellipsis
    )
}

@Composable
private fun InlineThumbnailsRow(
    attachments: List<String>,
    vm: NavigatorViewModel,
    editable: Boolean,
    onPreview: (List<String>, Int) -> Unit,
    onRemove: (String) -> Unit
) {
    val c = RemindersTheme.colors
    val resolvedPaths = remember(attachments) {
        attachments.map { vm.assetPath(it) }
    }
    LazyRow(
        horizontalArrangement = Arrangement.spacedBy(6.dp),
        modifier = Modifier.padding(top = 3.dp, bottom = 2.dp)
    ) {
        items(attachments.size, key = { idx -> "${idx}_${attachments[idx]}" }) { idx ->
            val name = attachments[idx]
            val path = resolvedPaths[idx]
            val bmp by produceState<android.graphics.Bitmap?>(
                initialValue = ThumbnailCache.getCached(path, 160),
                path
            ) {
                if (value == null) {
                    value = ThumbnailCache.loadDownsampled(path, 160)
                }
            }
            Box(
                modifier = Modifier
                    .size(48.dp)
                    .clip(RoundedCornerShape(7.dp))
                    .background(c.subtleFill)
            ) {
                if (bmp != null) {
                    Image(
                        bitmap = bmp!!.asImageBitmap(),
                        contentDescription = null,
                        contentScale = ContentScale.Crop,
                        modifier = Modifier
                            .fillMaxSize()
                            .clickable { onPreview(resolvedPaths, idx) }
                    )
                }
                if (editable) {
                    Box(
                        modifier = Modifier
                            .align(Alignment.TopEnd)
                            .size(17.dp)
                            .clip(CircleShape)
                            .background(Color.Black.copy(alpha = 0.65f))
                            .clickable { onRemove(name) },
                        contentAlignment = Alignment.Center
                    ) {
                        Icon(
                            Icons.Rounded.Close,
                            contentDescription = "删除图片",
                            tint = Color.White,
                            modifier = Modifier.size(11.dp)
                        )
                    }
                }
            }
        }
    }
}

@OptIn(ExperimentalMaterial3Api::class)
@Composable
private fun SortAndFilterSheet(
    sortOrder: String,
    priorityFilter: Int?,
    onSelectSort: (String) -> Unit,
    onSelectPriority: (Int?) -> Unit,
    onReset: () -> Unit,
    onDismiss: () -> Unit
) {
    val c = RemindersTheme.colors
    val haptic = LocalHapticFeedback.current
    val hasFilter = sortOrder != "manual" || priorityFilter != null

    val sortOptions = listOf(
        Triple("manual", "手动排序", Icons.Rounded.Reorder),
        Triple("dueDate", "按截止日期", Icons.Rounded.CalendarToday),
        Triple("priority", "按优先级", Icons.Rounded.Flag),
        Triple("createdAt", "按创建时间", Icons.Rounded.Schedule)
    )
    val priorityOptions = listOf(
        null to "全部",
        1 to "低 !",
        2 to "中 !!",
        3 to "高 !!!"
    )

    ModalBottomSheet(
        onDismissRequest = onDismiss,
        containerColor = c.cardSurface,
        shape = RoundedCornerShape(topStart = 20.dp, topEnd = 20.dp),
        dragHandle = { SheetDragHandle() }
    ) {
        Column(
            modifier = Modifier
                .fillMaxWidth()
                .navigationBarsPadding()
                .padding(horizontal = 20.dp, vertical = 8.dp),
            verticalArrangement = Arrangement.spacedBy(16.dp)
        ) {
            Row(
                verticalAlignment = Alignment.CenterVertically,
                modifier = Modifier.fillMaxWidth()
            ) {
                Text(
                    text = "排序与筛选",
                    fontSize = 16.5.sp,
                    fontWeight = FontWeight.Bold,
                    color = c.inkPrimary,
                    modifier = Modifier.weight(1f)
                )
                if (hasFilter) {
                    Text(
                        text = "重置",
                        fontSize = 13.5.sp,
                        fontWeight = FontWeight.Medium,
                        color = c.inkSecondary,
                        modifier = Modifier
                            .clip(RoundedCornerShape(6.dp))
                            .clickable {
                                haptic.performHapticFeedback(HapticFeedbackType.TextHandleMove)
                                onReset()
                            }
                            .padding(horizontal = 8.dp, vertical = 4.dp)
                    )
                    Spacer(Modifier.width(4.dp))
                }
                Text(
                    text = "完成",
                    fontSize = 14.5.sp,
                    fontWeight = FontWeight.SemiBold,
                    color = c.accentBlue,
                    modifier = Modifier
                        .clip(RoundedCornerShape(6.dp))
                        .clickable(onClick = onDismiss)
                        .padding(horizontal = 8.dp, vertical = 4.dp)
                )
            }

            Column(verticalArrangement = Arrangement.spacedBy(4.dp)) {
                Text(
                    text = "排序方式",
                    fontSize = 12.5.sp,
                    fontWeight = FontWeight.SemiBold,
                    color = c.inkSecondary
                )
                Column(modifier = Modifier.fillMaxWidth()) {
                    sortOptions.forEachIndexed { idx, (id, label, icon) ->
                        val selected = sortOrder == id
                        Row(
                            verticalAlignment = Alignment.CenterVertically,
                            modifier = Modifier
                                .fillMaxWidth()
                                .clip(RoundedCornerShape(10.dp))
                                .clickable {
                                    haptic.performHapticFeedback(HapticFeedbackType.TextHandleMove)
                                    onSelectSort(id)
                                }
                                .padding(horizontal = 4.dp, vertical = 11.dp)
                        ) {
                            Icon(
                                imageVector = icon,
                                contentDescription = null,
                                tint = if (selected) c.accentBlue else c.inkSecondary,
                                modifier = Modifier.size(18.dp)
                            )
                            Spacer(Modifier.width(12.dp))
                            Text(
                                text = label,
                                fontSize = 14.5.sp,
                                fontWeight = if (selected) FontWeight.SemiBold else FontWeight.Normal,
                                color = if (selected) c.accentBlue else c.inkPrimary,
                                modifier = Modifier.weight(1f)
                            )
                            if (selected) {
                                Icon(
                                    imageVector = Icons.Rounded.Check,
                                    contentDescription = "已选中",
                                    tint = c.accentBlue,
                                    modifier = Modifier.size(18.dp)
                                )
                            }
                        }
                        if (idx < sortOptions.lastIndex) {
                            ReminderDivider(insetStart = 34.dp)
                        }
                    }
                }
            }

            Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                Text(
                    text = "优先级筛选",
                    fontSize = 12.5.sp,
                    fontWeight = FontWeight.SemiBold,
                    color = c.inkSecondary
                )
                Row(
                    horizontalArrangement = Arrangement.spacedBy(8.dp),
                    modifier = Modifier.fillMaxWidth()
                ) {
                    priorityOptions.forEach { (prio, label) ->
                        val selected = priorityFilter == prio
                        Box(
                            modifier = Modifier
                                .weight(1f)
                                .clip(RoundedCornerShape(10.dp))
                                .background(if (selected) c.accentBlueSoft else c.subtleFill)
                                .clickable {
                                    haptic.performHapticFeedback(HapticFeedbackType.TextHandleMove)
                                    onSelectPriority(prio)
                                }
                                .padding(vertical = 9.dp),
                            contentAlignment = Alignment.Center
                        ) {
                            Text(
                                text = label,
                                fontSize = 13.sp,
                                fontWeight = if (selected) FontWeight.SemiBold else FontWeight.Medium,
                                color = if (selected) c.accentBlue else c.inkSecondary
                            )
                        }
                    }
                }
            }

            Spacer(Modifier.height(8.dp))
        }
    }
}

@Composable
private fun PhantomRow(onClick: () -> Unit) {
    val c = RemindersTheme.colors
    Row(
        verticalAlignment = Alignment.CenterVertically,
        modifier = Modifier
            .fillMaxWidth()
            .clickable(onClick = onClick)
            .padding(start = 16.dp, end = 14.dp, top = 8.dp, bottom = 8.dp)
    ) {
        Icon(
            imageVector = Icons.Rounded.AddCircleOutline,
            contentDescription = "新建提醒事项",
            tint = c.inkTertiary,
            modifier = Modifier.size(19.dp)
        )
        Spacer(Modifier.width(10.dp))
        Text("新提醒事项", fontSize = 13.5.sp, color = c.inkTertiary)
    }
}
