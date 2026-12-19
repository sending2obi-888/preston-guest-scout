package com.prestonmotor.preston_guest_scout

import android.app.job.JobInfo
import android.app.job.JobParameters
import android.app.job.JobScheduler
import android.app.job.JobService
import android.content.ComponentName
import android.content.Context
import android.os.PersistableBundle
import java.util.concurrent.atomic.AtomicBoolean

/**
 * Android JobScheduler service that executes post-initial-search vehicle scans in the
 * background (surviving reboots and Android 10–15 Background Activity Launch restrictions)
 * and posts full Android heads-up notifications when new matches arrive.
 */
class BackgroundMatchScanJobService : JobService() {
    private val cancelled = AtomicBoolean(false)
    private var workerThread: Thread? = null

    override fun onStartJob(params: JobParameters?): Boolean {
        cancelled.set(false)
        val slotLabel = params?.extras?.getString(KEY_SLOT_LABEL) ?: "Background Inventory Scan"
        val scanMode = params?.extras?.getString(KEY_SCAN_MODE)
            ?: DailySearchAlarmReceiver.SCAN_MODE_INVENTORY_ONLY

        if (scanMode == DailySearchAlarmReceiver.SCAN_MODE_RECALL_WATCH_ONLY) {
            if (MainActivity.dispatchForegroundRecallWatchCheck(slotLabel)) {
                jobFinished(params, false)
                return false
            }
            val appCtx = applicationContext
            workerThread = Thread {
                try {
                    if (!cancelled.get()) {
                        NativeBackgroundMatchScanner.runRecallWatchScan(appCtx, slotLabel)
                    }
                } finally {
                    jobFinished(params, false)
                }
            }.also { it.start() }
            return true
        }

        // If MainActivity is currently open in the foreground, let the live Flutter engine run the scan
        if (MainActivity.dispatchForegroundScheduledSearch(slotLabel)) {
            jobFinished(params, false)
            return false
        }

        val appCtx = applicationContext
        workerThread = Thread {
            try {
                if (!cancelled.get()) {
                    NativeBackgroundMatchScanner.runBackgroundScan(appCtx, slotLabel, scanMode)
                }
            } finally {
                jobFinished(params, false)
            }
        }.also { it.start() }

        return true
    }

    override fun onStopJob(params: JobParameters?): Boolean {
        cancelled.set(true)
        workerThread?.interrupt()
        return true
    }

    companion object {
        private const val JOB_ID_PERIODIC_SCAN = 40730
        private const val JOB_ID_IMMEDIATE_RECALL_WATCH_SCAN = 40830
        private const val JOB_ID_IMMEDIATE_ALARM_SCAN = 41400
        private const val KEY_SLOT_LABEL = "slot_label"
        private const val KEY_SCAN_MODE = "scan_mode"

        fun schedulePeriodicBackgroundScan(context: Context) {
            val scheduler =
                context.getSystemService(Context.JOB_SCHEDULER_SERVICE) as? JobScheduler ?: return
            val existing = scheduler.allPendingJobs.any { it.id == JOB_ID_PERIODIC_SCAN }
            if (existing) return

            val component = ComponentName(context, BackgroundMatchScanJobService::class.java)
            val extras = PersistableBundle().apply {
                putString(KEY_SLOT_LABEL, "Periodic Android Background Scan")
                putString(KEY_SCAN_MODE, DailySearchAlarmReceiver.SCAN_MODE_INVENTORY_ONLY)
            }
            // Check inventory periodically in background with network connectivity & persist across reboot
            val jobInfo = JobInfo.Builder(JOB_ID_PERIODIC_SCAN, component)
                .setRequiredNetworkType(JobInfo.NETWORK_TYPE_ANY)
                .setPersisted(true)
                .setPeriodic(3 * 60 * 60 * 1000L) // every 3 hours
                .setExtras(extras)
                .build()

            try {
                scheduler.schedule(jobInfo)
            } catch (_: Exception) {
            }
        }

        fun enqueueImmediateAlarmScan(
            context: Context,
            slotLabel: String,
            scanMode: String = DailySearchAlarmReceiver.SCAN_MODE_INVENTORY_ONLY
        ) {
            val scheduler =
                context.getSystemService(Context.JOB_SCHEDULER_SERVICE) as? JobScheduler ?: return
            val component = ComponentName(context, BackgroundMatchScanJobService::class.java)
            val extras = PersistableBundle().apply {
                putString(KEY_SLOT_LABEL, slotLabel)
                putString(KEY_SCAN_MODE, scanMode)
            }
            val jobInfo = JobInfo.Builder(JOB_ID_IMMEDIATE_ALARM_SCAN, component)
                .setRequiredNetworkType(JobInfo.NETWORK_TYPE_ANY)
                .setOverrideDeadline(60_000L)
                .setExtras(extras)
                .build()

            try {
                scheduler.schedule(jobInfo)
            } catch (_: Exception) {
            }
        }

        fun enqueueImmediateRecallWatchScan(context: Context, slotLabel: String) {
            val scheduler =
                context.getSystemService(Context.JOB_SCHEDULER_SERVICE) as? JobScheduler ?: return
            val component = ComponentName(context, BackgroundMatchScanJobService::class.java)
            val extras = PersistableBundle().apply {
                putString(KEY_SLOT_LABEL, slotLabel)
                putString(KEY_SCAN_MODE, DailySearchAlarmReceiver.SCAN_MODE_RECALL_WATCH_ONLY)
            }
            val jobInfo = JobInfo.Builder(JOB_ID_IMMEDIATE_RECALL_WATCH_SCAN, component)
                .setRequiredNetworkType(JobInfo.NETWORK_TYPE_ANY)
                .setOverrideDeadline(60_000L)
                .setExtras(extras)
                .build()

            try {
                scheduler.schedule(jobInfo)
            } catch (_: Exception) {
            }
        }
    }
}
