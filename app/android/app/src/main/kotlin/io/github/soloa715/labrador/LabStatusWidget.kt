package io.github.soloa715.labrador

import android.appwidget.AppWidgetManager
import android.content.Context
import android.content.SharedPreferences
import android.widget.RemoteViews
import es.antonborri.home_widget.HomeWidgetLaunchIntent
import es.antonborri.home_widget.HomeWidgetProvider

/// Home-screen widget: how many of the lab's services are up and which are
/// down. Labrador writes the numbers (lib/platform/home_widget.dart) each
/// time it checks the services; tapping the widget opens Labrador.
class LabStatusWidget : HomeWidgetProvider() {
    override fun onUpdate(
        context: Context,
        appWidgetManager: AppWidgetManager,
        appWidgetIds: IntArray,
        widgetData: SharedPreferences,
    ) {
        for (id in appWidgetIds) {
            val views = RemoteViews(context.packageName, R.layout.lab_status_widget).apply {
                setTextViewText(
                    R.id.widget_summary,
                    widgetData.getString("summary", null) ?: "Open Labrador to start",
                )
                setTextViewText(R.id.widget_down, widgetData.getString("down", null) ?: "")
                setTextViewText(R.id.widget_updated, widgetData.getString("updated", null) ?: "")
                setOnClickPendingIntent(
                    R.id.widget_root,
                    HomeWidgetLaunchIntent.getActivity(context, MainActivity::class.java),
                )
            }
            appWidgetManager.updateAppWidget(id, views)
        }
    }
}
