package com.lele.navigator.ui

import android.content.ClipData
import android.content.ClipboardManager
import android.content.Context
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.CloudDone
import androidx.compose.material.icons.rounded.CloudOff
import androidx.compose.material.icons.rounded.ContentCopy
import androidx.compose.material.icons.rounded.ContentPaste
import androidx.compose.material.icons.rounded.Visibility
import androidx.compose.material.icons.rounded.VisibilityOff
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.PasswordVisualTransformation
import androidx.compose.ui.text.input.VisualTransformation
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.lele.navigator.model.CloudSyncConfig
import com.lele.navigator.ui.components.ReminderDivider
import com.lele.navigator.ui.theme.RemindersTheme
import java.time.Instant
import java.time.ZoneId
import java.time.format.DateTimeFormatter

@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun CloudSyncSheet(
    state: NavigatorUiState,
    vm: NavigatorViewModel,
    onDismiss: () -> Unit
) {
    val c = RemindersTheme.colors
    val context = LocalContext.current
    val sheetState = rememberModalBottomSheetState(skipPartiallyExpanded = true)

    var enabled by remember { mutableStateOf(false) }
    var endpoint by remember { mutableStateOf("") }
    var bucket by remember { mutableStateOf("") }
    var prefix by remember { mutableStateOf("todo/") }
    var accessKeyId by remember { mutableStateOf("") }
    var secretAccessKey by remember { mutableStateOf("") }
    var passphrase by remember { mutableStateOf("") }
    var showSecret by remember { mutableStateOf(false) }
    var showPassphrase by remember { mutableStateOf(false) }
    var busy by remember { mutableStateOf(false) }
    var statusBanner by remember { mutableStateOf<Pair<Boolean, String>?>(null) }

    LaunchedEffect(Unit) {
        vm.loadCloudSyncConfig { cfg ->
            enabled = cfg.enabled
            endpoint = cfg.endpoint
            bucket = cfg.bucket
            prefix = cfg.prefix.ifBlank { "todo/" }
            accessKeyId = cfg.accessKeyId
            secretAccessKey = cfg.secretAccessKey
            passphrase = cfg.passphrase
        }
    }

    fun currentConfig(): CloudSyncConfig = CloudSyncConfig(
        enabled = enabled,
        endpoint = endpoint.trim(),
        bucket = bucket.trim(),
        prefix = prefix.trim().ifBlank { "todo/" },
        region = "auto",
        accessKeyId = accessKeyId.trim(),
        secretAccessKey = secretAccessKey.trim(),
        passphrase = passphrase
    )

    val cloudStatus = state.syncStatus.cloud

    ModalBottomSheet(
        onDismissRequest = onDismiss,
        sheetState = sheetState,
        containerColor = c.hubBackground
    ) {
        Column(
            modifier = Modifier
                .fillMaxWidth()
                .verticalScroll(rememberScrollState())
                .navigationBarsPadding()
                .padding(horizontal = 18.dp)
                .padding(bottom = 24.dp),
            verticalArrangement = Arrangement.spacedBy(12.dp)
        ) {
            Row(
                verticalAlignment = Alignment.CenterVertically,
                modifier = Modifier.fillMaxWidth()
            ) {
                Icon(
                    imageVector = if (cloudStatus?.enabled == true) Icons.Rounded.CloudDone else Icons.Rounded.CloudOff,
                    contentDescription = null,
                    tint = if (cloudStatus?.enabled == true) c.accentBlue else c.inkSecondary,
                    modifier = Modifier.size(22.dp)
                )
                Spacer(Modifier.width(10.dp))
                Column(Modifier.weight(1f)) {
                    Text(
                        text = "云端同步 (Cloudflare R2)",
                        fontSize = 17.sp,
                        fontWeight = FontWeight.Bold,
                        color = c.inkPrimary
                    )
                    Text(
                        text = "局域网优先，设备离线或不在同一网络时自动走 R2 增量同步",
                        fontSize = 12.sp,
                        color = c.inkSecondary
                    )
                }
            }

            // Live status card
            if (cloudStatus != null && cloudStatus.enabled) {
                val syncedText = if (cloudStatus.syncedAt > 0) {
                    val fmt = DateTimeFormatter.ofPattern("MM-dd HH:mm:ss")
                    val t = Instant.ofEpochMilli(cloudStatus.syncedAt).atZone(ZoneId.systemDefault()).format(fmt)
                    "上次云端同步：$t"
                } else {
                    "已启用，等待首次同步"
                }
                Column(
                    modifier = Modifier
                        .fillMaxWidth()
                        .clip(RoundedCornerShape(12.dp))
                        .background(c.cardSurface)
                        .padding(12.dp),
                    verticalArrangement = Arrangement.spacedBy(4.dp)
                ) {
                    Text(
                        text = if (cloudStatus.syncing) "正在与 R2 同步…" else syncedText,
                        fontSize = 13.sp,
                        fontWeight = FontWeight.Medium,
                        color = c.inkPrimary
                    )
                    if (!cloudStatus.lastError.isNullOrBlank()) {
                        Text(
                            text = "最近错误：${cloudStatus.lastError}",
                            fontSize = 12.sp,
                            color = c.danger
                        )
                    }
                }
            }

            // Enable switch
            Row(
                verticalAlignment = Alignment.CenterVertically,
                modifier = Modifier
                    .fillMaxWidth()
                    .clip(RoundedCornerShape(12.dp))
                    .background(c.cardSurface)
                    .padding(horizontal = 14.dp, vertical = 10.dp)
            ) {
                Column(Modifier.weight(1f)) {
                    Text("启用 R2 云端兜底同步", fontSize = 14.5.sp, fontWeight = FontWeight.Medium, color = c.inkPrimary)
                    Text("仅在局域网不可达时上传增量日志与附件", fontSize = 12.sp, color = c.inkSecondary)
                }
                Switch(checked = enabled, onCheckedChange = { enabled = it })
            }

            // Copy / Paste JSON helper row
            Row(
                horizontalArrangement = Arrangement.spacedBy(10.dp),
                modifier = Modifier.fillMaxWidth()
            ) {
                OutlinedButton(
                    onClick = {
                        val cm = context.getSystemService(Context.CLIPBOARD_SERVICE) as ClipboardManager
                        val raw = cm.primaryClip?.getItemAt(0)?.coerceToText(context)?.toString().orEmpty()
                        if (raw.isBlank()) {
                            statusBanner = false to "剪贴板为空"
                        } else {
                            vm.decodeCloudConfigJSON(raw).onSuccess { parsed ->
                                enabled = parsed.enabled
                                endpoint = parsed.endpoint
                                bucket = parsed.bucket
                                prefix = parsed.prefix.ifBlank { "todo/" }
                                accessKeyId = parsed.accessKeyId
                                secretAccessKey = parsed.secretAccessKey
                                passphrase = parsed.passphrase
                                statusBanner = true to "已从剪贴板填充配置，请点击保存"
                            }.onFailure {
                                statusBanner = false to "剪贴板不是有效的 R2 配置 JSON"
                            }
                        }
                    },
                    shape = RoundedCornerShape(10.dp),
                    modifier = Modifier.weight(1f)
                ) {
                    Icon(Icons.Rounded.ContentPaste, contentDescription = null, modifier = Modifier.size(16.dp))
                    Spacer(Modifier.width(6.dp))
                    Text("粘贴配置 JSON", fontSize = 12.5.sp)
                }

                OutlinedButton(
                    onClick = {
                        val raw = vm.encodeCloudConfigJSON(currentConfig())
                        val cm = context.getSystemService(Context.CLIPBOARD_SERVICE) as ClipboardManager
                        cm.setPrimaryClip(ClipData.newPlainText("TODO R2 Config", raw))
                        statusBanner = true to "已复制配置 JSON 到剪贴板"
                    },
                    shape = RoundedCornerShape(10.dp),
                    modifier = Modifier.weight(1f)
                ) {
                    Icon(Icons.Rounded.ContentCopy, contentDescription = null, modifier = Modifier.size(16.dp))
                    Spacer(Modifier.width(6.dp))
                    Text("复制配置 JSON", fontSize = 12.5.sp)
                }
            }

            // Form fields
            Column(
                modifier = Modifier
                    .fillMaxWidth()
                    .clip(RoundedCornerShape(14.dp))
                    .background(c.cardSurface)
                    .padding(14.dp),
                verticalArrangement = Arrangement.spacedBy(10.dp)
            ) {
                OutlinedTextField(
                    value = endpoint,
                    onValueChange = { endpoint = it },
                    label = { Text("S3 Endpoint URL") },
                    placeholder = { Text("https://<account_id>.r2.cloudflarestorage.com") },
                    singleLine = true,
                    modifier = Modifier.fillMaxWidth()
                )
                Row(horizontalArrangement = Arrangement.spacedBy(10.dp), modifier = Modifier.fillMaxWidth()) {
                    OutlinedTextField(
                        value = bucket,
                        onValueChange = { bucket = it },
                        label = { Text("Bucket 名称") },
                        singleLine = true,
                        modifier = Modifier.weight(1.3f)
                    )
                    OutlinedTextField(
                        value = prefix,
                        onValueChange = { prefix = it },
                        label = { Text("路径前缀") },
                        singleLine = true,
                        modifier = Modifier.weight(0.9f)
                    )
                }
                OutlinedTextField(
                    value = accessKeyId,
                    onValueChange = { accessKeyId = it },
                    label = { Text("Access Key ID") },
                    singleLine = true,
                    modifier = Modifier.fillMaxWidth()
                )
                OutlinedTextField(
                    value = secretAccessKey,
                    onValueChange = { secretAccessKey = it },
                    label = { Text("Secret Access Key") },
                    singleLine = true,
                    visualTransformation = if (showSecret) VisualTransformation.None else PasswordVisualTransformation(),
                    trailingIcon = {
                        IconButton(onClick = { showSecret = !showSecret }) {
                            Icon(
                                imageVector = if (showSecret) Icons.Rounded.VisibilityOff else Icons.Rounded.Visibility,
                                contentDescription = null
                            )
                        }
                    },
                    modifier = Modifier.fillMaxWidth()
                )
                ReminderDivider()
                OutlinedTextField(
                    value = passphrase,
                    onValueChange = { passphrase = it },
                    label = { Text("端到端加密口令（可选）") },
                    placeholder = { Text("留空则不加密；多端需保持一致") },
                    singleLine = true,
                    visualTransformation = if (showPassphrase) VisualTransformation.None else PasswordVisualTransformation(),
                    trailingIcon = {
                        IconButton(onClick = { showPassphrase = !showPassphrase }) {
                            Icon(
                                imageVector = if (showPassphrase) Icons.Rounded.VisibilityOff else Icons.Rounded.Visibility,
                                contentDescription = null
                            )
                        }
                    },
                    modifier = Modifier.fillMaxWidth()
                )
            }

            statusBanner?.let { (ok, msg) ->
                Text(
                    text = msg,
                    fontSize = 12.5.sp,
                    color = if (ok) c.successGreen else c.danger,
                    modifier = Modifier
                        .fillMaxWidth()
                        .clip(RoundedCornerShape(10.dp))
                        .background(c.cardSurface)
                        .padding(horizontal = 12.dp, vertical = 8.dp)
                )
            }

            // Action buttons
            Row(
                horizontalArrangement = Arrangement.spacedBy(10.dp),
                modifier = Modifier.fillMaxWidth()
            ) {
                OutlinedButton(
                    enabled = !busy,
                    onClick = {
                        busy = true
                        statusBanner = null
                        vm.testCloudSync(currentConfig()) { err ->
                            busy = false
                            statusBanner = if (err == null) {
                                true to "连接测试成功，R2 读写权限正常"
                            } else {
                                false to "连接测试失败：$err"
                            }
                        }
                    },
                    shape = RoundedCornerShape(11.dp),
                    modifier = Modifier.weight(1f).height(44.dp)
                ) {
                    Text("测试连接", fontSize = 13.sp)
                }

                OutlinedButton(
                    enabled = !busy && enabled,
                    onClick = {
                        busy = true
                        statusBanner = null
                        vm.syncCloudNow { err ->
                            busy = false
                            statusBanner = if (err == null) {
                                true to "云端同步已完成"
                            } else {
                                false to "云端同步失败：$err"
                            }
                        }
                    },
                    shape = RoundedCornerShape(11.dp),
                    modifier = Modifier.weight(1f).height(44.dp)
                ) {
                    Text("立即同步", fontSize = 13.sp)
                }
            }

            Button(
                enabled = !busy,
                onClick = {
                    busy = true
                    statusBanner = null
                    vm.saveCloudSyncConfig(currentConfig()) { res ->
                        busy = false
                        res.onSuccess {
                            statusBanner = true to "R2 云同步配置已保存"
                            vm.showToastMessage("R2 云同步配置已保存")
                        }.onFailure { e ->
                            statusBanner = false to "保存失败：${e.message ?: "未知错误"}"
                        }
                    }
                },
                shape = RoundedCornerShape(12.dp),
                colors = ButtonDefaults.buttonColors(containerColor = c.accentBlue, contentColor = Color.White),
                modifier = Modifier.fillMaxWidth().height(46.dp)
            ) {
                if (busy) {
                    CircularProgressIndicator(
                        color = Color.White,
                        strokeWidth = 2.dp,
                        modifier = Modifier.size(18.dp)
                    )
                    Spacer(Modifier.width(8.dp))
                }
                Text("保存配置", fontSize = 14.5.sp, fontWeight = FontWeight.SemiBold)
            }
        }
    }
}
