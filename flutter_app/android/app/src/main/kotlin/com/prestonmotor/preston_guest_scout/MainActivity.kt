@file:Suppress("DEPRECATION")

package com.prestonmotor.preston_guest_scout

import android.Manifest
import android.accounts.Account
import android.accounts.AccountManager
import android.app.Activity
import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.appwidget.AppWidgetManager
import android.content.ActivityNotFoundException
import android.content.ComponentName
import android.content.ContentUris
import android.content.ContentValues
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.provider.CalendarContract
import android.provider.OpenableColumns
import android.util.Base64
import com.google.android.gms.auth.GoogleAuthUtil
import com.google.android.gms.auth.UserRecoverableAuthException
import com.google.android.gms.auth.api.signin.GoogleSignIn
import com.google.android.gms.auth.api.signin.GoogleSignInOptions
import com.google.android.gms.auth.api.signin.GoogleSignInClient
import com.google.android.gms.common.api.ApiException
import com.google.android.gms.common.api.Scope
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.ByteArrayOutputStream
import java.io.File
import java.security.MessageDigest
import java.util.Calendar
import java.util.TimeZone

class MainActivity : FlutterActivity() {
    companion object {
        const val CHANNEL = "com.prestonmotor.scout/launcher_widget"
        const val AUTH_CHANNEL = "com.prestonmotor.scout/google_auth"
        const val NOTIF_CHANNEL = "com.prestonmotor.scout/notifications"
        const val CALENDAR_CHANNEL = "com.prestonmotor.scout/calendar"
        const val WINDOW_STICKER_CHANNEL = "com.prestonmotor.scout/window_sticker"
        const val BIOMETRIC_CHANNEL = "com.prestonmotor.scout/biometric_auth"
        const val MATCH_ALERT_CHANNEL_ID = MatchNotificationHelper.MATCH_ALERT_CHANNEL_ID
        const val PREFS_NAME = "preston_scout_widget_prefs"
        const val KEY_RECENT_TEN_JSON = "recent_ten_guests_json"
        const val KEY_SIGNED_IN_EMAIL = "google_sso_selected_email"
        const val KEY_CALENDAR_PERMISSION_PERMANENT = "calendar_permission_permanent_v1"
        const val KEY_CALENDAR_PROMPT_DISMISSED = "calendar_prompt_dismissed_v1"
        const val KEY_STARTUP_NOTIF_PROMPTED = "startup_notif_prompted_v1"
        const val EXTRA_GUEST_ID = "extra_guest_id"
        const val EXTRA_SCHEDULED_SLOT = "extra_scheduled_slot"
        const val STORE_FILENAME = "preston_scout_store.json"

        private const val REQ_GOOGLE_SIGN_IN = 9001
        private const val REQ_GOOGLE_CONSENT = 9002
        private const val REQ_CHOOSE_GOOGLE_ACCOUNT = 9003
        private const val REQ_RUNTIME_PERMISSIONS = 9004
        private const val REQ_CALENDAR_PERMISSIONS = 9005
        private const val REQ_NOTIFICATION_PERMISSIONS = 9006
        private const val REQ_PICK_DOCUMENT = 9007
        private const val MAX_DOCUMENT_BYTES = 18 * 1024 * 1024
        private const val DEFAULT_DRIVE_SCOPE = "https://www.googleapis.com/auth/drive.file"
        private const val DEFAULT_CALENDAR_SCOPE = "https://www.googleapis.com/auth/calendar.events"

        @Volatile
        private var activeForegroundInstance: MainActivity? = null

        fun dispatchForegroundScheduledSearch(slotLabel: String): Boolean {
            val inst = activeForegroundInstance ?: return false
            val ch = inst.methodChannel ?: return false
            inst.runOnUiThread {
                ch.invokeMethod("runScheduledDailySearch", slotLabel)
            }
            return true
        }

        fun dispatchForegroundRecallWatchCheck(slotLabel: String): Boolean {
            val inst = activeForegroundInstance ?: return false
            val ch = inst.methodChannel ?: return false
            inst.runOnUiThread {
                ch.invokeMethod("runScheduledRecallWatchCheck", slotLabel)
            }
            return true
        }

        fun hasCalendarPermissions(context: Context): Boolean {
            return context.checkSelfPermission(Manifest.permission.READ_CALENDAR) ==
                PackageManager.PERMISSION_GRANTED &&
                context.checkSelfPermission(Manifest.permission.WRITE_CALENDAR) ==
                PackageManager.PERMISSION_GRANTED
        }

        private fun findWritablePrimaryCalendarId(context: Context): Long? {
            if (!hasCalendarPermissions(context)) return null
            val projection = arrayOf(
                CalendarContract.Calendars._ID,
                CalendarContract.Calendars.IS_PRIMARY,
                CalendarContract.Calendars.VISIBLE,
                CalendarContract.Calendars.CALENDAR_ACCESS_LEVEL
            )
            val selection =
                "${CalendarContract.Calendars.CALENDAR_ACCESS_LEVEL} >= ? AND ${CalendarContract.Calendars.VISIBLE} = 1"
            val selectionArgs = arrayOf(CalendarContract.Calendars.CAL_ACCESS_CONTRIBUTOR.toString())
            val sortOrder =
                "${CalendarContract.Calendars.IS_PRIMARY} DESC, ${CalendarContract.Calendars._ID} ASC"

            try {
                context.contentResolver.query(
                    CalendarContract.Calendars.CONTENT_URI,
                    projection,
                    selection,
                    selectionArgs,
                    sortOrder
                )?.use { cursor ->
                    if (cursor.moveToFirst()) {
                        return cursor.getLong(0)
                    }
                }
                context.contentResolver.query(
                    CalendarContract.Calendars.CONTENT_URI,
                    projection,
                    "${CalendarContract.Calendars.CALENDAR_ACCESS_LEVEL} >= ?",
                    selectionArgs,
                    sortOrder
                )?.use { cursor ->
                    if (cursor.moveToFirst()) {
                        return cursor.getLong(0)
                    }
                }
            } catch (_: Exception) {
            }
            return null
        }

        private fun adjustSameDaySlotForConflicts(
            context: Context,
            calendarId: Long,
            desiredStartMs: Long,
            desiredEndMs: Long,
            timeZoneId: String
        ): Pair<Long, Long> {
            val durationMs = (desiredEndMs - desiredStartMs).coerceAtLeast(10 * 60_000L)
            val tz = try {
                TimeZone.getTimeZone(timeZoneId)
            } catch (_: Exception) {
                TimeZone.getDefault()
            }
            val dayStartCal = Calendar.getInstance(tz).apply {
                timeInMillis = desiredStartMs
                set(Calendar.HOUR_OF_DAY, 0)
                set(Calendar.MINUTE, 0)
                set(Calendar.SECOND, 0)
                set(Calendar.MILLISECOND, 0)
            }
            val dayEndCal = Calendar.getInstance(tz).apply {
                timeInMillis = desiredStartMs
                set(Calendar.HOUR_OF_DAY, 23)
                set(Calendar.MINUTE, 58)
                set(Calendar.SECOND, 0)
                set(Calendar.MILLISECOND, 0)
            }
            val maxEndMs = dayEndCal.timeInMillis

            val busy = mutableListOf<Pair<Long, Long>>()
            try {
                val builder = CalendarContract.Instances.CONTENT_URI.buildUpon()
                ContentUris.appendId(builder, dayStartCal.timeInMillis)
                ContentUris.appendId(builder, maxEndMs)
                context.contentResolver.query(
                    builder.build(),
                    arrayOf(
                        CalendarContract.Instances.BEGIN,
                        CalendarContract.Instances.END,
                        CalendarContract.Instances.CALENDAR_ID
                    ),
                    "${CalendarContract.Instances.CALENDAR_ID} = ?",
                    arrayOf(calendarId.toString()),
                    "${CalendarContract.Instances.BEGIN} ASC"
                )?.use { cursor ->
                    while (cursor.moveToNext()) {
                        val b = cursor.getLong(0)
                        val e = cursor.getLong(1)
                        if (e > b) busy.add(Pair(b, e))
                    }
                }
            } catch (_: Exception) {
                return Pair(desiredStartMs, desiredEndMs.coerceAtMost(maxEndMs))
            }

            if (busy.isEmpty()) {
                return Pair(desiredStartMs, desiredEndMs.coerceAtMost(maxEndMs))
            }

            var candidateStart = desiredStartMs
            val stepMs = 15 * 60_000L
            while (candidateStart + durationMs <= maxEndMs) {
                val candidateEnd = candidateStart + durationMs
                val overlaps = busy.any { (b, e) -> candidateStart < e && candidateEnd > b }
                if (!overlaps) {
                    return Pair(candidateStart, candidateEnd)
                }
                candidateStart += stepMs
            }

            return Pair(desiredStartMs, desiredEndMs.coerceAtMost(maxEndMs))
        }

        fun insertCalendarEventWithContext(
            context: Context,
            title: String,
            description: String,
            location: String,
            startEpochMs: Long,
            endEpochMs: Long,
            timeZoneId: String
        ): HashMap<String, Any?> {
            if (!hasCalendarPermissions(context)) {
                return hashMapOf(
                    "created" to false,
                    "reason" to "CALENDAR_PERMISSION_DENIED"
                )
            }
            val calId = findWritablePrimaryCalendarId(context)
                ?: return hashMapOf(
                    "created" to false,
                    "reason" to "NO_WRITABLE_CALENDAR"
                )

            val resolvedTz = if (timeZoneId.isNotBlank()) timeZoneId else TimeZone.getDefault().id
            val (adjStartMs, adjEndMs) = adjustSameDaySlotForConflicts(
                context = context,
                calendarId = calId,
                desiredStartMs = startEpochMs,
                desiredEndMs = endEpochMs,
                timeZoneId = resolvedTz
            )

            return try {
                val values = ContentValues().apply {
                    put(CalendarContract.Events.CALENDAR_ID, calId)
                    put(CalendarContract.Events.TITLE, title)
                    put(CalendarContract.Events.DESCRIPTION, description)
                    put(CalendarContract.Events.EVENT_LOCATION, location)
                    put(CalendarContract.Events.DTSTART, adjStartMs)
                    put(CalendarContract.Events.DTEND, adjEndMs)
                    put(CalendarContract.Events.EVENT_TIMEZONE, resolvedTz)
                    put(CalendarContract.Events.HAS_ALARM, 1)
                    put(
                        CalendarContract.Events.AVAILABILITY,
                        CalendarContract.Events.AVAILABILITY_BUSY
                    )
                }
                val eventUri =
                    context.contentResolver.insert(CalendarContract.Events.CONTENT_URI, values)
                val eventId = eventUri?.lastPathSegment?.toLongOrNull()
                if (eventId != null) {
                    try {
                        val reminderValues = ContentValues().apply {
                            put(CalendarContract.Reminders.EVENT_ID, eventId)
                            put(CalendarContract.Reminders.MINUTES, 15)
                            put(
                                CalendarContract.Reminders.METHOD,
                                CalendarContract.Reminders.METHOD_ALERT
                            )
                        }
                        context.contentResolver.insert(
                            CalendarContract.Reminders.CONTENT_URI,
                            reminderValues
                        )
                    } catch (_: Exception) {
                    }
                    hashMapOf(
                        "created" to true,
                        "eventId" to eventId.toString(),
                        "startEpochMs" to adjStartMs,
                        "endEpochMs" to adjEndMs,
                        "provider" to "android_calendar_provider"
                    )
                } else {
                    hashMapOf(
                        "created" to false,
                        "reason" to "INSERT_RETURNED_NULL"
                    )
                }
            } catch (e: Exception) {
                hashMapOf(
                    "created" to false,
                    "reason" to (e.localizedMessage ?: "INSERT_EXCEPTION")
                )
            }
        }
    }

