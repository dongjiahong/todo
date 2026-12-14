package com.lele.navigator

import android.app.Activity
import android.content.Intent
import android.os.Bundle
import android.util.Patterns
import android.widget.Toast
import com.lele.navigator.widget.TodoWidgetProvider
import androidx.activity.ComponentActivity
import androidx.activity.compose.BackHandler
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.compose.setContent
import androidx.activity.enableEdgeToEdge
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.animation.*
import androidx.compose.animation.core.tween
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.isSystemInDarkTheme
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.*
import androidx.compose.material3.pulltorefresh.PullToRefreshBox
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalView
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.core.view.WindowCompat
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.LifecycleEventObserver
import androidx.lifecycle.compose.LocalLifecycleOwner
import androidx.lifecycle.viewmodel.compose.viewModel
import com.lele.navigator.data.LocalNetworkPermission
import com.lele.navigator.model.DateUtils
import com.lele.navigator.model.TaskListItem
import com.lele.navigator.ui.*
import com.lele.navigator.ui.theme.NavigatorTheme
import com.lele.navigator.ui.theme.RemindersTheme
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch

class MainActivity : ComponentActivity() {
    private var pendingIntentState = mutableStateOf<Intent?>(null)

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        pendingIntentState.value = intent
        enableEdgeToEdge()
        setContent {
            val vm: NavigatorViewModel = viewModel()
            val state by vm.state.collectAsState()
            val systemDark = isSystemInDarkTheme()
            val dark = when (state.appearanceMode) {
                "light" -> false
                "dark" -> true
                else -> systemDark
            }
            val view = LocalView.current
            if (!view.isInEditMode) {
                SideEffect {
                    val window = (view.context as? Activity)?.window ?: return@SideEffect
                    val controller = WindowCompat.getInsetsController(window, view)
                    controller.isAppearanceLightStatusBars = !dark
                    controller.isAppearanceLightNavigationBars = !dark
                }
            }
            NavigatorTheme(darkTheme = dark) {
                NavigatorRoot(
                    vm = vm,
                    incomingIntent = pendingIntentState.value,
                    onIntentConsumed = { pendingIntentState.value = null }
                )
            }
        }
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        pendingIntentState.value = intent
    }
}

