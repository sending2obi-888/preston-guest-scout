package com.prestonmotor.preston_guest_scout

import android.app.AlarmManager
import android.app.PendingIntent
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import java.util.Calendar

/**
 * Schedules and handles:
 * - Twice-daily (7:30 AM and 2:00 PM) post-initial-search vehicle scans
 * - Twice-daily (8:30 AM and 2:00 PM) Recall Watch checks for vehicles on Recall Watch
 * on Android & Googlebook without relying on blocked background Activity launches.
 */
class DailySearchAlarmReceiver : BroadcastReceiver() {

    override fun onReceive(context: Context, intent: Intent) {
        val slotLabel = intent.getStringExtra(KEY_SLOT_LABEL) ?: "Scheduled Daily Search"
        val scanMode = intent.getStringExtra(KEY_SCAN_MODE) ?: SCAN_MODE_INVENTORY_ONLY

        // Re-arm next day's 7:30 AM, 8:30 AM (Recall Watch), and 2:00 PM alarms
        scheduleTwiceDailyAlarms(context)
        BackgroundMatchScanJobService.schedulePeriodicBackgroundScan(context)

        if (scanMode == SCAN_MODE_RECALL_WATCH_ONLY) {
            if (MainActivity.dispatchForegroundRecallWatchCheck(slotLabel)) {
                return
            }
            BackgroundMatchScanJobService.enqueueImmediateRecallWatchScan(context, slotLabel)
            val pendingResult = goAsync()
            val appCtx = context.applicationContext
            Thread {
                try {
                    NativeBackgroundMatchScanner.runRecallWatchScan(appCtx, slotLabel)
                } finally {
                    pendingResult.finish()
                }
            }.start()
            return
        }

        // If MainActivity is actively open in the foreground, delegate to the live Flutter engine
        if (MainActivity.dispatchForegroundScheduledSearch(slotLabel)) {
            return
        }

        // Schedule immediate JobScheduler background scan (survives process sleep & network handoff)
        BackgroundMatchScanJobService.enqueueImmediateAlarmScan(context, slotLabel, scanMode)

        // Also run an immediate async broadcast pass while awake so alerts post right away
        val pendingResult = goAsync()
        val appCtx = context.applicationContext
        Thread {
            try {
                NativeBackgroundMatchScanner.runBackgroundScan(appCtx, slotLabel, scanMode)
            } finally {
                pendingResult.finish()
            }
        }.start()
    }

    companion object {
        const val KEY_SLOT_LABEL = "slot_label"
        const val KEY_SCAN_MODE = "scan_mode"
        const val SCAN_MODE_INVENTORY_ONLY = "inventory_only"
        const val SCAN_MODE_RECALL_WATCH_ONLY = "recall_watch_only"
        const val SCAN_MODE_INVENTORY_AND_RECALL_WATCH = "inventory_and_recall_watch"

        private const val REQ_MORNING_730 = 730
        private const val REQ_RECALL_WATCH_830 = 830
        private const val REQ_AFTERNOON_1400 = 1400

        fun scheduleTwiceDailyAlarms(context: Context) {
            scheduleDailySlot(
                context = context,
                hourOfDay = 7,
                minute = 30,
                requestCode = REQ_MORNING_730,
                slotLabel = "7:30 AM Daily Search",
                scanMode = SCAN_MODE_INVENTORY_ONLY
            )
            scheduleDailySlot(
                context = context,
                hourOfDay = 8,
                minute = 30,
                requestCode = REQ_RECALL_WATCH_830,
                slotLabel = "8:30 AM Recall Watch Check",
                scanMode = SCAN_MODE_RECALL_WATCH_ONLY
            )
            scheduleDailySlot(
                context = context,
                hourOfDay = 14,
                minute = 0,
                requestCode = REQ_AFTERNOON_1400,
                slotLabel = "2:00 PM Daily Search",
                scanMode = SCAN_MODE_INVENTORY_AND_RECALL_WATCH
            )
        }

        private fun scheduleDailySlot(
            context: Context,
            hourOfDay: Int,
            minute: Int,
            requestCode: Int,
            slotLabel: String,
            scanMode: String
        ) {
            val alarmManager =
                context.getSystemService(Context.ALARM_SERVICE) as? AlarmManager ?: return

            val target = Calendar.getInstance().apply {
                set(Calendar.HOUR_OF_DAY, hourOfDay)
                set(Calendar.MINUTE, minute)
                set(Calendar.SECOND, 0)
                set(Calendar.MILLISECOND, 0)
                if (timeInMillis <= System.currentTimeMillis()) {
                    add(Calendar.DAY_OF_YEAR, 1)
                }
            }

            val intent = Intent(context, DailySearchAlarmReceiver::class.java).apply {
                putExtra(KEY_SLOT_LABEL, slotLabel)
                putExtra(KEY_SCAN_MODE, scanMode)
            }
            val pendingIntent = PendingIntent.getBroadcast(
                context,
                requestCode,
                intent,
                PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
            )

            alarmManager.setAndAllowWhileIdle(
                AlarmManager.RTC_WAKEUP,
                target.timeInMillis,
                pendingIntent
            )
        }
    }
}