    private var methodChannel: MethodChannel? = null
    private var authChannel: MethodChannel? = null
    private var notifChannel: MethodChannel? = null
    private var calendarChannel: MethodChannel? = null
    private var activeBiometricCancelSignal: android.os.CancellationSignal? = null
    private var pendingLaunchGuestId: String? = null
    private var pendingScheduledSlot: String? = null
    private var pendingOAuthRedirectUri: String? = null

    private var pendingSignInResult: MethodChannel.Result? = null
    private val pendingCalendarPermResults = mutableListOf<MethodChannel.Result>()
    private var pendingNotifPermResult: MethodChannel.Result? = null
    private var pendingDocPickerResult: MethodChannel.Result? = null
    private var pendingDriveScope: String = DEFAULT_DRIVE_SCOPE
    private var pendingConsentEmail: String? = null
    private var pendingConsentDisplayName: String? = null
    private var pendingConsentPhotoUrl: String? = null

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        MatchNotificationHelper.ensureChannelCreated(this)
        if (hasCalendarPermissions()) {
            getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE).edit()
                .putBoolean(KEY_CALENDAR_PERMISSION_PERMANENT, true)
                .putBoolean(KEY_CALENDAR_PROMPT_DISMISSED, true)
                .apply()
        }
        requestStartupRuntimePermissions()
        DailySearchAlarmReceiver.scheduleTwiceDailyAlarms(this)
        BackgroundMatchScanJobService.schedulePeriodicBackgroundScan(this)
        handleIncomingIntent(intent, isColdStart = true)
    }

    override fun onResume() {
        super.onResume()
        activeForegroundInstance = this
        notifChannel?.invokeMethod(
            "onNotificationPermissionChanged",
            MatchNotificationHelper.areNotificationsFullyEnabled(this)
        )
        if (hasCalendarPermissions()) {
            getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE).edit()
                .putBoolean(KEY_CALENDAR_PERMISSION_PERMANENT, true)
                .putBoolean(KEY_CALENDAR_PROMPT_DISMISSED, true)
                .apply()
            calendarChannel?.invokeMethod("onCalendarPermissionChanged", true)
        }
    }

    override fun onPause() {
        if (activeForegroundInstance === this) {
            activeForegroundInstance = null
        }
        super.onPause()
    }

    private fun requestStartupRuntimePermissions() {
        // Calendar permission is managed centrally by CalendarService so it is only asked once
        // and stays permanently active without racing or nagging on every app open.
        if (Build.VERSION.SDK_INT >= 33) {
            val prefs = getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
            val alreadyPromptedNotif = prefs.getBoolean(KEY_STARTUP_NOTIF_PROMPTED, false)
            val notifPerm = Manifest.permission.POST_NOTIFICATIONS
            if (!alreadyPromptedNotif &&
                checkSelfPermission(notifPerm) != PackageManager.PERMISSION_GRANTED
            ) {
                prefs.edit().putBoolean(KEY_STARTUP_NOTIF_PROMPTED, true).apply()
                requestPermissions(arrayOf(notifPerm), REQ_RUNTIME_PERMISSIONS)
            }
        }
    }

    private fun requestNotificationPermissionInteractive(callbackResult: MethodChannel.Result) {
        MatchNotificationHelper.ensureChannelCreated(this)
        if (Build.VERSION.SDK_INT < 33 ||
            checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS) == PackageManager.PERMISSION_GRANTED
        ) {
            callbackResult.success(MatchNotificationHelper.areNotificationsFullyEnabled(this))
            return
        }
        pendingNotifPermResult?.success(MatchNotificationHelper.areNotificationsFullyEnabled(this))
        pendingNotifPermResult = callbackResult
        requestPermissions(
            arrayOf(Manifest.permission.POST_NOTIFICATIONS),
            REQ_NOTIFICATION_PERMISSIONS
        )
    }

    private fun hasCalendarPermissions(): Boolean {
        return Companion.hasCalendarPermissions(this)
    }

    private fun requestCalendarPermissionsInteractive(callbackResult: MethodChannel.Result) {
        if (hasCalendarPermissions()) {
            getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE).edit()
                .putBoolean(KEY_CALENDAR_PERMISSION_PERMANENT, true)
                .putBoolean(KEY_CALENDAR_PROMPT_DISMISSED, true)
                .apply()
            callbackResult.success(true)
            return
        }
        val shouldDispatchDialog = pendingCalendarPermResults.isEmpty()
        pendingCalendarPermResults.add(callbackResult)
        if (shouldDispatchDialog) {
            requestPermissions(
                arrayOf(Manifest.permission.READ_CALENDAR, Manifest.permission.WRITE_CALENDAR),
                REQ_CALENDAR_PERMISSIONS
            )
        }
    }

    override fun onRequestPermissionsResult(
        requestCode: Int,
        permissions: Array<out String>,
        grantResults: IntArray
    ) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        val calGranted = hasCalendarPermissions()
        val notifGranted = MatchNotificationHelper.areNotificationsFullyEnabled(this)

        if (requestCode == REQ_CALENDAR_PERMISSIONS) {
            val prefs = getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
            val editor = prefs.edit().putBoolean(KEY_CALENDAR_PROMPT_DISMISSED, true)
            if (calGranted) {
                editor.putBoolean(KEY_CALENDAR_PERMISSION_PERMANENT, true)
            }
            editor.apply()
            calendarChannel?.invokeMethod("onCalendarPermissionChanged", calGranted)
            val callbacks = pendingCalendarPermResults.toList()
            pendingCalendarPermResults.clear()
            callbacks.forEach { cb ->
                try {
                    cb.success(calGranted)
                } catch (_: Exception) {
                }
            }
        }
        if (requestCode == REQ_NOTIFICATION_PERMISSIONS || requestCode == REQ_RUNTIME_PERMISSIONS) {
            notifChannel?.invokeMethod("onNotificationPermissionChanged", notifGranted)
        }
        if (requestCode == REQ_NOTIFICATION_PERMISSIONS) {
            val cb = pendingNotifPermResult
            pendingNotifPermResult = null
            cb?.success(notifGranted)
        }
    }

    private fun insertSameDayCallEvent(
        title: String,
        description: String,
        location: String,
        startEpochMs: Long,
        endEpochMs: Long,
        timeZoneId: String
    ): HashMap<String, Any?> {
        return insertCalendarEventWithContext(
            context = this,
            title = title,
            description = description,
            location = location,
            startEpochMs = startEpochMs,
            endEpochMs = endEpochMs,
            timeZoneId = timeZoneId
        )
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        handleIncomingIntent(intent, isColdStart = false)
    }

    private fun handleIncomingIntent(intent: Intent?, isColdStart: Boolean) {
        if (intent == null) return

        val data = intent.data
        if (data != null &&
            (data.host == "oauth2redirect" || data.path?.contains("oauth2redirect") == true)
        ) {
            val uriStr = data.toString()
            pendingOAuthRedirectUri = uriStr
            if (!isColdStart && authChannel != null) {
                authChannel?.invokeMethod("onOAuthRedirect", uriStr)
            }
            return
        }

        val slot = intent.getStringExtra(EXTRA_SCHEDULED_SLOT)
        if (!slot.isNullOrBlank()) {
            if (!isColdStart && methodChannel != null) {
                methodChannel?.invokeMethod("runScheduledDailySearch", slot)
            } else {
                pendingScheduledSlot = slot
            }
        }

        extractGuestIdFromIntent(intent)?.let { guestId ->
            if (!isColdStart && methodChannel != null) {
                methodChannel?.invokeMethod("openGuestMatches", guestId)
            } else {
                pendingLaunchGuestId = guestId
            }
        }
    }

    private fun extractGuestIdFromIntent(intent: Intent?): String? {
        if (intent == null) return null
        val fromExtra = intent.getStringExtra(EXTRA_GUEST_ID)
        if (!fromExtra.isNullOrBlank()) return fromExtra
        val data = intent.data
        if (data != null && data.scheme == "prestonscout" && data.host == "guest") {
            return data.pathSegments.firstOrNull()
        }
        return null
    }

    private fun buildGoogleSignInClient(driveScope: String): GoogleSignInClient {
        val builder = GoogleSignInOptions.Builder(GoogleSignInOptions.DEFAULT_SIGN_IN)
            .requestEmail()
            .requestProfile()
            .requestScopes(Scope(driveScope), Scope(DEFAULT_CALENDAR_SCOPE))
        return GoogleSignIn.getClient(this, builder.build())
    }

    private fun saveSelectedEmail(email: String?) {
        val prefs = getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
        if (email.isNullOrBlank()) {
            prefs.edit().remove(KEY_SIGNED_IN_EMAIL).apply()
        } else {
            prefs.edit().putString(KEY_SIGNED_IN_EMAIL, email.trim()).apply()
        }
    }

    private fun readSavedSelectedEmail(): String? {
        val prefs = getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
        val raw = prefs.getString(KEY_SIGNED_IN_EMAIL, null)
        return if (raw.isNullOrBlank()) null else raw.trim()
    }

    private fun computeSigningSha1(): String {
        return try {
            val signatures = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
                val pkgInfo = packageManager.getPackageInfo(
                    packageName,
                    PackageManager.GET_SIGNING_CERTIFICATES
                )
                pkgInfo.signingInfo?.apkContentsSigners ?: emptyArray()
            } else {
                val pkgInfo = packageManager.getPackageInfo(
                    packageName,
                    PackageManager.GET_SIGNATURES
                )
                pkgInfo.signatures ?: emptyArray()
            }
            if (signatures.isEmpty()) return ""
            val md = MessageDigest.getInstance("SHA-1")
            val digest = md.digest(signatures[0].toByteArray())
            digest.joinToString(":") { "%02X".format(it) }
        } catch (_: Exception) {
            ""
        }
    }

    private fun launchNativeAccountPicker(driveScope: String, callbackResult: MethodChannel.Result) {
        pendingDriveScope = driveScope
        pendingSignInResult = callbackResult
        try {
            val pickerIntent = AccountManager.newChooseAccountIntent(
                null,
                null,
                arrayOf("com.google"),
                null,
                null,
                null,
                null
            )
            startActivityForResult(pickerIntent, REQ_CHOOSE_GOOGLE_ACCOUNT)
        } catch (_: ActivityNotFoundException) {
            val client = buildGoogleSignInClient(driveScope)
            startActivityForResult(client.signInIntent, REQ_GOOGLE_SIGN_IN)
        } catch (e: Exception) {
            pendingSignInResult = null
            callbackResult.error(
                "ACCOUNT_PICKER_ERROR",
                e.localizedMessage ?: "Unable to open Google account chooser.",
                mapOf("packageName" to packageName, "sha1" to computeSigningSha1())
            )
        }
    }

    private fun fetchAccessTokenForEmailAsync(
        email: String,
        displayName: String?,
        photoUrl: String?,
        driveScope: String,
        invalidateToken: String?,
        allowInteractiveConsent: Boolean,
        callbackResult: MethodChannel.Result
    ) {
        val cleanEmail = email.trim()
        if (cleanEmail.isEmpty()) {
            runOnUiThread {
                callbackResult.error("NO_ACCOUNT", "Google account email unavailable.", null)
            }
            return
        }

        val androidAccount = Account(cleanEmail, "com.google")
        Thread {
            try {
                if (!invalidateToken.isNullOrBlank()) {
                    try {
                        GoogleAuthUtil.clearToken(applicationContext, invalidateToken)
                    } catch (_: Exception) {
                    }
                }
                val oauthScope =
                    "oauth2:$driveScope $DEFAULT_CALENDAR_SCOPE https://www.googleapis.com/auth/userinfo.email https://www.googleapis.com/auth/userinfo.profile"
                val token = GoogleAuthUtil.getToken(applicationContext, androidAccount, oauthScope)
                saveSelectedEmail(cleanEmail)
                val resolvedName = if (!displayName.isNullOrBlank()) displayName else cleanEmail
                val payload = hashMapOf<String, Any?>(
                    "signedIn" to true,
                    "keepSignedInPermanently" to true,
                    "email" to cleanEmail,
                    "displayName" to resolvedName,
                    "photoUrl" to (photoUrl ?: ""),
                    "accessToken" to token,
                    "authMethod" to "native_google_sso"
                )
                runOnUiThread {
                    callbackResult.success(payload)
                }
            } catch (recoverable: UserRecoverableAuthException) {
                val consentIntent = recoverable.intent
                if (allowInteractiveConsent && consentIntent != null) {
                    runOnUiThread {
                        pendingConsentEmail = cleanEmail
                        pendingConsentDisplayName = displayName
                        pendingConsentPhotoUrl = photoUrl
                        pendingSignInResult = callbackResult
                        pendingDriveScope = driveScope
                        startActivityForResult(consentIntent, REQ_GOOGLE_CONSENT)
                    }
                } else {
                    runOnUiThread {
                        callbackResult.success(hashMapOf<String, Any?>("signedIn" to false))
                    }
                }
            } catch (ioEx: java.io.IOException) {
                // Transient offline / network interruption — keep user's permanent login active
                val payload = hashMapOf<String, Any?>(
                    "signedIn" to false,
                    "transientError" to true,
                    "selectedEmail" to cleanEmail,
                    "nativeAuthError" to (ioEx.localizedMessage ?: "Network temporarily unavailable")
                )
                runOnUiThread {
                    callbackResult.success(payload)
                }
            } catch (e: Exception) {
                // Occurs when (packageName, SHA-1) has not been registered as an Android OAuth 2.0 Client yet.
                // Return structured payload with selectedEmail so Flutter can chain straight into
                // Device Code / PKCE / Server Sync or display the 1-time OAuth setup guide.
                val payload = hashMapOf<String, Any?>(
                    "signedIn" to false,
                    "needsOAuthClientSetup" to true,
                    "selectedEmail" to cleanEmail,
                    "packageName" to packageName,
                    "sha1" to computeSigningSha1(),
                    "nativeAuthError" to (e.localizedMessage ?: e.javaClass.simpleName)
                )
                runOnUiThread {
                    callbackResult.success(payload)
                }
            }
        }.start()
    }

    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        super.onActivityResult(requestCode, resultCode, data)

        if (requestCode == REQ_CHOOSE_GOOGLE_ACCOUNT) {
            val res = pendingSignInResult ?: return
            pendingSignInResult = null

            if (resultCode == Activity.RESULT_OK && data != null) {
                val email = data.getStringExtra(AccountManager.KEY_ACCOUNT_NAME)?.trim() ?: ""
                if (email.isNotEmpty()) {
                    saveSelectedEmail(email)
                    fetchAccessTokenForEmailAsync(
                        email = email,
                        displayName = null,
                        photoUrl = null,
                        driveScope = pendingDriveScope,
                        invalidateToken = null,
                        allowInteractiveConsent = true,
                        callbackResult = res
                    )
                    return
                }
            }

            res.error(
                "SIGN_IN_CANCELED",
                "Account selection was closed before choosing a Google account.",
                null
            )
            return
        }

        if (requestCode == REQ_GOOGLE_SIGN_IN) {
            val res = pendingSignInResult ?: return
            pendingSignInResult = null

            val task = GoogleSignIn.getSignedInAccountFromIntent(data)
            try {
                val account = task.getResult(ApiException::class.java)
                val email = account?.email?.trim() ?: ""
                if (email.isNotEmpty()) {
                    saveSelectedEmail(email)
                    fetchAccessTokenForEmailAsync(
                        email = email,
                        displayName = account?.displayName,
                        photoUrl = account?.photoUrl?.toString(),
                        driveScope = pendingDriveScope,
                        invalidateToken = null,
                        allowInteractiveConsent = true,
                        callbackResult = res
                    )
                } else {
                    res.error("SIGN_IN_NULL", "No Google account selected.", null)
                }
            } catch (apiEx: ApiException) {
                val code = apiEx.statusCode
                // Always check developer/configuration status codes BEFORE RESULT_CANCELED,
                // because Play Services sets resultCode=RESULT_CANCELED on statusCode=10!
                if (code == 10 || code == 12500) {
                    res.success(
                        hashMapOf<String, Any?>(
                            "signedIn" to false,
                            "needsOAuthClientSetup" to true,
                            "selectedEmail" to (readSavedSelectedEmail() ?: ""),
                            "packageName" to packageName,
                            "sha1" to computeSigningSha1(),
                            "nativeAuthError" to "GoogleSignIn status $code"
                        )
                    )
                } else if (code == 12501) {
                    res.error(
                        "SIGN_IN_CANCELED",
                        "Account selection was closed before choosing a Google account.",
                        null
                    )
                } else {
                    res.error(
                        "SIGN_IN_FAILED_$code",
                        "Google Sign-In error ($code): ${apiEx.localizedMessage}",
                        mapOf("packageName" to packageName, "sha1" to computeSigningSha1())
                    )
                }
            }
            return
        }

        if (requestCode == REQ_GOOGLE_CONSENT) {
            val res = pendingSignInResult ?: return
            val email = pendingConsentEmail
            val displayName = pendingConsentDisplayName
            val photoUrl = pendingConsentPhotoUrl
            pendingSignInResult = null
            pendingConsentEmail = null
            pendingConsentDisplayName = null
            pendingConsentPhotoUrl = null

            if (resultCode == Activity.RESULT_OK && !email.isNullOrBlank()) {
                fetchAccessTokenForEmailAsync(
                    email = email,
                    displayName = displayName,
                    photoUrl = photoUrl,
                    driveScope = pendingDriveScope,
                    invalidateToken = null,
                    allowInteractiveConsent = false,
                    callbackResult = res
                )
            } else {
                res.error("CONSENT_DENIED", "Google Drive storage permission was not granted.", null)
            }
            return
        }

        if (requestCode == REQ_PICK_DOCUMENT) {
            val cb = pendingDocPickerResult ?: return
            pendingDocPickerResult = null
            val uri = data?.data
            if (resultCode != Activity.RESULT_OK || uri == null) {
                cb.success(hashMapOf<String, Any?>("picked" to false))
                return
            }

            Thread {
                try {
                    var fileName = "uploaded-document"
                    var declaredSize = -1L
                    contentResolver.query(
                        uri,
                        arrayOf(OpenableColumns.DISPLAY_NAME, OpenableColumns.SIZE),
                        null,
                        null,
                        null
                    )?.use { cursor ->
                        if (cursor.moveToFirst()) {
                            val nameIdx = cursor.getColumnIndex(OpenableColumns.DISPLAY_NAME)
                            if (nameIdx >= 0 && !cursor.isNull(nameIdx)) {
                                val n = cursor.getString(nameIdx)?.trim()
                                if (!n.isNullOrEmpty()) fileName = n
                            }
                            val sizeIdx = cursor.getColumnIndex(OpenableColumns.SIZE)
                            if (sizeIdx >= 0 && !cursor.isNull(sizeIdx)) {
                                declaredSize = cursor.getLong(sizeIdx)
                            }
                        }
                    }

                    if (declaredSize > MAX_DOCUMENT_BYTES) {
                        runOnUiThread {
                            cb.error(
                                "FILE_TOO_LARGE",
                                "Document exceeds 18 MB limit. Please upload a smaller PDF, image, or text document.",
                                null
                            )
                        }
                        return@Thread
                    }

                    val mimeType = contentResolver.getType(uri) ?: "application/octet-stream"
                    val out = ByteArrayOutputStream()
                    contentResolver.openInputStream(uri)?.use { input ->
                        val buffer = ByteArray(16 * 1024)
                        var total = 0
                        while (true) {
                            val read = input.read(buffer)
                            if (read <= 0) break
                            total += read
                            if (total > MAX_DOCUMENT_BYTES) {
                                runOnUiThread {
                                    cb.error(
                                        "FILE_TOO_LARGE",
                                        "Document exceeds 18 MB limit. Please upload a smaller PDF, image, or text document.",
                                        null
                                    )
                                }
                                return@Thread
                            }
                            out.write(buffer, 0, read)
                        }
                    }

                    val bytes = out.toByteArray()
                    val b64 = Base64.encodeToString(bytes, Base64.NO_WRAP)
                    val payload = hashMapOf<String, Any?>(
                        "picked" to true,
                        "fileName" to fileName,
                        "mimeType" to mimeType,
                        "sizeBytes" to bytes.size,
                        "base64Data" to b64
                    )
                    runOnUiThread {
                        cb.success(payload)
                    }
                } catch (e: Exception) {
                    runOnUiThread {
                        cb.error(
                            "DOCUMENT_READ_ERROR",
                            e.localizedMessage ?: "Unable to read the selected document.",
                            null
                        )
                    }
                }
            }.start()
            return
        }
    }

    private fun launchNativeDocumentPicker(callbackResult: MethodChannel.Result) {
        pendingDocPickerResult?.success(hashMapOf<String, Any?>("picked" to false))
        pendingDocPickerResult = callbackResult
        try {
            val intent = Intent(Intent.ACTION_OPEN_DOCUMENT).apply {
                addCategory(Intent.CATEGORY_OPENABLE)
                type = "*/*"
                putExtra(
                    Intent.EXTRA_MIME_TYPES,
                    arrayOf(
                        "application/pdf",
                        "image/*",
                        "text/*",
                        "application/vnd.openxmlformats-officedocument.wordprocessingml.document",
                        "application/msword",
                        "application/json"
                    )
                )
            }
            startActivityForResult(intent, REQ_PICK_DOCUMENT)
        } catch (e: Exception) {
            pendingDocPickerResult = null
            callbackResult.error(
                "DOCUMENT_PICKER_ERROR",
                e.localizedMessage ?: "Unable to open system document picker.",
                null
            )
        }
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)

        // 1. Launcher Widget + Local Store Channel
        val channel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, CHANNEL)
        methodChannel = channel

        channel.setMethodCallHandler { call, result ->
            when (call.method) {
                "getInitialLaunchGuestId" -> {
                    val id = pendingLaunchGuestId
                    pendingLaunchGuestId = null
                    pendingScheduledSlot?.let { slot ->
                        pendingScheduledSlot = null
                        channel.invokeMethod("runScheduledDailySearch", slot)
                    }
                    result.success(id)
                }
                "readLocalStore" -> {
                    val file = File(filesDir, STORE_FILENAME)
                    val content = if (file.exists()) file.readText() else ""
                    result.success(content)
                }
                "writeLocalStore" -> {
                    val storeJson = call.argument<String>("storeJson") ?: "{}"
                    File(filesDir, STORE_FILENAME).writeText(storeJson)
                    result.success(true)
                }
                "updateWidgetGuests" -> {
                    val guestsJson = call.argument<String>("guestsJson") ?: "[]"
                    val prefs = getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
                    prefs.edit().putString(KEY_RECENT_TEN_JSON, guestsJson).apply()

                    val appWidgetManager = AppWidgetManager.getInstance(this)
                    val component = ComponentName(this, PrestonGuestWidgetProvider::class.java)
                    val appWidgetIds = appWidgetManager.getAppWidgetIds(component)
                    appWidgetManager.notifyAppWidgetViewDataChanged(
                        appWidgetIds,
                        R.id.widget_guest_list
                    )
                    PrestonGuestWidgetProvider.updateAllWidgets(this)
                    result.success(true)
                }
                "pickDocumentFile" -> {
                    launchNativeDocumentPicker(result)
                }
                else -> result.notImplemented()
            }
        }

        // 2. Native Google Single Sign-On + Drive Token Channel
        val gChannel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, AUTH_CHANNEL)
        authChannel = gChannel

        gChannel.setMethodCallHandler { call, result ->
            when (call.method) {
                "getSigningInfo" -> {
                    val redirect = pendingOAuthRedirectUri
                    pendingOAuthRedirectUri = null
                    result.success(
                        hashMapOf(
                            "packageName" to packageName,
                            "sha1" to computeSigningSha1(),
                            "pendingOAuthRedirect" to redirect,
                            "savedEmail" to readSavedSelectedEmail()
                        )
                    )
                }
                "signInWithGoogle" -> {
                    val driveScope = call.argument<String>("driveScope") ?: DEFAULT_DRIVE_SCOPE
                    launchNativeAccountPicker(driveScope, result)
                }
                "silentSignIn" -> {
                    val driveScope = call.argument<String>("driveScope") ?: DEFAULT_DRIVE_SCOPE
                    val invalidateToken = call.argument<String>("invalidateToken")
                    val emailHint = call.argument<String>("emailHint")?.trim()
                    val displayNameHint = call.argument<String>("displayNameHint")?.trim()
                    val photoUrlHint = call.argument<String>("photoUrlHint")?.trim()
                    val allowInteractive = call.argument<Boolean>("allowInteractiveConsent") ?: false

                    val savedEmail = readSavedSelectedEmail()
                    val lastAccount = GoogleSignIn.getLastSignedInAccount(this)
                    val targetEmail = emailHint?.takeIf { it.isNotEmpty() }
                        ?: savedEmail
                        ?: lastAccount?.email?.trim()

                    if (!targetEmail.isNullOrBlank()) {
                        val matchingLast = lastAccount?.takeIf {
                            it.email?.equals(targetEmail, ignoreCase = true) == true
                        }
                        fetchAccessTokenForEmailAsync(
                            email = targetEmail,
                            displayName = displayNameHint?.takeIf { it.isNotEmpty() }
                                ?: matchingLast?.displayName,
                            photoUrl = photoUrlHint?.takeIf { it.isNotEmpty() }
                                ?: matchingLast?.photoUrl?.toString(),
                            driveScope = driveScope,
                            invalidateToken = invalidateToken,
                            allowInteractiveConsent = allowInteractive,
                            callbackResult = result
                        )
                    } else {
                        val client = buildGoogleSignInClient(driveScope)
                        client.silentSignIn().addOnCompleteListener { task ->
                            if (task.isSuccessful && task.result?.email != null) {
                                val acct = task.result!!
                                fetchAccessTokenForEmailAsync(
                                    email = acct.email!!,
                                    displayName = acct.displayName,
                                    photoUrl = acct.photoUrl?.toString(),
                                    driveScope = driveScope,
                                    invalidateToken = invalidateToken,
                                    allowInteractiveConsent = allowInteractive,
                                    callbackResult = result
                                )
                            } else {
                                result.success(hashMapOf<String, Any?>("signedIn" to false))
                            }
                        }
                    }
                }
                "signOut" -> {
                    saveSelectedEmail(null)
                    val client = buildGoogleSignInClient(DEFAULT_DRIVE_SCOPE)
                    client.signOut().addOnCompleteListener {
                        result.success(true)
                    }
                }
                else -> result.notImplemented()
            }
        }

        // 3. Post-Initial-Search Match System Notification Channel
        val nChannel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, NOTIF_CHANNEL)
        notifChannel = nChannel
        nChannel.setMethodCallHandler { call, result ->
            when (call.method) {
                "requestNotificationPermission" -> {
                    requestNotificationPermissionInteractive(result)
                }
                "areNotificationsEnabled" -> {
                    result.success(MatchNotificationHelper.areNotificationsFullyEnabled(this))
                }
                "openNotificationSettings" -> {
                    result.success(MatchNotificationHelper.openAppNotificationSettings(this))
                }
                "showMatchNotification" -> {
                    val notifId = call.argument<Int>("notifId")
                        ?: (System.currentTimeMillis() % 1000000L).toInt()
                    val guestId = call.argument<String>("guestId") ?: ""
                    val guestName = call.argument<String>("guestName") ?: ""
                    val guestPhone = call.argument<String>("guestPhone") ?: ""
                    val vehicleModel = call.argument<String>("vehicleModel") ?: ""
                    val vehicleTitle = call.argument<String>("vehicleTitle") ?: ""
                    val price = call.argument<Number>("price")?.toDouble()
                    val location = call.argument<String>("location") ?: ""
                    val alertType = call.argument<String>("alertType") ?: "match_found"
                    val title = call.argument<String>("title") ?: ""
                    val body = call.argument<String>("body") ?: ""
                    val ok = MatchNotificationHelper.postMatchNotification(
                        context = this,
                        notifId = notifId,
                        guestId = guestId,
                        guestName = guestName,
                        guestPhone = guestPhone,
                        vehicleModel = vehicleModel,
                        vehicleTitle = vehicleTitle,
                        price = price,
                        location = location,
                        alertType = alertType,
                        fallbackTitle = title,
                        fallbackBody = body
                    )
                    result.success(ok)
                }
                else -> result.notImplemented()
            }
        }

        // 4. Calendar Permissions & Same-Day "Call Guest" Event Channel
        val cChannel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, CALENDAR_CHANNEL)
        calendarChannel = cChannel
        cChannel.setMethodCallHandler { call, result ->
            when (call.method) {
                "requestCalendarPermission" -> {
                    requestCalendarPermissionsInteractive(result)
                }
                "hasCalendarPermission" -> {
                    val osGranted = hasCalendarPermissions()
                    if (osGranted) {
                        getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE).edit()
                            .putBoolean(KEY_CALENDAR_PERMISSION_PERMANENT, true)
                            .putBoolean(KEY_CALENDAR_PROMPT_DISMISSED, true)
                            .apply()
                    }
                    result.success(osGranted)
                }
                "getPersistedCalendarPermissionState" -> {
                    val prefs = getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
                    val osGranted = hasCalendarPermissions()
                    if (osGranted) {
                        prefs.edit()
                            .putBoolean(KEY_CALENDAR_PERMISSION_PERMANENT, true)
                            .putBoolean(KEY_CALENDAR_PROMPT_DISMISSED, true)
                            .apply()
                    }
                    val permGranted =
                        osGranted || prefs.getBoolean(KEY_CALENDAR_PERMISSION_PERMANENT, false)
                    val dismissed =
                        permGranted || prefs.getBoolean(KEY_CALENDAR_PROMPT_DISMISSED, false)
                    result.success(
                        hashMapOf(
                            "osPermissionGranted" to osGranted,
                            "permanentGranted" to permGranted,
                            "promptDismissed" to dismissed
                        )
                    )
                }
                "savePersistedCalendarPermissionState" -> {
                    val prefs = getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
                    val argPerm = call.argument<Boolean>("permanentGranted") == true
                    val argDismissed = call.argument<Boolean>("promptDismissed") == true
                    val nextPerm =
                        argPerm || prefs.getBoolean(KEY_CALENDAR_PERMISSION_PERMANENT, false)
                    val nextDismissed =
                        nextPerm || argDismissed || prefs.getBoolean(KEY_CALENDAR_PROMPT_DISMISSED, false)
                    prefs.edit()
                        .putBoolean(KEY_CALENDAR_PERMISSION_PERMANENT, nextPerm)
                        .putBoolean(KEY_CALENDAR_PROMPT_DISMISSED, nextDismissed)
                        .apply()
                    result.success(true)
                }
                "createSameDayCallEvent" -> {
                    val title = call.argument<String>("title") ?: "Call Guest — Vehicle Match Found"
                    val description = call.argument<String>("description") ?: ""
                    val location = call.argument<String>("location") ?: "Preston Automotive Group"
                    val nowMs = System.currentTimeMillis()
                    val startEpochMs = call.argument<Number>("startEpochMs")?.toLong()
                        ?: (nowMs + 30 * 60_000L)
                    val endEpochMs = call.argument<Number>("endEpochMs")?.toLong()
                        ?: (startEpochMs + 30 * 60_000L)
                    val timeZoneId = call.argument<String>("timeZone") ?: TimeZone.getDefault().id
                    val resMap = insertSameDayCallEvent(
                        title = title,
                        description = description,
                        location = location,
                        startEpochMs = startEpochMs,
                        endEpochMs = endEpochMs,
                        timeZoneId = timeZoneId
                    )
                    result.success(resMap)
                }
                else -> result.notImplemented()
            }
        }

        // 5. Window Sticker Native PDF Page Renderer (android.graphics.pdf.PdfRenderer)
        val wsChannel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, WINDOW_STICKER_CHANNEL)
        wsChannel.setMethodCallHandler { call, result ->
            when (call.method) {
                "renderPdfPages" -> {
                    val pdfBytes = call.argument<ByteArray>("pdfBytes")
                    val maxPages = (call.argument<Number>("maxPages")?.toInt() ?: 4).coerceIn(1, 8)
                    val targetWidth = (call.argument<Number>("targetWidth")?.toInt() ?: 1600).coerceIn(720, 2400)
                    if (pdfBytes == null || pdfBytes.isEmpty()) {
                        result.success(emptyList<ByteArray>())
                        return@setMethodCallHandler
                    }
                    Thread {
                        var tempFile: File? = null
                        var pfd: android.os.ParcelFileDescriptor? = null
                        var renderer: android.graphics.pdf.PdfRenderer? = null
                        try {
                            tempFile = File.createTempFile("window_sticker_", ".pdf", cacheDir)
                            tempFile.writeBytes(pdfBytes)
                            pfd = android.os.ParcelFileDescriptor.open(
                                tempFile,
                                android.os.ParcelFileDescriptor.MODE_READ_ONLY
                            )
                            renderer = android.graphics.pdf.PdfRenderer(pfd)
                            val count = renderer.pageCount.coerceAtMost(maxPages)
                            val renderedPages = ArrayList<ByteArray>(count)
                            for (i in 0 until count) {
                                val page = renderer.openPage(i)
                                try {
                                    val w = targetWidth
                                    val aspect = if (page.width > 0) page.height.toDouble() / page.width.toDouble() else 1.3
                                    val h = (w * aspect).toInt().coerceIn(400, 3600)
                                    val bitmap = android.graphics.Bitmap.createBitmap(
                                        w,
                                        h,
                                        android.graphics.Bitmap.Config.ARGB_8888
                                    )
                                    val canvas = android.graphics.Canvas(bitmap)
                                    canvas.drawColor(android.graphics.Color.WHITE)
                                    page.render(
                                        bitmap,
                                        null,
                                        null,
                                        android.graphics.pdf.PdfRenderer.Page.RENDER_MODE_FOR_DISPLAY
                                    )
                                    val out = ByteArrayOutputStream()
                                    bitmap.compress(android.graphics.Bitmap.CompressFormat.PNG, 92, out)
                                    bitmap.recycle()
                                    renderedPages.add(out.toByteArray())
                                } finally {
                                    page.close()
                                }
                            }
                            runOnUiThread {
                                result.success(renderedPages)
                            }
                        } catch (e: Exception) {
                            runOnUiThread {
                                result.success(emptyList<ByteArray>())
                            }
                        } finally {
                            try { renderer?.close() } catch (_: Exception) {}
                            try { pfd?.close() } catch (_: Exception) {}
                            try { tempFile?.delete() } catch (_: Exception) {}
                        }
                    }.start()
                }
                "convertHtmlToPdf" -> {
                    val html = call.argument<String>("html") ?: ""
                    if (html.isBlank()) {
                        result.success(ByteArray(0))
                        return@setMethodCallHandler
                    }
                    runOnUiThread {
                        var completed = false
                        var activeWebView: android.webkit.WebView? = null
                        fun finishOnce(bytes: ByteArray) {
                            if (completed) return
                            completed = true
                            try {
                                activeWebView?.stopLoading()
                                activeWebView?.destroy()
                            } catch (_: Exception) {}
                            activeWebView = null
                            result.success(bytes)
                        }
                        try {
                            try {
                                android.webkit.WebView.enableSlowWholeDocumentDraw()
                            } catch (_: Exception) {}
                            val webView = android.webkit.WebView(this@MainActivity)
                            activeWebView = webView
                            webView.settings.javaScriptEnabled = false
                            webView.settings.loadsImagesAutomatically = true
                            webView.settings.domStorageEnabled = false
                            webView.settings.useWideViewPort = true
                            webView.settings.loadWithOverviewMode = true

                            val pageWidth = 1080
                            val pageHeight = 1480
                            webView.measure(
                                android.view.View.MeasureSpec.makeMeasureSpec(
                                    pageWidth,
                                    android.view.View.MeasureSpec.EXACTLY
                                ),
                                android.view.View.MeasureSpec.makeMeasureSpec(
                                    pageHeight,
                                    android.view.View.MeasureSpec.EXACTLY
                                )
                            )
                            webView.layout(0, 0, pageWidth, pageHeight)

                            val handler = android.os.Handler(android.os.Looper.getMainLooper())
                            val timeoutRunnable = Runnable {
                                finishOnce(ByteArray(0))
                            }
                            handler.postDelayed(timeoutRunnable, 12000L)

                            webView.webViewClient = object : android.webkit.WebViewClient() {
                                override fun onPageFinished(view: android.webkit.WebView?, url: String?) {
                                    handler.postDelayed({
                                        if (completed) return@postDelayed
                                        handler.removeCallbacks(timeoutRunnable)
                                        try {
                                            val scale = if (webView.scale > 0f) webView.scale else resources.displayMetrics.density
                                            val rawHeight = (webView.contentHeight * scale).toInt()
                                            val maxDocHeight = pageHeight * 12
                                            val totalHeight = rawHeight.coerceIn(pageHeight, maxDocHeight)
                                            webView.measure(
                                                android.view.View.MeasureSpec.makeMeasureSpec(
                                                    pageWidth,
                                                    android.view.View.MeasureSpec.EXACTLY
                                                ),
                                                android.view.View.MeasureSpec.makeMeasureSpec(
                                                    totalHeight,
                                                    android.view.View.MeasureSpec.EXACTLY
                                                )
                                            )
                                            webView.layout(0, 0, pageWidth, totalHeight)

                                            val pageCount = ((totalHeight + pageHeight - 1) / pageHeight).coerceIn(1, 12)
                                            val pdfDoc = android.graphics.pdf.PdfDocument()
                                            try {
                                                for (idx in 0 until pageCount) {
                                                    val info = android.graphics.pdf.PdfDocument.PageInfo.Builder(
                                                        pageWidth,
                                                        pageHeight,
                                                        idx + 1
                                                    ).create()
                                                    val page = pdfDoc.startPage(info)
                                                    page.canvas.drawColor(android.graphics.Color.WHITE)
                                                    page.canvas.save()
                                                    page.canvas.translate(0f, -(idx * pageHeight).toFloat())
                                                    webView.draw(page.canvas)
                                                    page.canvas.restore()
                                                    pdfDoc.finishPage(page)
                                                }
                                                val out = ByteArrayOutputStream()
                                                pdfDoc.writeTo(out)
                                                finishOnce(out.toByteArray())
                                            } finally {
                                                try { pdfDoc.close() } catch (_: Exception) {}
                                            }
                                        } catch (_: Exception) {
                                            finishOnce(ByteArray(0))
                                        }
                                    }, 380L)
                                }
                            }
                            webView.loadDataWithBaseURL(
                                "https://www.autocheck.com/",
                                html,
                                "text/html",
                                "UTF-8",
                                null
                            )
                        } catch (_: Exception) {
                            finishOnce(ByteArray(0))
                        }
                    }
                }
                "saveFileToDownloads" -> {
                    val bytes = call.argument<ByteArray>("bytes")
                    val rawName = (call.argument<String>("fileName") ?: "AutoCheck-Report.pdf").trim()
                    val mimeType = (call.argument<String>("mimeType") ?: "application/pdf").trim()
                    if (bytes == null || bytes.isEmpty()) {
                        result.success(mapOf("ok" to false, "displayPath" to "", "uri" to ""))
                        return@setMethodCallHandler
                    }
                    val safeName = rawName.replace(Regex("[^A-Za-z0-9._-]"), "_").ifBlank { "AutoCheck-Report.pdf" }
                    Thread {
                        try {
                            var savedUriStr = ""
                            val displayPath = "Downloads/$safeName"
                            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                                val values = ContentValues().apply {
                                    put(android.provider.MediaStore.MediaColumns.DISPLAY_NAME, safeName)
                                    put(android.provider.MediaStore.MediaColumns.MIME_TYPE, mimeType)
                                    put(
                                        android.provider.MediaStore.MediaColumns.RELATIVE_PATH,
                                        android.os.Environment.DIRECTORY_DOWNLOADS
                                    )
                                    put(android.provider.MediaStore.MediaColumns.IS_PENDING, 1)
                                }
                                val itemUri = contentResolver.insert(
                                    android.provider.MediaStore.Downloads.EXTERNAL_CONTENT_URI,
                                    values
                                )
                                if (itemUri != null) {
                                    contentResolver.openOutputStream(itemUri)?.use { os ->
                                        os.write(bytes)
                                        os.flush()
                                    }
                                    val doneValues = ContentValues().apply {
                                        put(android.provider.MediaStore.MediaColumns.IS_PENDING, 0)
                                    }
                                    contentResolver.update(itemUri, doneValues, null, null)
                                    savedUriStr = itemUri.toString()
                                }
                            } else {
                                val dir = android.os.Environment.getExternalStoragePublicDirectory(
                                    android.os.Environment.DIRECTORY_DOWNLOADS
                                )
                                if (!dir.exists()) dir.mkdirs()
                                val outFile = File(dir, safeName)
                                outFile.writeBytes(bytes)
                                savedUriStr = Uri.fromFile(outFile).toString()
                            }
                            val ok = savedUriStr.isNotEmpty()
                            runOnUiThread {
                                result.success(
                                    mapOf(
                                        "ok" to ok,
                                        "displayPath" to if (ok) displayPath else "",
                                        "uri" to savedUriStr
                                    )
                                )
                            }
                        } catch (_: Exception) {
                            runOnUiThread {
                                result.success(mapOf("ok" to false, "displayPath" to "", "uri" to ""))
                            }
                        }
                    }.start()
                }
                "printHtmlReport" -> {
                    val html = call.argument<String>("html") ?: ""
                    val jobName = (call.argument<String>("jobName") ?: "AutoCheck History Report").trim()
                    if (html.isBlank()) {
                        result.success(false)
                        return@setMethodCallHandler
                    }
                    runOnUiThread {
                        try {
                            val webView = android.webkit.WebView(this@MainActivity)
                            webView.settings.javaScriptEnabled = false
                            webView.settings.loadsImagesAutomatically = true
                            webView.webViewClient = object : android.webkit.WebViewClient() {
                                var printed = false
                                override fun onPageFinished(view: android.webkit.WebView?, url: String?) {
                                    if (printed) return
                                    printed = true
                                    try {
                                        val pm = getSystemService(Context.PRINT_SERVICE) as? android.print.PrintManager
                                        if (pm != null) {
                                            val adapter = webView.createPrintDocumentAdapter(jobName)
                                            pm.print(
                                                jobName,
                                                adapter,
                                                android.print.PrintAttributes.Builder().build()
                                            )
                                        }
                                    } catch (_: Exception) {}
                                }
                            }
                            webView.loadDataWithBaseURL(
                                "https://www.autocheck.com/",
                                html,
                                "text/html",
                                "UTF-8",
                                null
                            )
                            result.success(true)
                        } catch (_: Exception) {
                            result.success(false)
                        }
                    }
                }
                else -> result.notImplemented()
            }
        }

        // 6. Native Biometric Authentication Channel (Fingerprint & Face Authentication)
        val bioChannel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, BIOMETRIC_CHANNEL)
        bioChannel.setMethodCallHandler { call, result ->
            when (call.method) {
                "getBiometricStatus" -> {
                    result.success(queryDeviceBiometricStatus())
                }
                "authenticateBiometric" -> {
                    val title = call.argument<String>("title")?.takeIf { it.isNotBlank() }
                        ?: "Biometric Sign-In"
                    val subtitle = call.argument<String>("subtitle")?.takeIf { it.isNotBlank() }
                        ?: "Verify fingerprint or face to sign in"
                    val description = call.argument<String>("description") ?: ""
                    val negativeLabel = call.argument<String>("negativeButtonText")?.takeIf { it.isNotBlank() }
                        ?: "Cancel"
                    launchNativeBiometricPrompt(
                        title = title,
                        subtitle = subtitle,
                        description = description,
                        negativeLabel = negativeLabel,
                        callbackResult = result
                    )
                }
                "openBiometricEnrollSettings" -> {
                    result.success(openDeviceBiometricEnrollSettings())
                }
                "cancelBiometricPrompt" -> {
                    try {
                        activeBiometricCancelSignal?.cancel()
                    } catch (_: Exception) {}
                    activeBiometricCancelSignal = null
                    result.success(true)
                }
                else -> result.notImplemented()
            }
        }
    }

    private fun queryDeviceBiometricStatus(): HashMap<String, Any?> {
        val pm = packageManager
        val hasFingerprintFeature = pm.hasSystemFeature(PackageManager.FEATURE_FINGERPRINT)
        val hasFaceFeature = pm.hasSystemFeature("android.hardware.biometrics.face")
        val hasIrisFeature = pm.hasSystemFeature("android.hardware.biometrics.iris")

        var available = false
        var enrolled = false
        var status = "unavailable"

        try {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
                val bm = getSystemService(android.hardware.biometrics.BiometricManager::class.java)
                val authenticators =
                    android.hardware.biometrics.BiometricManager.Authenticators.BIOMETRIC_STRONG or
                        android.hardware.biometrics.BiometricManager.Authenticators.BIOMETRIC_WEAK
                when (bm?.canAuthenticate(authenticators)) {
                    android.hardware.biometrics.BiometricManager.BIOMETRIC_SUCCESS -> {
                        available = true
                        enrolled = true
                        status = "ready"
                    }
                    android.hardware.biometrics.BiometricManager.BIOMETRIC_ERROR_NONE_ENROLLED -> {
                        available = true
                        enrolled = false
                        status = "none_enrolled"
                    }
                    android.hardware.biometrics.BiometricManager.BIOMETRIC_ERROR_HW_UNAVAILABLE -> {
                        available = hasFingerprintFeature || hasFaceFeature || hasIrisFeature
                        enrolled = false
                        status = "hw_unavailable"
                    }
                    else -> {
                        available = false
                        enrolled = false
                        status = "no_hardware"
                    }
                }
            } else if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                val bm = getSystemService(android.hardware.biometrics.BiometricManager::class.java)
                when (bm?.canAuthenticate()) {
                    android.hardware.biometrics.BiometricManager.BIOMETRIC_SUCCESS -> {
                        available = true
                        enrolled = true
                        status = "ready"
                    }
                    android.hardware.biometrics.BiometricManager.BIOMETRIC_ERROR_NONE_ENROLLED -> {
                        available = true
                        enrolled = false
                        status = "none_enrolled"
                    }
                    else -> {
                        available = hasFingerprintFeature || hasFaceFeature
                        enrolled = false
                        status = "no_hardware"
                    }
                }
            } else {
                val fm = getSystemService(Context.FINGERPRINT_SERVICE) as? android.hardware.fingerprint.FingerprintManager
                if (fm != null && fm.isHardwareDetected) {
                    available = true
                    enrolled = fm.hasEnrolledFingerprints()
                    status = if (enrolled) "ready" else "none_enrolled"
                }
            }
        } catch (_: Exception) {
            available = hasFingerprintFeature || hasFaceFeature
        }

        val resolvedFingerprint = hasFingerprintFeature || (available && !hasFaceFeature)
        val resolvedFace = hasFaceFeature || (available && Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q && !hasFingerprintFeature)

        return hashMapOf(
            "available" to available,
            "enrolled" to enrolled,
            "hasFingerprint" to resolvedFingerprint,
            "hasFace" to resolvedFace,
            "status" to status
        )
    }

    private fun openDeviceBiometricEnrollSettings(): Boolean {
        return try {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
                val enrollIntent = Intent(android.provider.Settings.ACTION_BIOMETRIC_ENROLL).apply {
                    putExtra(
                        android.provider.Settings.EXTRA_BIOMETRIC_AUTHENTICATORS_ALLOWED,
                        android.hardware.biometrics.BiometricManager.Authenticators.BIOMETRIC_STRONG or
                            android.hardware.biometrics.BiometricManager.Authenticators.BIOMETRIC_WEAK
                    )
                }
                startActivity(enrollIntent)
                true
            } else {
                startActivity(Intent(android.provider.Settings.ACTION_SECURITY_SETTINGS))
                true
            }
        } catch (_: Exception) {
            try {
                startActivity(Intent(android.provider.Settings.ACTION_SETTINGS))
                true
            } catch (_: Exception) {
                false
            }
        }
    }

    private fun launchNativeBiometricPrompt(
        title: String,
        subtitle: String,
        description: String,
        negativeLabel: String,
        callbackResult: MethodChannel.Result
    ) {
        val statusMap = queryDeviceBiometricStatus()
        val isAvailable = statusMap["available"] == true
        val isEnrolled = statusMap["enrolled"] == true

        if (!isAvailable) {
            callbackResult.success(
                hashMapOf<String, Any?>(
                    "authenticated" to false,
                    "canceled" to false,
                    "status" to "no_hardware",
                    "error" to "Fingerprint or Face authentication hardware is not available on this device."
                )
            )
            return
        }
        if (!isEnrolled) {
            callbackResult.success(
                hashMapOf<String, Any?>(
                    "authenticated" to false,
                    "canceled" to false,
                    "status" to "none_enrolled",
                    "error" to "No fingerprint or face is enrolled on this device yet. Add one in Device Settings."
                )
            )
            return
        }

        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.P) {
            callbackResult.success(
                hashMapOf<String, Any?>(
                    "authenticated" to false,
                    "canceled" to false,
                    "status" to "unsupported_os",
                    "error" to "Biometric prompt requires Android 9 or newer."
                )
            )
            return
        }

        try {
            activeBiometricCancelSignal?.cancel()
        } catch (_: Exception) {}

        val completed = java.util.concurrent.atomic.AtomicBoolean(false)
        val finishOnce = { payload: HashMap<String, Any?> ->
            if (completed.compareAndSet(false, true)) {
                activeBiometricCancelSignal = null
                runOnUiThread {
                    callbackResult.success(payload)
                }
            }
        }

        try {
            val cancelSignal = android.os.CancellationSignal()
            activeBiometricCancelSignal = cancelSignal

            val builder = android.hardware.biometrics.BiometricPrompt.Builder(this)
                .setTitle(title)
                .setSubtitle(subtitle)
            if (description.isNotBlank()) {
                builder.setDescription(description)
            }
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
                builder.setAllowedAuthenticators(
                    android.hardware.biometrics.BiometricManager.Authenticators.BIOMETRIC_STRONG or
                        android.hardware.biometrics.BiometricManager.Authenticators.BIOMETRIC_WEAK
                )
            }
            builder.setNegativeButton(negativeLabel, mainExecutor) { _, _ ->
                finishOnce(
                    hashMapOf(
                        "authenticated" to false,
                        "canceled" to true,
                        "status" to "canceled",
                        "error" to "Biometric sign-in was canceled."
                    )
                )
            }

            val prompt = builder.build()
            prompt.authenticate(
                cancelSignal,
                mainExecutor,
                object : android.hardware.biometrics.BiometricPrompt.AuthenticationCallback() {
                    override fun onAuthenticationSucceeded(
                        authResult: android.hardware.biometrics.BiometricPrompt.AuthenticationResult?
                    ) {
                        finishOnce(
                            hashMapOf(
                                "authenticated" to true,
                                "canceled" to false,
                                "status" to "authenticated"
                            )
                        )
                    }

                    override fun onAuthenticationError(errorCode: Int, errString: CharSequence?) {
                        val isCanceled =
                            errorCode == android.hardware.biometrics.BiometricPrompt.BIOMETRIC_ERROR_CANCELED ||
                                errorCode == android.hardware.biometrics.BiometricPrompt.BIOMETRIC_ERROR_USER_CANCELED
                        finishOnce(
                            hashMapOf(
                                "authenticated" to false,
                                "canceled" to isCanceled,
                                "errorCode" to errorCode,
                                "status" to if (isCanceled) "canceled" else "error",
                                "error" to (errString?.toString()
                                    ?: if (isCanceled) "Biometric authentication canceled." else "Biometric authentication failed.")
                            )
                        )
                    }

                    override fun onAuthenticationFailed() {
                        // System prompt remains open so user can retry fingerprint or face
                    }
                }
            )
        } catch (e: Exception) {
            finishOnce(
                hashMapOf(
                    "authenticated" to false,
                    "canceled" to false,
                    "status" to "exception",
                    "error" to (e.localizedMessage ?: "Unable to open biometric prompt.")
                )
            )
        }
    }
}

