package com.lele.navigator.widget

import android.app.PendingIntent
import android.appwidget.AppWidgetManager
import android.appwidget.AppWidgetProvider
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.view.View
import android.widget.RemoteViews
import com.lele.navigator.MainActivity
import com.lele.navigator.R
import com.lele.navigator.data.CoreRepository
import com.lele.navigator.model.DateUtils
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch

/**
 * Native Android Home Screen Widget showing today's active/overdue reminders.
 * Supports 1-tap task completion directly from the home screen and 1-tap quick capture.
 */
class TodoWidgetProvider : AppWidgetProvider() {

    override fun onUpdate(
        context: Context,
        appWidgetManager: AppWidgetManager,
        appWidgetIds: IntArray
    ) {
        val pendingResult = goAsync()
        CoroutineScope(Dispatchers.IO).launch {
            try {
                renderWidgets(context, appWidgetManager, appWidgetIds)
            } finally {
                pendingResult.finish()
            }
        }
    }

    override fun onReceive(context: Context, intent: Intent) {
        super.onReceive(context, intent)
        if (intent.action == ACTION_COMPLETE_TASK) {
            val taskId = intent.getStringExtra(EXTRA_TASK_ID) ?: return
            val pendingResult = goAsync()
            CoroutineScope(Dispatchers.IO).launch {
                try {
                    val repo = CoreRepository.getInstance(context.applicationContext)
                    repo.completeTask(taskId, true)
                    val mgr = AppWidgetManager.getInstance(context)
                    val ids = mgr.getAppWidgetIds(ComponentName(context, TodoWidgetProvider::class.java))
                    renderWidgets(context, mgr, ids)
                } finally {
                    pendingResult.finish()
                }
            }
        }
    }

    private fun renderWidgets(
        context: Context,
        appWidgetManager: AppWidgetManager,
        appWidgetIds: IntArray
    ) {
        if (appWidgetIds.isEmpty()) return
        val repo = CoreRepository.getInstance(context.applicationContext)
        val board = repo.loadBoard()
        val todayTasks = board.tasks
            .filter { !it.deleted && !it.isDone && (DateUtils.isOverdue(it.dueAt) || DateUtils.isDueToday(it.dueAt)) }
            .sortedWith(compareBy<com.lele.navigator.model.TaskItem> { it.dueAt ?: "9999-99-99" }.thenBy { it.rank })

        for (widgetId in appWidgetIds) {
            val views = RemoteViews(context.packageName, R.layout.widget_todo)
            views.setTextViewText(R.id.widget_count, todayTasks.size.toString())

            // Open main app on header click
            val openIntent = Intent(context, MainActivity::class.java).apply {
                flags = Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_CLEAR_TOP
            }
            val openPi = PendingIntent.getActivity(
                context, 100, openIntent,
                PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
            )
            views.setOnClickPendingIntent(R.id.widget_title, openPi)
            views.setOnClickPendingIntent(R.id.widget_count, openPi)

            // Quick Capture on "+" click
            val addIntent = Intent(context, MainActivity::class.java).apply {
                action = ACTION_QUICK_CAPTURE
                flags = Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_CLEAR_TOP
            }
            val addPi = PendingIntent.getActivity(
                context, 101, addIntent,
                PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
            )
            views.setOnClickPendingIntent(R.id.widget_add_btn, addPi)

            views.removeAllViews(R.id.widget_list_container)
            if (todayTasks.isEmpty()) {
                views.setViewVisibility(R.id.widget_empty, View.VISIBLE)
                views.setViewVisibility(R.id.widget_list_container, View.GONE)
            } else {
                views.setViewVisibility(R.id.widget_empty, View.GONE)
                views.setViewVisibility(R.id.widget_list_container, View.VISIBLE)
                todayTasks.take(5).forEachIndexed { idx, task ->
                    val row = RemoteViews(context.packageName, R.layout.widget_todo_item)
                    val titleText = if (task.priorityPrefix.isNotEmpty()) {
                        "${task.priorityPrefix} ${task.title.ifBlank { "未命名提醒" }}"
                    } else {
                        task.title.ifBlank { "未命名提醒" }
                    }
                    row.setTextViewText(R.id.widget_item_title, titleText)

                    val dueLabel = DateUtils.dueLabel(task.dueAt, false)
                    row.setTextViewText(R.id.widget_item_due, dueLabel?.first ?: "")
                    if (dueLabel?.second == 2) {
                        row.setTextColor(R.id.widget_item_due, 0xFFFF3B30.toInt())
                    } else {
                        row.setTextColor(R.id.widget_item_due, 0xFF8E8E93.toInt())
                    }

                    // 1-tap complete broadcast on checkbox
                    val completeIntent = Intent(context, TodoWidgetProvider::class.java).apply {
                        action = ACTION_COMPLETE_TASK
                        putExtra(EXTRA_TASK_ID, task.id)
                    }
                    val completePi = PendingIntent.getBroadcast(
                        context,
                        200 + idx + widgetId * 10,
                        completeIntent,
                        PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
                    )
                    row.setOnClickPendingIntent(R.id.widget_item_check, completePi)
                    row.setOnClickPendingIntent(R.id.widget_item_title, openPi)

                    views.addView(R.id.widget_list_container, row)
                }
            }

            appWidgetManager.updateAppWidget(widgetId, views)
        }
    }

    companion object {
        const val ACTION_COMPLETE_TASK = "com.lele.navigator.widget.COMPLETE_TASK"
        const val ACTION_QUICK_CAPTURE = "com.lele.navigator.action.QUICK_CAPTURE"
        const val EXTRA_TASK_ID = "extra_task_id"

        fun requestUpdate(context: Context) {
            val mgr = AppWidgetManager.getInstance(context)
            val ids = mgr.getAppWidgetIds(ComponentName(context, TodoWidgetProvider::class.java))
            if (ids.isEmpty()) return
            val intent = Intent(context, TodoWidgetProvider::class.java).apply {
                action = AppWidgetManager.ACTION_APPWIDGET_UPDATE
                putExtra(AppWidgetManager.EXTRA_APPWIDGET_IDS, ids)
            }
            context.sendBroadcast(intent)
        }
    }
}