@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun NavigatorRoot(
    vm: NavigatorViewModel = viewModel(),
    incomingIntent: Intent? = null,
    onIntentConsumed: () -> Unit = {}
) {
    val c = RemindersTheme.colors
    val context = LocalContext.current
    val state by vm.state.collectAsState()
    val defaultHomeRoute: NavRoute = if (state.defaultHomePage == "all") NavRoute.All else NavRoute.Today
    var route by remember { mutableStateOf<NavRoute>(defaultHomeRoute) }
    var inspectorTaskId by remember { mutableStateOf<String?>(null) }
    var quickQuery by remember { mutableStateOf("") }
    var showCapture by remember { mutableStateOf(false) }
    var showAddList by remember { mutableStateOf(false) }
    var editingList by remember { mutableStateOf<TaskListItem?>(null) }
    var showSyncSheet by remember { mutableStateOf(false) }
    var showCloudSyncSheet by remember { mutableStateOf(false) }
    var showSettingsScreen by remember { mutableStateOf(false) }
    var showTagSheet by remember { mutableStateOf(false) }

    val lifecycleOwner = LocalLifecycleOwner.current
    DisposableEffect(lifecycleOwner) {   
        val observer = LifecycleEventObserver { _, event ->
            when (event) {
                Lifecycle.Event.ON_RESUME -> vm.syncNow()
                Lifecycle.Event.ON_STOP -> vm.flushBeforeSleep()
                else -> Unit
            }
        }
        lifecycleOwner.lifecycle.addObserver(observer)
        onDispose { lifecycleOwner.lifecycle.removeObserver(observer) }
    }
    var lastBackPressMs by remember { mutableLongStateOf(0L) }

    // Handle Widget '+' Quick Capture and Android System Share (ACTION_SEND)
    LaunchedEffect(incomingIntent) {
        val intent = incomingIntent ?: return@LaunchedEffect
        when (intent.action) {
            TodoWidgetProvider.ACTION_QUICK_CAPTURE -> {
                showCapture = true
                onIntentConsumed()
            }
            Intent.ACTION_SEND -> {
                if (intent.type == "text/plain") {
                    val subject = intent.getStringExtra(Intent.EXTRA_SUBJECT)?.trim().orEmpty()
                    val sharedText = intent.getStringExtra(Intent.EXTRA_TEXT)?.trim().orEmpty()
                    if (sharedText.isNotEmpty() || subject.isNotEmpty()) {
                        val urlMatcher = Patterns.WEB_URL.matcher(sharedText)
                        val extractedUrl = if (urlMatcher.find()) urlMatcher.group().orEmpty() else ""
                        val cleanBody = if (extractedUrl.isNotEmpty()) {
                            sharedText.replace(extractedUrl, "").trim()
                        } else sharedText
                        val title = subject.ifBlank { cleanBody.lineSequence().firstOrNull()?.take(80).orEmpty() }
                            .ifBlank { extractedUrl.ifBlank { "分享的提醒事项" } }
                        val notes = if (subject.isNotBlank() && cleanBody.isNotBlank() && cleanBody != title) cleanBody else ""
                        vm.createInlineTask(
                            title = title,
                            notes = notes,
                            url = extractedUrl,
                            dueAt = DateUtils.presetDue(0, 18),
                            focusInline = false
                        )
                        vm.showToastMessage("已从系统分享添加到今日待办")
                    }
                }
                onIntentConsumed()
            }
        }
    }

    val drawerState = rememberDrawerState(initialValue = DrawerValue.Closed)
    val snackbarHostState = remember { SnackbarHostState() }
    val scope = rememberCoroutineScope()

    // Android 17 (API 37+) needs ACCESS_LOCAL_NETWORK before LAN sync/discovery.
    val localNetworkLauncher = rememberLauncherForActivityResult(
        contract = ActivityResultContracts.RequestPermission()
    ) { granted ->
        if (granted) vm.startSyncIfPermitted()
    }
    LaunchedEffect(Unit) {
        if (LocalNetworkPermission.isRequired() && !LocalNetworkPermission.isGranted(context)) {
            localNetworkLauncher.launch(LocalNetworkPermission.PERMISSION)
        }
    }
    LaunchedEffect(showSyncSheet) {
        if (showSyncSheet && LocalNetworkPermission.isRequired() && !LocalNetworkPermission.isGranted(context)) {
            localNetworkLauncher.launch(LocalNetworkPermission.PERMISSION)
        }
    }

    val inspectorTask = inspectorTaskId?.let { id -> state.liveTasks.firstOrNull { it.id == id } }
    LaunchedEffect(inspectorTaskId, inspectorTask) {
        if (inspectorTaskId != null && inspectorTask == null) {
            inspectorTaskId = null
        }
    }

    LaunchedEffect(state.undoMessage) {
        val msg = state.undoMessage ?: return@LaunchedEffect
        val res = snackbarHostState.showSnackbar(
            message = msg.text,
            actionLabel = if (msg.undo != null) "撤销" else null,
            duration = SnackbarDuration.Short
        )
        if (res == SnackbarResult.ActionPerformed) {
            msg.undo?.invoke()
        }
        vm.clearUndo()
    }

    BackHandler(enabled = true) {
        when {
            inspectorTaskId != null -> inspectorTaskId = null
            showSettingsScreen -> showSettingsScreen = false
            state.editingTaskId != null -> vm.setEditingTask(null)
            drawerState.isOpen && quickQuery.isNotEmpty() -> quickQuery = ""
            drawerState.isOpen -> scope.launch { drawerState.close() }
            route != defaultHomeRoute -> route = defaultHomeRoute
            else -> {
                val now = System.currentTimeMillis()
                if (now - lastBackPressMs < 2000L) {
                    (context as? Activity)?.finish()
                } else {
                    lastBackPressMs = now
                    Toast.makeText(context, "再按一次退出", Toast.LENGTH_SHORT).show()
                }
            }
        }
    }

    ModalNavigationDrawer(
        drawerState = drawerState,
        gesturesEnabled = state.editingTaskId == null && !showSettingsScreen,
        drawerContent = {
            ModalDrawerSheet(
                drawerContainerColor = c.hubBackground,
                modifier = Modifier.widthIn(min = 290.dp, max = 330.dp)
            ) {
                OverviewScreen(
                    state = state,
                    vm = vm,
                    quickQuery = quickQuery,
                    onQuickQueryChange = { quickQuery = it },
                    onNavigate = { next ->
                        quickQuery = ""
                        route = next
                        scope.launch { drawerState.close() }
                    },
                    onOpenInspector = {
                        inspectorTaskId = it
                        scope.launch { drawerState.close() }
                    },
                    onNewReminder = {
                        scope.launch { drawerState.close() }
                        showCapture = true
                    },
                    onAddList = {
                        editingList = null
                        showAddList = true
                    },
                    onEditList = { list ->
                        editingList = list
                        showAddList = true
                    },
                    onOpenSync = {
                        val sync = state.syncStatus
                        if (sync.pairedPeers.isEmpty() && sync.cloud?.enabled == true) {
                            showCloudSyncSheet = true
                        } else {
                            showSyncSheet = true
                        }
                    },
                    onOpenSettings = {
                        scope.launch { drawerState.close() }
                        showSettingsScreen = true
                    },
                    onOpenTagManager = { showTagSheet = true }
                )
            }
        }
    ) {
        Box(
            modifier = Modifier
                .fillMaxSize()
                .background(c.listBackground)
        ) {
            PullToRefreshBox(
                isRefreshing = state.isRefreshing,
                onRefresh = { vm.refreshFromPull() },
                modifier = Modifier.fillMaxSize()
            ) {
                TaskListScreen(
                    route = route,
                    state = state,
                    vm = vm,
                    onOpenDrawer = { scope.launch { drawerState.open() } },
                    onNavigate = { next -> route = next },
                    onOpenInspector = { inspectorTaskId = it },
                    onOpenSync = {
                        val sync = state.syncStatus
                        if (sync.pairedPeers.isEmpty() && sync.cloud?.enabled == true) {
                            showCloudSyncSheet = true
                        } else {
                            showSyncSheet = true
                        }
                    }
                )
            }

            AnimatedVisibility(
                visible = showSettingsScreen,
                enter = slideInHorizontally(animationSpec = tween(220)) { it } + fadeIn(animationSpec = tween(180)),
                exit = slideOutHorizontally(animationSpec = tween(200)) { it } + fadeOut(animationSpec = tween(160))
            ) {
                SettingsScreen(
                    state = state,
                    vm = vm,
                    onBack = { showSettingsScreen = false },
                    onOpenSync = { showSyncSheet = true },
                    onOpenCloudSync = { showCloudSyncSheet = true }
                )
            }

            SnackbarHost(
                hostState = snackbarHostState,
                modifier = Modifier
                    .align(Alignment.BottomEnd)
                    .navigationBarsPadding()
                    .padding(end = 12.dp, bottom = 14.dp)
            ) { data ->
                Surface(
                    shape = RoundedCornerShape(10.dp),
                    color = if (c.isDark) Color(0xFF2D323E) else Color(0xFF1F2430),
                    contentColor = Color.White,
                    shadowElevation = 4.dp,
                    modifier = Modifier.widthIn(max = 240.dp)
                ) {
                    Row(
                        modifier = Modifier
                            .padding(horizontal = 10.dp, vertical = 6.dp),
                        verticalAlignment = Alignment.CenterVertically
                    ) {
                        Text(
                            text = data.visuals.message,
                            fontSize = 12.sp,
                            color = Color.White,
                            maxLines = 1,
                            overflow = TextOverflow.Ellipsis,
                            modifier = Modifier.weight(1f, fill = false)
                        )
                        data.visuals.actionLabel?.let { label ->
                            Spacer(Modifier.width(8.dp))
                            Text(
                                text = label,
                                fontSize = 12.sp,
                                fontWeight = FontWeight.SemiBold,
                                color = Color(0xFF66A3FF),
                                modifier = Modifier
                                    .clip(RoundedCornerShape(6.dp))
                                    .clickable { data.performAction() }
                                    .padding(horizontal = 4.dp, vertical = 1.dp)
                            )
                        }
                    }
                }
            }
        }
    }

    if (inspectorTask != null) {
        TaskInspectorSheet(
            task = inspectorTask,
            state = state,
            lists = state.liveLists,
            tags = state.liveTags,
            vm = vm,
            onDismiss = { inspectorTaskId = null }
        )
    }

    if (showCapture) {
        val defaultListId = when (val r = route) {
            is NavRoute.CustomList -> r.listId
            else -> state.liveLists.first().id
        }
        val defaultFlagged = route == NavRoute.Flagged
        val defaultDue = if (route == NavRoute.Today) DateUtils.presetDue(0, 18) else null
        val defaultTags = if (route is NavRoute.Tag) listOf((route as NavRoute.Tag).tagId) else emptyList()
        QuickCaptureSheet(
            lists = state.liveLists,
            tags = state.liveTags,
            defaultListId = defaultListId,
            defaultFlagged = defaultFlagged,
            defaultDue = defaultDue,
            defaultTagIds = defaultTags,
            onDismiss = { showCapture = false },
            onSave = { title, listId, flagged, tagIds, dueAt ->
                vm.createInlineTask(
                    listId = listId,
                    title = title,
                    dueAt = dueAt,
                    flagged = flagged,
                    tagIds = tagIds,
                    focusInline = false
                )
            }
        )
    }

    if (showAddList) {
        AddListSheet(
            editing = editingList,
            canDelete = state.liveLists.size > 1,
            onDismiss = {
                showAddList = false
                editingList = null
            },
            onSave = { name, color, icon ->
                val cur = editingList
                if (cur != null) {
                    vm.updateList(cur.copy(name = name, color = color, icon = icon))
                } else {
                    vm.createList(name, color, icon)
                }
            },
            onDelete = editingList?.let { target ->
                {
                    vm.deleteList(target.id)
                    if (route == NavRoute.CustomList(target.id)) {
                        route = defaultHomeRoute
                    }
                }
            }
        )
    }

    if (showSyncSheet) {
        SyncPairingSheet(
            state = state,
            vm = vm,
            onDismiss = { showSyncSheet = false }
        )
    }

    if (showCloudSyncSheet) {
        CloudSyncSheet(
            state = state,
            vm = vm,
            onDismiss = { showCloudSyncSheet = false }
        )
    }


    if (showTagSheet) {
        TagManagerSheet(
            tags = state.liveTags,
            onCreateTag = { label, hue -> vm.createTag(label, hue) },
            onDeleteTag = { id -> vm.deleteTag(id) },
            onDismiss = { showTagSheet = false }
        )
    }
}
