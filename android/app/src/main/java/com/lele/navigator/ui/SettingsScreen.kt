package com.lele.navigator.ui

import android.Manifest
import android.content.ClipData
import android.content.ClipboardManager
import android.content.Context
import android.content.Intent
import android.os.Build
import android.provider.Settings
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.ChevronLeft
import androidx.compose.material.icons.rounded.ChevronRight
import androidx.compose.material.icons.rounded.CloudQueue
import androidx.compose.material.icons.rounded.Notifications
import androidx.compose.material.icons.rounded.Sync
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.lele.navigator.notify.ReminderScheduler
import com.lele.navigator.ui.components.ReminderDivider
import com.lele.navigator.ui.components.ReminderPill
import com.lele.navigator.ui.theme.RemindersTheme

@OptIn(ExperimentalLayoutApi::class)
@Composable
fun SettingsScreen(
    state: NavigatorUiState,
    vm: NavigatorViewModel,
    onBack: () -> Unit,
    onOpenSync: () -> Unit,
    onOpenCloudSync: () -> Unit
) {
    val c = RemindersTheme.colors
    val context = LocalContext.current
    var notifGranted by remember { mutableStateOf(ReminderScheduler.hasNotificationPermission(context)) }
    val notifLauncher = rememberLauncherForActivityResult(
        contract = ActivityResultContracts.RequestPermission()
    ) { granted ->
        notifGranted = granted || ReminderScheduler.hasNotificationPermission(context)
    }

    Column(
        modifier = Modifier
            .fillMaxSize()
            .background(c.hubBackground)
            .statusBarsPadding()
    ) {
        // Top Navigation Bar
        Box(
            modifier = Modifier
                .fillMaxWidth()
                .padding(horizontal = 8.dp, vertical = 6.dp)
        ) {
            Row(
                verticalAlignment = Alignment.CenterVertically,
                modifier = Modifier
                    .align(Alignment.CenterStart)
                    .clip(RoundedCornerShape(8.dp))
                    .clickable(onClick = onBack)
                    .padding(horizontal = 4.dp, vertical = 5.dp)
            ) {
                Icon(
                    imageVector = Icons.Rounded.ChevronLeft,
                    contentDescription = "返回",
                    tint = c.accentBlue,
                    modifier = Modifier.size(24.dp)
                )
                Text(
                    text = "返回",
                    fontSize = 15.sp,
                    color = c.accentBlue,
                    fontWeight = FontWeight.Medium
                )
            }

            Text(
                text = "设置",
                fontSize = 17.sp,
                fontWeight = FontWeight.Bold,
                color = c.inkPrimary,
                modifier = Modifier.align(Alignment.Center)
            )
        }

        ReminderDivider()

        Column(
            modifier = Modifier
                .weight(1f)
                .fillMaxWidth()
                .verticalScroll(rememberScrollState())
                .navigationBarsPadding()
                .padding(horizontal = 16.dp, vertical = 14.dp),
            verticalArrangement = Arrangement.spacedBy(14.dp)
        ) {
            // 默认启动主页
            Column(
                verticalArrangement = Arrangement.spacedBy(8.dp),
                modifier = Modifier
                    .fillMaxWidth()
                    .clip(RoundedCornerShape(14.dp))
                    .background(c.cardSurface)
                    .padding(14.dp)
            ) {
                Text("默认启动主页", fontSize = 14.5.sp, fontWeight = FontWeight.SemiBold, color = c.inkPrimary)
                Text("打开应用及按返回键退回时默认停留的任务页面", fontSize = 12.sp, color = c.inkSecondary)
                Row(horizontalArrangement = Arrangement.spacedBy(8.dp), modifier = Modifier.fillMaxWidth()) {
                    listOf("today" to "今天", "all" to "全部").forEach { (id, label) ->
                        val selected = state.defaultHomePage == id
                        Box(
                            modifier = Modifier
                                .weight(1f)
                                .clip(RoundedCornerShape(9.dp))
                                .background(if (selected) c.accentBlueSoft else c.subtleFill)
                                .clickable { vm.setDefaultHomePage(id) }
                                .padding(vertical = 8.dp),
                            contentAlignment = Alignment.Center
                        ) {
                            Text(
                                text = label,
                                fontSize = 13.5.sp,
                                fontWeight = if (selected) FontWeight.SemiBold else FontWeight.Medium,
                                color = if (selected) c.accentBlue else c.inkSecondary
                            )
                        }
                    }
                }
            }

            // 外观主题
            Column(
                verticalArrangement = Arrangement.spacedBy(8.dp),
                modifier = Modifier
                    .fillMaxWidth()
                    .clip(RoundedCornerShape(14.dp))
                    .background(c.cardSurface)
                    .padding(14.dp)
            ) {
                Text("外观主题", fontSize = 14.5.sp, fontWeight = FontWeight.SemiBold, color = c.inkPrimary)
                Row(horizontalArrangement = Arrangement.spacedBy(8.dp), modifier = Modifier.fillMaxWidth()) {
                    listOf("system" to "跟随系统", "light" to "浅色", "dark" to "深色").forEach { (id, label) ->
                        val selected = state.appearanceMode == id
                        Box(
                            modifier = Modifier
                                .weight(1f)
                                .clip(RoundedCornerShape(9.dp))
                                .background(if (selected) c.accentBlueSoft else c.subtleFill)
                                .clickable { vm.setAppearanceMode(id) }
                                .padding(vertical = 8.dp),
                            contentAlignment = Alignment.Center
                        ) {
                            Text(
                                text = label,
                                fontSize = 13.5.sp,
                                fontWeight = if (selected) FontWeight.SemiBold else FontWeight.Medium,
                                color = if (selected) c.accentBlue else c.inkSecondary
                            )
                        }
                    }
                }
            }

            // 到期通知提醒
            Column(
                verticalArrangement = Arrangement.spacedBy(10.dp),
                modifier = Modifier
                    .fillMaxWidth()
                    .clip(RoundedCornerShape(14.dp))
                    .background(c.cardSurface)
                    .padding(14.dp)
            ) {
                Row(verticalAlignment = Alignment.CenterVertically) {
                    Icon(
                        Icons.Rounded.Notifications,
                        contentDescription = null,
                        tint = if (notifGranted) c.successGreen else c.flaggedOrange,
                        modifier = Modifier.size(22.dp)
                    )
                    Spacer(Modifier.width(12.dp))
                    Column(Modifier.weight(1f)) {
                        Text("到期通知提醒", fontSize = 15.sp, fontWeight = FontWeight.Medium, color = c.inkPrimary)
                        Text(
                            if (notifGranted) "已开启 · 支持后台准时提醒" else "未授权 · 开启后任务到期会提醒",
                            fontSize = 12.5.sp,
                            color = c.inkSecondary
                        )
                    }
                    if (notifGranted) {
                        Text(
                            text = "测试",
                            fontSize = 13.5.sp,
                            fontWeight = FontWeight.SemiBold,
                            color = c.accentBlue,
                            modifier = Modifier
                                .clip(RoundedCornerShape(8.dp))
                                .background(c.accentBlueSoft)
                                .clickable { ReminderScheduler.sendTestNotification(context) }
                                .padding(horizontal = 12.dp, vertical = 6.dp)
                        )
                    } else {
                        Text(
                            text = "开启",
                            fontSize = 13.5.sp,
                            fontWeight = FontWeight.SemiBold,
                            color = Color.White,
                            modifier = Modifier
                                .clip(RoundedCornerShape(8.dp))
                                .background(c.accentBlue)
                                .clickable {
                                    if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                                        notifLauncher.launch(Manifest.permission.POST_NOTIFICATIONS)
                                    } else {
                                        val intent = Intent(Settings.ACTION_APP_NOTIFICATION_SETTINGS).apply {
                                            putExtra(Settings.EXTRA_APP_PACKAGE, context.packageName)
                                        }
                                        context.startActivity(intent)
                                    }
                                }
                                .padding(horizontal = 12.dp, vertical = 6.dp)
                        )
                    }
                }

                ReminderDivider()
                Text("提前提醒", fontSize = 13.sp, fontWeight = FontWeight.Medium, color = c.inkSecondary)
                FlowRow(horizontalArrangement = Arrangement.spacedBy(8.dp), verticalArrangement = Arrangement.spacedBy(6.dp)) {
                    listOf(0 to "准点", 15 to "提前 15m", 30 to "提前 30m", 60 to "提前 1h").forEach { (mins, label) ->
                        val active = state.leadReminderMinutes == mins
                        ReminderPill(
                            text = label,
                            textColor = if (active) c.accentBlue else c.inkSecondary,
                            backgroundColor = if (active) c.accentBlueSoft else c.subtleFill,
                            onClick = { vm.setLeadReminderMinutes(mins) }
                        )
                    }
                }
            }

            // 局域网同步与配对
            Row(
                verticalAlignment = Alignment.CenterVertically,
                modifier = Modifier
                    .fillMaxWidth()
                    .clip(RoundedCornerShape(14.dp))
                    .background(c.cardSurface)
                    .clickable(onClick = onOpenSync)
                    .padding(14.dp)
            ) {
                Icon(Icons.Rounded.Sync, contentDescription = null, tint = c.accentBlue, modifier = Modifier.size(22.dp))
                Spacer(Modifier.width(12.dp))
                Column(Modifier.weight(1f)) {
                    Text("局域网同步与配对", fontSize = 15.sp, fontWeight = FontWeight.Medium, color = c.inkPrimary)
                    Text(
                        if (state.syncStatus.syncedAt > 0) "已连接 Mac 并保持同步" else "输入 Mac 6 位配对码即可同步",
                        fontSize = 12.5.sp,
                        color = c.inkSecondary
                    )
                }
                Icon(Icons.Rounded.ChevronRight, contentDescription = null, tint = c.inkTertiary)
            }

            // 云端同步 (Cloudflare R2)
            val cloudStatus = state.syncStatus.cloud
            Row(
                verticalAlignment = Alignment.CenterVertically,
                modifier = Modifier
                    .fillMaxWidth()
                    .clip(RoundedCornerShape(14.dp))
                    .background(c.cardSurface)
                    .clickable(onClick = onOpenCloudSync)
                    .padding(14.dp)
            ) {
                Icon(
                    Icons.Rounded.CloudQueue,
                    contentDescription = null,
                    tint = if (cloudStatus?.enabled == true) c.accentBlue else c.inkSecondary,
                    modifier = Modifier.size(22.dp)
                )
                Spacer(Modifier.width(12.dp))
                Column(Modifier.weight(1f)) {
                    Text("云端同步 (R2)", fontSize = 15.sp, fontWeight = FontWeight.Medium, color = c.inkPrimary)
                    Text(
                        when {
                            cloudStatus?.enabled != true -> "未配置 · 局域网不可用时自动走 R2 增量同步"
                            !cloudStatus.lastError.isNullOrBlank() -> "同步异常 · 点击检查配置"
                            cloudStatus.syncing -> "正在同步至 R2…"
                            cloudStatus.syncedAt > 0 -> "已开启 · 局域网优先，离线自动云端兜底"
                            else -> "已开启 · 等待首次同步"
                        },
                        fontSize = 12.5.sp,
                        color = if (!cloudStatus?.lastError.isNullOrBlank()) c.danger else c.inkSecondary
                    )
                }
                Icon(Icons.Rounded.ChevronRight, contentDescription = null, tint = c.inkTertiary)
            }

            // 导出与导入
            Row(horizontalArrangement = Arrangement.spacedBy(10.dp), modifier = Modifier.fillMaxWidth()) {
                OutlinedButton(
                    onClick = {
                        vm.exportMarkdown { md ->
                            val cm = context.getSystemService(Context.CLIPBOARD_SERVICE) as ClipboardManager
                            cm.setPrimaryClip(ClipData.newPlainText("TODO Markdown", md))
                            vm.showToastMessage("已复制 Markdown 到剪贴板")
                        }
                    },
                    shape = RoundedCornerShape(11.dp),
                    modifier = Modifier.weight(1f).height(44.dp)
                ) {
                    Text("导出 Markdown", fontSize = 13.sp, color = c.inkPrimary)
                }
                OutlinedButton(
                    onClick = {
                        val cm = context.getSystemService(Context.CLIPBOARD_SERVICE) as ClipboardManager
                        val raw = cm.primaryClip?.getItemAt(0)?.coerceToText(context)?.toString().orEmpty()
                        if (raw.isNotBlank()) {
                            vm.importJSON(raw)
                        } else {
                            vm.showToastMessage("剪贴板为空")
                        }
                    },
                    shape = RoundedCornerShape(11.dp),
                    modifier = Modifier.weight(1f).height(44.dp)
                ) {
                    Text("导入剪贴板 JSON", fontSize = 13.sp, color = c.inkPrimary)
                }
            }

            // 每日自动快照
            val snapshots = remember(state.tasks.size) { vm.listSnapshots() }
            Column(
                verticalArrangement = Arrangement.spacedBy(8.dp),
                modifier = Modifier
                    .fillMaxWidth()
                    .clip(RoundedCornerShape(14.dp))
                    .background(c.cardSurface)
                    .padding(14.dp)
            ) {
                Text("每日自动快照（最近 7 天）", fontSize = 14.5.sp, fontWeight = FontWeight.SemiBold, color = c.inkPrimary)
                if (snapshots.isEmpty()) {
                    Text("暂无本地快照，应用每日启动时会自动备份。", fontSize = 12.sp, color = c.inkSecondary)
                } else {
                    snapshots.forEachIndexed { idx, snap ->
                        Row(
                            verticalAlignment = Alignment.CenterVertically,
                            modifier = Modifier.fillMaxWidth()
                        ) {
                            Column(Modifier.weight(1f)) {
                                Text(snap.dateLabel, fontSize = 13.5.sp, fontWeight = FontWeight.Medium, color = c.inkPrimary)
                                Text("${snap.name} · ${snap.sizeText}", fontSize = 11.5.sp, color = c.inkSecondary)
                            }
                            Text(
                                text = "恢复",
                                fontSize = 12.5.sp,
                                fontWeight = FontWeight.SemiBold,
                                color = c.accentBlue,
                                modifier = Modifier
                                    .clip(RoundedCornerShape(8.dp))
                                    .background(c.accentBlueSoft)
                                    .clickable { vm.restoreSnapshot(snap) }
                                    .padding(horizontal = 12.dp, vertical = 5.dp)
                            )
                        }
                        if (idx < snapshots.lastIndex) {
                            ReminderDivider()
                        }
                    }
                }
            }

            Spacer(Modifier.height(12.dp))
        }
    }
}
