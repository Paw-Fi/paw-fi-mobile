package com.moneko.mobile

import android.content.Context
import android.os.Build
import android.security.KeyStoreException
import android.util.Log
import javax.crypto.AEADBadTagException
import androidx.work.BackoffPolicy
import androidx.work.Constraints
import androidx.work.NetworkType
import androidx.work.workDataOf
import android.content.SharedPreferences
import androidx.security.crypto.EncryptedSharedPreferences
import androidx.security.crypto.MasterKey
import com.google.crypto.tink.shaded.protobuf.InvalidProtocolBufferException
import androidx.work.ExistingWorkPolicy
import androidx.work.OneTimeWorkRequestBuilder
import androidx.work.WorkManager
import org.json.JSONArray
import org.json.JSONObject
import java.security.GeneralSecurityException
import java.util.concurrent.TimeUnit
import java.util.UUID

data class RecentNotificationApp(
    val packageName: String,
    val appLabel: String,
    val lastSeenAt: Long,
    val enabled: Boolean
)

class NotificationCaptureConfig internal constructor(
    context: Context,
    private val authPrefs: SharedPreferences?,
    internal val authStorageFailure: Map<String, Any>? = null,
) {
    private constructor(context: Context, storage: AuthStorage) :
        this(context, storage.preferences, storage.failure)

    constructor(context: Context) : this(context, createEncryptedPreferences(context))

    private data class AuthStorage(
        val preferences: SharedPreferences?,
        val failure: Map<String, Any>? = null,
    )

    companion object {
        // Listener, activity and cleanup workers create separate config instances.
        private val pendingCaptureLock = Any()
        private const val PREFS_NAME = "moneko_notification_capture"
        private const val AUTH_PREFS_NAME = "moneko_notification_capture_auth"
        private const val KEY_ENABLED = "notification_capture_enabled"
        private const val KEY_SCOPE_ID = "notification_default_scope_id"
        private const val KEY_SCOPE_NAME = "notification_default_scope_name"
        private const val KEY_IS_PORTFOLIO = "notification_default_is_portfolio"
        private const val KEY_ACCOUNT_ID = "notification_default_account_id"
        private const val KEY_ACCOUNT_NAME = "notification_default_account_name"
        private const val KEY_ACCOUNT_CURRENCY = "notification_default_account_currency"
        private const val KEY_SETTINGS_OWNER = "notification_settings_user_id"
        private const val KEY_RECENT_APPS = "recent_notification_packages"
        private const val KEY_ENABLED_PACKAGES = "enabled_notification_packages"
        private const val KEY_SUPABASE_URL = "supabase_url"
        private const val KEY_SUPABASE_ANON_KEY = "supabase_anon_key"
        private const val KEY_ACCESS_TOKEN = "access_token"
        private const val KEY_REFRESH_TOKEN = "refresh_token"
        private const val KEY_USER_ID = "user_id"
        private const val KEY_EXPIRES_AT = "expires_at"
        private const val KEY_AUTH_CONTEXT_VERSION = "auth_context_version"
        private const val KEY_AUTH_GENERATION = "auth_generation"
        private const val KEY_PENDING_CAPTURES = "pending_captures"
        private const val KEY_CAPTURE_REVISION = "capture_revision"
        private const val CLEANUP_WORK_PREFIX = "notification_capture_cleanup_"
        private const val MAX_PENDING_CAPTURES = 100
        internal const val PENDING_CAPTURE_TTL_MS = 30 * 24 * 60 * 60 * 1_000L

        internal fun isPendingCaptureExpired(queuedAt: Long, now: Long): Boolean =
            queuedAt <= 0 || now - queuedAt >= PENDING_CAPTURE_TTL_MS

        private fun createEncryptedPreferences(context: Context): AuthStorage {
            val masterKey = try {
                MasterKey.Builder(context).setKeyScheme(MasterKey.KeyScheme.AES256_GCM).build()
            } catch (error: Exception) {
                return AuthStorage(null, authStorageFailureDetails("master_key", error))
            }
            return openAuthStorage(
                open = {
                    EncryptedSharedPreferences.create(
                        context, AUTH_PREFS_NAME, masterKey,
                        EncryptedSharedPreferences.PrefKeyEncryptionScheme.AES256_SIV,
                        EncryptedSharedPreferences.PrefValueEncryptionScheme.AES256_GCM,
                    )
                },
                reset = { context.deleteSharedPreferences(AUTH_PREFS_NAME) },
            )
        }

        /**
         * A store whose keyset no longer matches this device's Keystore key (for example
         * restored from a backup made before it was excluded) fails on every launch.
         * It only caches credentials Flutter re-syncs and captures nobody can decrypt,
         * so reset it once, and only for a positively identified unreadable keyset.
         * Any other failure keeps the store and reports its diagnostics.
         *
         * Holds [pendingCaptureLock]: every queue and credential write in this
         * (single) process takes it, so none can interleave with the delete.
         */
        private fun openAuthStorage(
            open: () -> SharedPreferences,
            reset: () -> Unit,
        ): AuthStorage = synchronized(pendingCaptureLock) {
            var failure: Exception
            try {
                return AuthStorage(open())
            } catch (error: Exception) {
                failure = error
            }
            // A plain retry separates a flaky Keystore call from an unreadable store.
            try {
                return AuthStorage(open())
            } catch (error: Exception) {
                failure = error
            }
            if (isUnreadableKeysetFailure(failure)) {
                try {
                    Log.w("MonekoCaptureConfig", "Resetting unreadable capture store")
                    reset()
                    return AuthStorage(open())
                } catch (error: Exception) {
                    failure = error
                }
            }
            AuthStorage(null, authStorageFailureDetails("encrypted_preferences", failure))
        }

        internal fun openAuthStorageForTest(
            open: () -> SharedPreferences,
            reset: () -> Unit,
        ): Pair<SharedPreferences?, Map<String, Any>?> =
            openAuthStorage(open, reset).let { it.preferences to it.failure }

        // Tink 1.9 keyset read: a different Keystore key fails the GCM tag check,
        // corrupt bytes fail proto parsing. An unusable master key is a
        // java.security.KeyStoreException and must not discard the store.
        private const val TINK_CORRUPT_KEYSET = "invalid keyset, corrupted key material"

        internal fun isUnreadableKeysetFailure(error: Throwable): Boolean =
            generateSequence(error) { it.cause }.take(5).any {
                it is AEADBadTagException ||
                    it is InvalidProtocolBufferException ||
                    (it.javaClass == GeneralSecurityException::class.java &&
                        it.message == TINK_CORRUPT_KEYSET)
            }

        internal fun authStorageFailureDetails(stage: String, error: Exception): Map<String, Any> {
            // Messages and stack traces can contain file paths and key aliases.
            val causes = generateSequence<Throwable>(error) { it.cause }.take(5).toList()
            return buildMap {
                put("stage", stage)
                put("exceptionTypes", causes.map { it.javaClass.name })
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                    causes.filterIsInstance<KeyStoreException>().firstOrNull()?.let {
                        put("keyStoreErrorCode", it.numericErrorCode)
                    }
                }
            }
        }
    }

    /** The one settings file up to 6.0.3. The apps seen on this phone are still listed here. */
    private val phonePrefs: SharedPreferences =
        context.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
    internal val appContext = context.applicationContext

    /**
     * The signed-in account's settings: another account on this phone starts without any.
     * What 6.0.3 stored stays in the phone's file, for the account that owns it.
     */
    private val prefs: SharedPreferences
        get() {
            val owner = phonePrefs.getString(KEY_SETTINGS_OWNER, "").orEmpty()
            val ownsPhoneFile = if (owner.isBlank()) phonePrefs.contains(KEY_ENABLED) else owner == userId
            return if (ownsPhoneFile) phonePrefs else accountPrefs(userId)
        }

    private fun accountPrefs(userId: String): SharedPreferences =
        appContext.getSharedPreferences("${PREFS_NAME}_$userId", Context.MODE_PRIVATE)

    init {
        scheduleExistingPendingCaptureCleanup()
    }

    val isAuthStorageAvailable: Boolean
        get() = authPrefs != null

    var isEnabled: Boolean
        get() = prefs.getBoolean(KEY_ENABLED, false)
        set(value) = prefs.edit().putBoolean(KEY_ENABLED, value).apply()

    var scopeId: String
        get() = prefs.getString(KEY_SCOPE_ID, "personal") ?: "personal"
        set(value) = prefs.edit().putString(KEY_SCOPE_ID, value).apply()

    var scopeName: String
        get() = prefs.getString(KEY_SCOPE_NAME, "Personal") ?: "Personal"
        set(value) = prefs.edit().putString(KEY_SCOPE_NAME, value).apply()

    var isPortfolio: Boolean
        get() = prefs.getBoolean(KEY_IS_PORTFOLIO, false)
        set(value) = prefs.edit().putBoolean(KEY_IS_PORTFOLIO, value).apply()

    var accountId: String
        get() = prefs.getString(KEY_ACCOUNT_ID, "") ?: ""
        set(value) = prefs.edit().putString(KEY_ACCOUNT_ID, value).apply()

    var accountName: String
        get() = prefs.getString(KEY_ACCOUNT_NAME, "") ?: ""
        set(value) = prefs.edit().putString(KEY_ACCOUNT_NAME, value).apply()

    var accountCurrency: String
        get() = prefs.getString(KEY_ACCOUNT_CURRENCY, "") ?: ""
        set(value) = prefs.edit().putString(KEY_ACCOUNT_CURRENCY, value.trim().uppercase()).apply()

    /** The signed-in account that last changed the capture settings. */
    fun claimSettings() = prefs.edit().putString(KEY_SETTINGS_OWNER, userId).apply()

    fun eraseSettings(deletedUserId: String) {
        if (deletedUserId.isBlank()) return
        val ownsPhoneFile = phonePrefs.getString(KEY_SETTINGS_OWNER, null) == deletedUserId
        phonePrefs.edit().apply { if (ownsPhoneFile) clear() else remove(KEY_RECENT_APPS) }.apply()
        accountPrefs(deletedUserId).edit().clear().apply()
    }

    val supabaseUrl: String
        get() = authPrefs?.getString(KEY_SUPABASE_URL, "") ?: ""

    val supabaseAnonKey: String
        get() = authPrefs?.getString(KEY_SUPABASE_ANON_KEY, "") ?: ""

    val accessToken: String
        get() = authPrefs?.getString(KEY_ACCESS_TOKEN, "") ?: ""

    val userId: String
        get() = authPrefs?.getString(KEY_USER_ID, "") ?: ""

    val captureRevision: Long
        get() = authPrefs?.getLong(KEY_CAPTURE_REVISION, 0L) ?: 0L

    val expiresAt: Long
        get() = authPrefs?.getLong(KEY_EXPIRES_AT, 0L) ?: 0L

    internal val authGeneration: Long
        get() = authPrefs?.getLong(KEY_AUTH_GENERATION, 0L) ?: 0L

    internal fun updateAccessTokenForUser(
        expectedUserId: String,
        expectedGeneration: Long,
        token: String,
        tokenExpiresAt: Long,
        currentUrl: String? = null,
        currentAnonKey: String? = null,
    ): Boolean = synchronized(pendingCaptureLock) {
        val storage = authPrefs ?: return false
        if (expectedUserId.isBlank() || userId != expectedUserId ||
            authGeneration != expectedGeneration || token.isBlank() ||
            tokenExpiresAt <= System.currentTimeMillis() / 1000 + 30) return false
        storage.edit().putString(KEY_ACCESS_TOKEN, token)
            .putLong(KEY_EXPIRES_AT, tokenExpiresAt).apply {
                // Until the app is opened after an update, the stored ones are the old build's.
                if (!currentUrl.isNullOrBlank() && !currentAnonKey.isNullOrBlank()) {
                    putString(KEY_SUPABASE_URL, currentUrl)
                    putString(KEY_SUPABASE_ANON_KEY, currentAnonKey)
                }
            }.commit()
    }

    val isAccessTokenExpired: Boolean
        get() {
            val exp = expiresAt
            if (exp <= 0L) return false
            val now = System.currentTimeMillis() / 1000
            return now >= (exp - 30)
        }

    val hasCredentials: Boolean
        get() = supabaseUrl.isNotBlank() &&
            supabaseAnonKey.isNotBlank() &&
            accessToken.isNotBlank() &&
            userId.isNotBlank() &&
            authPrefs?.getInt(KEY_AUTH_CONTEXT_VERSION, 0) == 2

    val isReady: Boolean
        get() = isAuthStorageAvailable && hasCredentials

    fun accessTokenForUser(expectedUserId: String): String? = synchronized(pendingCaptureLock) {
        accessToken.takeIf {
            expectedUserId.isNotBlank() && userId == expectedUserId &&
                isReady && !isAccessTokenExpired && it.isNotBlank()
        }
    }

    fun getEnabledPackages(): Set<String> {
        val json = prefs.getString(KEY_ENABLED_PACKAGES, "[]") ?: "[]"
        return try {
            val arr = JSONArray(json)
            (0 until arr.length()).map { arr.getString(it) }.toSet()
        } catch (_: Exception) {
            emptySet()
        }
    }

    fun setEnabledPackages(packages: Set<String>) {
        val arr = JSONArray()
        packages.forEach { arr.put(it) }
        prefs.edit().putString(KEY_ENABLED_PACKAGES, arr.toString()).apply()
    }

    fun setPackageEnabled(packageName: String, enabled: Boolean) {
        val current = getEnabledPackages().toMutableSet()
        if (enabled) {
            current.add(packageName)
        } else {
            current.remove(packageName)
        }
        setEnabledPackages(current)
    }

    fun isPackageEnabled(packageName: String): Boolean {
        return getEnabledPackages().contains(packageName)
    }

    fun getRecentApps(): List<RecentNotificationApp> {
        val json = phonePrefs.getString(KEY_RECENT_APPS, "[]") ?: "[]"
        return try {
            val arr = JSONArray(json)
            val enabledSet = getEnabledPackages()
            (0 until arr.length()).map { i ->
                val obj = arr.getJSONObject(i)
                RecentNotificationApp(
                    packageName = obj.getString("packageName"),
                    appLabel = obj.optString("appLabel", obj.getString("packageName")),
                    lastSeenAt = obj.optLong("lastSeenAt", 0L),
                    enabled = enabledSet.contains(obj.getString("packageName"))
                )
            }.sortedByDescending { it.lastSeenAt }
        } catch (_: Exception) {
            emptyList()
        }
    }

    fun recordRecentApp(packageName: String, appLabel: String) {
        val apps = getRecentApps().toMutableList()
        val now = System.currentTimeMillis()
        val existingIndex = apps.indexOfFirst { it.packageName == packageName }
        if (existingIndex >= 0) {
            val existing = apps[existingIndex]
            apps[existingIndex] = existing.copy(
                appLabel = appLabel,
                lastSeenAt = now
            )
        } else {
            apps.add(
                RecentNotificationApp(
                    packageName = packageName,
                    appLabel = appLabel,
                    lastSeenAt = now,
                    enabled = false
                )
            )
        }

        val arr = JSONArray()
        apps.sortedByDescending { it.lastSeenAt }.take(50).forEach { app ->
            val obj = JSONObject()
            obj.put("packageName", app.packageName)
            obj.put("appLabel", app.appLabel)
            obj.put("lastSeenAt", app.lastSeenAt)
            arr.put(obj)
        }
        phonePrefs.edit().putString(KEY_RECENT_APPS, arr.toString()).apply()
    }

    fun toConfigMap(): Map<String, Any> {
        val base = mapOf(
            "enabled" to isEnabled,
            "scopeId" to scopeId,
            "scopeName" to scopeName,
            "isPortfolio" to isPortfolio,
            "accountId" to accountId,
            "accountName" to accountName,
            "accountCurrency" to accountCurrency,
            "hasAuthStorage" to isAuthStorageAvailable,
            "hasCredentials" to hasCredentials,
            "isReady" to isReady,
            "expiresAt" to expiresAt,
            "isAccessTokenExpired" to isAccessTokenExpired,
            "hasNotificationAccess" to false,
            "enabledPackages" to getEnabledPackages().toList(),
            "recentApps" to getRecentApps().map { app ->
                mapOf(
                    "packageName" to app.packageName,
                    "appLabel" to app.appLabel,
                    "lastSeenAt" to app.lastSeenAt,
                    "enabled" to app.enabled
                )
            }
        )
        // Stage and exception types only, so an unavailable store is diagnosable.
        return authStorageFailure?.let { base + ("authStorageFailure" to it) } ?: base
    }

    fun syncAuthContext(
        supabaseUrl: String,
        supabaseAnonKey: String,
        accessToken: String,
        userId: String,
        expiresAt: Long
    ) {
        synchronized(pendingCaptureLock) {
            val prefs = requireAuthPrefs()
            val previousUserId = prefs.getString(KEY_USER_ID, "") ?: ""
            prefs.edit().apply {
                putString(KEY_SUPABASE_URL, supabaseUrl)
                putString(KEY_SUPABASE_ANON_KEY, supabaseAnonKey)
                putString(KEY_ACCESS_TOKEN, accessToken)
                remove(KEY_REFRESH_TOKEN)
                putString(KEY_USER_ID, userId)
                putLong(KEY_EXPIRES_AT, expiresAt)
                putInt(KEY_AUTH_CONTEXT_VERSION, 2)
                if (previousUserId != userId) {
                    putLong(KEY_AUTH_GENERATION, authGeneration + 1)
                }
                if (previousUserId.isNotBlank() && previousUserId != userId) {
                    remove(KEY_CAPTURE_REVISION)
                }
                apply()
            }
        }
        // Settings from before owners were recorded are in force for this account.
        if (prefs.contains(KEY_ENABLED) && prefs.getString(KEY_SETTINGS_OWNER, "").isNullOrBlank()) claimSettings()
    }

    /** Invalidate in-flight credentials without discarding a failed transition's queue. */
    fun suspendAuthContext() {
        synchronized(pendingCaptureLock) {
            val storage = requireAuthPrefs()
            check(storage.edit()
                .putLong(KEY_AUTH_GENERATION, authGeneration + 1)
                .remove(KEY_ACCESS_TOKEN)
                .remove(KEY_EXPIRES_AT)
                .commit()) { "Capture credentials could not be suspended" }
        }
    }

    fun clearLegacyNativeSession() {
        synchronized(pendingCaptureLock) {
            authPrefs?.edit()?.apply {
                putLong(KEY_AUTH_GENERATION, authGeneration + 1)
                remove(KEY_ACCESS_TOKEN)
                remove(KEY_REFRESH_TOKEN)
                remove(KEY_EXPIRES_AT)
                remove(KEY_AUTH_CONTEXT_VERSION)
                apply()
            }
        }
    }

    fun enqueuePendingCapture(body: JSONObject, idempotencyKey: String): Boolean {
        synchronized(pendingCaptureLock) {
            val prefs = authPrefs ?: return false
            val captureUserId = body.optString("userId")
            if (captureUserId.isBlank() || captureUserId != userId) return false
            val records = readPendingCaptures()
            if ((0 until records.length()).any {
                    records.optJSONObject(it)?.optString("idempotencyKey") == idempotencyKey
                }) {
                return true
            }
            if ((0 until records.length()).count {
                    records.optJSONObject(it)?.optString("userId") == captureUserId
                } >= MAX_PENDING_CAPTURES) return false

            val recordId = UUID.randomUUID().toString()
            val queuedAt = System.currentTimeMillis()
            records.put(JSONObject().apply {
                put("id", recordId)
                put("idempotencyKey", idempotencyKey)
                put("userId", captureUserId)
                put("queuedAt", queuedAt)
                put("body", body)
            })
            val persisted = prefs.edit().putString(KEY_PENDING_CAPTURES, records.toString()).commit()
            if (!persisted) return false
            // Scheduling failure must not undo a successful durable write.
            // Construction/resume retries scheduling; reads still enforce the TTL.
            schedulePendingCaptureCleanup(recordId, queuedAt)
            schedulePendingCaptureRetry(recordId)
            return true
        }
    }

    /** The signed-in account's captures. Those of other accounts wait for their next sign-in. */
    fun getPendingCaptures(): List<Map<String, Any?>> {
        synchronized(pendingCaptureLock) {
            val records = readPendingCaptures()
            val owner = userId
            return (0 until records.length()).mapNotNull { index ->
                val record = records.optJSONObject(index) ?: return@mapNotNull null
                if (record.optString("userId") != owner) return@mapNotNull null
                val body = record.optJSONObject("body") ?: return@mapNotNull null
                mapOf(
                    "id" to record.optString("id"),
                    "idempotencyKey" to record.optString("idempotencyKey"),
                    "userId" to record.optString("userId"),
                    "queuedAt" to record.optLong("queuedAt"),
                    "body" to body.toString()
                )
            }
        }
    }

    /** Atomically acknowledge a response and publish its durable save revision. */
    fun completePendingCapture(recordId: String, owner: String, saved: Boolean): Long? {
        synchronized(pendingCaptureLock) {
            val prefs = authPrefs ?: return null
            if (owner != userId) return null
            val records = readPendingCaptures()
            val remaining = JSONArray()
            var found = false
            for (index in 0 until records.length()) {
                val record = records.optJSONObject(index) ?: continue
                if (record.optString("id") == recordId && record.optString("userId") == owner) {
                    found = true
                } else {
                    remaining.put(record)
                }
            }
            // TTL cleanup may remove a record while its request is in flight.
            // Still publish a confirmed save for the same actor.
            if (!found && !saved) return captureRevision
            val revision = captureRevision + if (saved) 1 else 0
            val persisted = prefs.edit()
                .putString(KEY_PENDING_CAPTURES, remaining.toString())
                .putLong(KEY_CAPTURE_REVISION, revision)
                .commit()
            return if (persisted) revision else null
        }
    }

    fun removePendingCaptures(ids: Set<String>) {
        synchronized(pendingCaptureLock) {
            if (ids.isEmpty()) return
            val prefs = authPrefs ?: return
            val records = readPendingCaptures()
            val remaining = JSONArray()
            for (index in 0 until records.length()) {
                val record = records.optJSONObject(index) ?: continue
                if (!ids.contains(record.optString("id"))) remaining.put(record)
            }
            prefs.edit().putString(KEY_PENDING_CAPTURES, remaining.toString()).commit()
        }
    }

    /** A deleted account never signs in again, so its captures have nowhere to go. */
    fun erasePendingCaptures(deletedUserId: String) {
        synchronized(pendingCaptureLock) {
            val records = readPendingCaptures()
            removePendingCaptures((0 until records.length()).mapNotNull(records::optJSONObject)
                .filter { it.optString("userId") == deletedUserId }
                .map { it.optString("id") }.toSet())
        }
    }

    fun removePendingCaptureByIdempotencyKey(idempotencyKey: String) {
        synchronized(pendingCaptureLock) {
            if (idempotencyKey.isBlank()) return
            val prefs = authPrefs ?: return
            val records = readPendingCaptures()
            val remaining = JSONArray()
            for (index in 0 until records.length()) {
                val record = records.optJSONObject(index) ?: continue
                if (record.optString("idempotencyKey") != idempotencyKey) remaining.put(record)
            }
            prefs.edit().putString(KEY_PENDING_CAPTURES, remaining.toString()).commit()
        }
    }

    private fun readPendingCaptures(): JSONArray {
        synchronized(pendingCaptureLock) {
            val json = authPrefs?.getString(KEY_PENDING_CAPTURES, "[]") ?: "[]"
            val records = try {
                JSONArray(json)
            } catch (_: Exception) {
                JSONArray()
            }
            val now = System.currentTimeMillis()
            val retained = JSONArray()
            for (index in 0 until records.length()) {
                val record = records.optJSONObject(index) ?: continue
                if (!isPendingCaptureExpired(record.optLong("queuedAt"), now)) {
                    retained.put(record)
                }
            }
            if (retained.length() != records.length()) {
                authPrefs?.edit()?.putString(KEY_PENDING_CAPTURES, retained.toString())?.commit()
            }
            return retained
        }
    }

    internal fun pruneExpiredPendingCaptures() {
        readPendingCaptures()
    }

    private fun scheduleExistingPendingCaptureCleanup() {
        val records = readPendingCaptures()
        val owner = userId
        for (index in 0 until records.length()) {
            val record = records.optJSONObject(index) ?: continue
            val recordId = record.optString("id")
            val queuedAt = record.optLong("queuedAt")
            if (recordId.isNotBlank() && queuedAt > 0) {
                schedulePendingCaptureCleanup(recordId, queuedAt)
                // Nothing can send another account's capture before it signs in again.
                if (record.optString("userId") == owner) schedulePendingCaptureRetry(recordId)
            }
        }
    }

    private fun schedulePendingCaptureCleanup(recordId: String, queuedAt: Long): Boolean {
        return try {
            val delayMs = (queuedAt + PENDING_CAPTURE_TTL_MS - System.currentTimeMillis())
                .coerceAtLeast(0L)
            val work = OneTimeWorkRequestBuilder<NotificationCaptureCleanupWorker>()
                .setInitialDelay(delayMs, TimeUnit.MILLISECONDS)
                .build()
            WorkManager.getInstance(appContext).enqueueUniqueWork(
                "$CLEANUP_WORK_PREFIX$recordId",
                ExistingWorkPolicy.KEEP,
                work,
            )
            true
        } catch (_: Exception) {
            false
        }
    }

    private fun schedulePendingCaptureRetry(recordId: String) {
        try {
            val work = OneTimeWorkRequestBuilder<NotificationCaptureRetryWorker>()
                .setInputData(workDataOf("captureId" to recordId))
                .setConstraints(Constraints.Builder().setRequiredNetworkType(NetworkType.CONNECTED).build())
                // Live dispatch remains immediate; this survives process death and network failure.
                .setInitialDelay(10, TimeUnit.SECONDS)
                .setBackoffCriteria(BackoffPolicy.EXPONENTIAL, 10, TimeUnit.SECONDS)
                .build()
            WorkManager.getInstance(appContext).enqueueUniqueWork(
                "notification_capture_retry_$recordId", ExistingWorkPolicy.KEEP, work,
            )
        } catch (_: Exception) {
            Log.w("MonekoCaptureConfig", "Retry scheduling unavailable; durable capture retained")
        }
    }

    fun clearSessionTokens() {
        synchronized(pendingCaptureLock) {
            authPrefs?.edit()?.apply {
                putLong(KEY_AUTH_GENERATION, authGeneration + 1)
                remove(KEY_ACCESS_TOKEN)
                remove(KEY_REFRESH_TOKEN)
                remove(KEY_EXPIRES_AT)
                remove(KEY_AUTH_CONTEXT_VERSION)
                remove(KEY_PENDING_CAPTURES)
                remove(KEY_CAPTURE_REVISION)
                apply()
            }
        }
    }

    fun clearAuthContext(): Boolean {
        synchronized(pendingCaptureLock) {
            val prefs = authPrefs ?: return false
            prefs.edit().apply {
                putLong(KEY_AUTH_GENERATION, authGeneration + 1)
                remove(KEY_SUPABASE_URL)
                remove(KEY_SUPABASE_ANON_KEY)
                remove(KEY_ACCESS_TOKEN)
                remove(KEY_REFRESH_TOKEN)
                remove(KEY_USER_ID)
                remove(KEY_EXPIRES_AT)
                remove(KEY_AUTH_CONTEXT_VERSION)
                remove(KEY_CAPTURE_REVISION)
                apply()
            }
            return true
        }
    }

    private fun requireAuthPrefs(): SharedPreferences {
        return authPrefs ?: throw IllegalStateException("AUTH_STORAGE_UNAVAILABLE")
    }

}
