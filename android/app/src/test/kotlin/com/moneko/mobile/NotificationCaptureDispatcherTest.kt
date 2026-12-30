package com.moneko.mobile

import android.content.Context
import androidx.work.WorkManager
import androidx.work.testing.WorkManagerTestInitHelper
import org.robolectric.RuntimeEnvironment
import org.json.JSONObject
import org.junit.Assert.*
import org.junit.Before
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.annotation.Config
import org.robolectric.shadows.ShadowSystemClock
import java.net.InetAddress
import java.net.ServerSocket
import java.time.Duration
import java.util.Collections
import java.util.concurrent.CountDownLatch
import java.util.concurrent.Future
import java.util.concurrent.TimeUnit
import kotlin.concurrent.thread

@RunWith(RobolectricTestRunner::class)
@Config(sdk = [28])
class NotificationCaptureDispatcherTest {
    private lateinit var config: NotificationCaptureConfig
    private val sent = mutableListOf<String>()
    private val requests = mutableListOf<String>()
    private val refreshes = mutableListOf<Boolean>()

    @Before
    fun setUp() {
        val context = RuntimeEnvironment.getApplication()
        val storage = context.getSharedPreferences("capture-test", Context.MODE_PRIVATE)
        storage.edit().clear().commit()
        config = NotificationCaptureConfig(context, storage)
        signIn("expired", -60)
        assertTrue(config.enqueuePendingCapture(JSONObject().apply {
            put("userId", "actor-1")
            put("idempotencyKey", "original-event")
            put("notification", JSONObject().put("text", "تم استلام ١٠ ر.س من أحمد"))
        }, "original-event"))
    }

    private fun signIn(token: String, remainingSeconds: Long, userId: String = "actor-1") {
        config.syncAuthContext("https://example.test", "anon", token, userId,
            System.currentTimeMillis() / 1000 + remainingSeconds)
    }

    private fun recover(config: NotificationCaptureConfig, userId: String, force: Boolean): String? {
        refreshes.add(force)
        assertTrue(config.updateAccessTokenForUser(userId, config.authGeneration,
            "fresh", System.currentTimeMillis() / 1000 + 3600))
        return config.accessTokenForUser(userId)
    }

    private fun send(url: String, key: String, token: String, body: JSONObject): Pair<Int, String> {
        assertEquals("https://example.test", url)
        assertEquals("anon", key)
        sent.add(token)
        requests.add(body.toString())
        return 200 to """{"success":true,"data":{"id":"saved-row"}}"""
    }

    @Test
    fun acknowledgedRefusalsRetireWithoutASaveAndExposeOnlyBoundedStages() {
        for ((reason, stage) in listOf(
            "missing_notification_attribution" to "missing_attribution",
            "ambiguous_notification_currency" to "unresolved_currency",
            "classification_conflict" to "unverified",
            "not_posted" to "ignored",
            "private-input" to "ignored",
        )) {
            val reply = JSONObject().put("success", true).put("ignored", true).put("reasonCode", reason)
            assertEquals(stage, NotificationCaptureDispatcher.acknowledgementStage(reply))
        }
        assertEquals("duplicate", NotificationCaptureDispatcher.acknowledgementStage(
            JSONObject().put("success", true).put("duplicate", true)))
        val result = NotificationCaptureDispatcher.drain(config, "actor-1",
            recoverAccessToken = ::recover, sendRequest = { _, _, _, _ ->
                200 to """{"success":true,"ignored":true,"reasonCode":"classification_conflict"}"""
            })
        assertEquals(0, result["synced"])
        assertEquals(0, result["remaining"])
        assertEquals(0L, config.captureRevision)
    }

    @Test
    fun expiredSessionSavesWithoutActivityOrForegroundReplay() {
        val original = config.getPendingCaptures().single()["body"]
        val result = NotificationCaptureDispatcher.drain(config, "actor-1",
            recoverAccessToken = ::recover, sendRequest = ::send)
        assertEquals(listOf(false), refreshes)
        assertEquals(listOf("fresh"), sent)
        assertEquals(listOf(original), requests)
        assertEquals(1, result["synced"])
        assertEquals(0, result["remaining"])
        assertEquals(1L, config.captureRevision)
    }

    @Test
    fun usableTokenDoesNotBootFlutter() {
        signIn("valid", 3600)
        NotificationCaptureDispatcher.drain(config, "actor-1",
            recoverAccessToken = { _, _, _ -> error("Must not start auth runtime") },
            sendRequest = ::send)
        assertEquals(listOf("valid"), sent)
    }

    @Test
    fun serverRejectionRefreshesOnceAndRetriesTheExactRequest() {
        signIn("rejected", 3600)
        NotificationCaptureDispatcher.drain(config, "actor-1",
            recoverAccessToken = ::recover,
            sendRequest = { url, key, token, body ->
                val response = send(url, key, token, body)
                if (sent.size == 1) 401 to "{}" else response
            })
        assertEquals(listOf(true), refreshes)
        assertEquals(listOf("rejected", "fresh"), sent)
        assertEquals(requests.first(), requests.last())
        assertTrue(config.getPendingCaptures().isEmpty())
    }

    @Test
    fun afterAnUpdateTheNewBuildsKeyIsUsedBeforeTheAppIsOpened() {
        // 6.0.3 left its key ("anon") behind. Its token has ended, or is still
        // valid and the server refuses the old key.
        for ((which, seconds) in listOf("ended" to -60L, "still valid" to 3600L)) {
            setUp()
            signIn("old-token", seconds)
            val keys = mutableListOf<String>()
            NotificationCaptureDispatcher.drain(config, "actor-1",
                recoverAccessToken = { config, userId, _ ->
                    NotificationCaptureSessionBridge.accept(config, userId, config.authGeneration, mapOf(
                        "userId" to userId, "accessToken" to "fresh",
                        "expiresAt" to System.currentTimeMillis() / 1000 + 3600,
                        "supabaseUrl" to "https://new.test", "supabaseAnonKey" to "sb_publishable_new"))
                },
                sendRequest = { url, key, _, _ ->
                    keys.add("$url $key")
                    if (key == "anon") 401 to """{"message":"Legacy API keys are disabled"}"""
                    else 200 to """{"success":true,"data":{"id":"saved-row"}}"""
                })
            assertEquals(which, "https://new.test sb_publishable_new", keys.last())
            assertEquals(which, if (which == "ended") 1 else 2, keys.size)
            assertTrue(which, config.getPendingCaptures().isEmpty())
            // The widget's hourly refresh reads the same key.
            assertEquals(which, "sb_publishable_new", config.supabaseAnonKey)
        }
    }

    @Test
    fun aReplyWithoutAKeyKeepsTheStoredOne() {
        for (key in listOf(null, "")) {
            assertEquals("fresh", NotificationCaptureSessionBridge.accept(config, "actor-1", config.authGeneration, mapOf(
                "userId" to "actor-1", "accessToken" to "fresh",
                "expiresAt" to System.currentTimeMillis() / 1000 + 3600,
                "supabaseUrl" to key, "supabaseAnonKey" to key)))
            assertEquals("https://example.test", config.supabaseUrl)
            assertEquals("anon", config.supabaseAnonKey)
        }
    }

    @Test
    fun repeated401RemainsQueuedWithoutRefreshLoop() {
        val result = NotificationCaptureDispatcher.drain(config, "actor-1",
            recoverAccessToken = ::recover,
            sendRequest = { url, key, token, body -> send(url, key, token, body); 401 to "{}" })
        assertEquals(listOf(false, true), refreshes)
        assertEquals(2, sent.size)
        assertEquals(1, result["remaining"])
        assertEquals(true, result["requiresSessionRefresh"])
        assertEquals(0L, config.captureRevision)
    }

    @Test
    fun offlineSessionRecoveryRetainsOriginalRecordForLaterRetry() {
        val before = config.getPendingCaptures()
        NotificationCaptureDispatcher.drain(config, "actor-1",
            recoverAccessToken = { _, _, _ -> null }, sendRequest = ::send)
        assertEquals(before, config.getPendingCaptures())
        assertTrue(sent.isEmpty())
        NotificationCaptureDispatcher.drain(config, "actor-1",
            recoverAccessToken = ::recover, sendRequest = ::send)
        assertTrue(config.getPendingCaptures().isEmpty())
    }

    @Test
    fun accountSwitchDuringRecoveryCannotDispatchOrRestoreOldCredentials() {
        val generation = config.authGeneration
        NotificationCaptureDispatcher.drain(config, "actor-1",
            recoverAccessToken = { _, _, _ ->
                signIn("other", 3600, "actor-2")
                assertFalse(config.updateAccessTokenForUser("actor-1", generation,
                    "stale", System.currentTimeMillis() / 1000 + 3600))
                "stale"
            }, sendRequest = ::send)
        assertTrue(sent.isEmpty())
        assertEquals("other", config.accessToken)
    }

    @Test
    fun logoutAndSameAccountLoginInvalidateTheOldGeneration() {
        val generation = config.authGeneration
        NotificationCaptureDispatcher.drain(config, "actor-1",
            recoverAccessToken = { _, _, _ ->
                config.clearAuthContext()
                signIn("new-login", 3600)
                assertFalse(config.updateAccessTokenForUser("actor-1", generation,
                    "stale", System.currentTimeMillis() / 1000 + 3600))
                "stale"
            }, sendRequest = ::send)
        assertTrue(sent.isEmpty())
        assertEquals("new-login", config.accessToken)
    }

    @Test
    fun stoppedWorkerCannotSendAfterSessionRecovery() {
        var stopped = false
        NotificationCaptureDispatcher.drain(config, "actor-1",
            recoverAccessToken = { cfg, actor, force ->
                recover(cfg, actor, force).also { stopped = true }
            }, sendRequest = ::send, isStopped = { stopped })
        assertTrue(sent.isEmpty())
        assertEquals(1, config.getPendingCaptures().size)
    }

    @Test
    fun failedSessionTransitionRetainsQueuedCaptureForTheOriginalActor() {
        val before = config.getPendingCaptures()
        val generation = config.authGeneration
        config.suspendAuthContext()
        assertNull(config.accessTokenForUser("actor-1"))
        assertFalse(config.updateAccessTokenForUser("actor-1", generation,
            "late-token", System.currentTimeMillis() / 1000 + 3600))
        assertEquals(before, config.getPendingCaptures())
        signIn("same-actor", 3600)
        NotificationCaptureDispatcher.drain(config, "actor-1", sendRequest = ::send)
        assertEquals(listOf("same-actor"), sent)
        assertTrue(config.getPendingCaptures().isEmpty())
    }

    @Test
    fun signingOutKeepsWaitingCapturesForTheirOwnAccount() {
        val original = config.getPendingCaptures().single()["body"]
        for (signOut in listOf(true, false)) {
            if (signOut) config.clearAuthContext()
            signIn("other", 3600, "actor-2")
            assertTrue(config.getPendingCaptures().isEmpty())
            val other = NotificationCaptureDispatcher.drain(config, "actor-2", sendRequest = ::send)
            assertEquals(0, other["remaining"])
            assertTrue(sent.isEmpty())
            signIn("again", 3600)
        }
        val result = NotificationCaptureDispatcher.drain(config, "actor-1", sendRequest = ::send)
        assertEquals(1, result["synced"])
        assertEquals(listOf("again"), sent)
        assertEquals(listOf(original), requests)
        assertTrue(config.getPendingCaptures().isEmpty())
    }

    @Test
    fun anotherAccountsWaitingCapturesDoNotHoldBackTheSignedInOne() {
        fun capture(userId: String, key: String) = config.enqueuePendingCapture(JSONObject().apply {
            put("userId", userId)
            put("notification", JSONObject().put("text", key))
        }, key)
        repeat(99) { assertTrue(capture("actor-1", "first-$it")) }
        assertFalse(capture("actor-1", "one too many"))
        config.clearAuthContext()
        signIn("other", 3600, "actor-2")

        assertTrue(capture("actor-2", "second account"))
        val result = NotificationCaptureDispatcher.drain(config, "actor-2", sendRequest = ::send)
        assertEquals(1, result["synced"])
        assertEquals("second account",
            JSONObject(requests.single()).getJSONObject("notification").getString("text"))
        signIn("again", 3600)
        assertEquals(100, config.getPendingCaptures().size)
    }

    @Test
    fun aCaptureStoredBy603IsSentAfterTheUpdateAndAfterSigningInAgain() {
        // The store as the 6.0.3 code wrote it.
        val body = """{"captureSource":"android_notification_listener","idempotencyKey":"actor-1|android_notification_listener|personal|5f2c","clientCreatedAt":"2026-12-25T09:24:11.935542Z","notification":{"packageName":"com.bank.app","sourceAppLabel":"Bank","isGroupSummary":false,"notificationKey":"0|com.bank.app|7|null|10123","externalSourceId":"0|com.bank.app|7|null|10123","notificationPostTime":"2026-12-25T08:06:40Z","title":"Kartenzahlung","text":"12,50 € bei REWE"},"accountId":null,"userId":"actor-1"}"""
        val context = RuntimeEnvironment.getApplication()
        val storage = context.getSharedPreferences("capture-603", Context.MODE_PRIVATE)
        storage.edit().putString("supabase_url", "https://example.test").putString("supabase_anon_key", "anon")
            .putString("access_token", "old").putString("user_id", "actor-1").putLong("expires_at", 1)
            .putInt("auth_context_version", 2).putLong("auth_generation", 1)
            .putString("pending_captures", """[{"id":"9f2d6a10-8b7a-4267-ba5c-2d735d1b7294","idempotencyKey":"actor-1|android_notification_listener|personal|5f2c","userId":"actor-1","queuedAt":${System.currentTimeMillis() - 3_600_000},"body":$body}]""")
            .commit()
        config = NotificationCaptureConfig(context, storage)
        assertEquals(1, config.getPendingCaptures().size)
        config.clearAuthContext()
        signIn("other", 3600, "actor-2")
        NotificationCaptureDispatcher.drain(config, "actor-2", sendRequest = ::send)
        signIn("again", 3600)
        repeat(2) { NotificationCaptureDispatcher.drain(config, "actor-1", sendRequest = ::send) }
        assertEquals(listOf("again"), sent)
        assertEquals(JSONObject(body).toString(), requests.single())
    }

    @Test
    fun aCaptureWaitsThirtyDaysToBeSent() {
        val context = RuntimeEnvironment.getApplication()
        val storage = context.getSharedPreferences("capture-test", Context.MODE_PRIVATE)
        fun waitingAfter(days: Long): Int {
            val queuedAt = System.currentTimeMillis() - days * 24 * 60 * 60 * 1_000L
            storage.edit().putString("pending_captures",
                """[{"id":"old","idempotencyKey":"old","userId":"actor-1","queuedAt":$queuedAt,"body":{"userId":"actor-1"}}]""").commit()
            return NotificationCaptureConfig(context, storage).getPendingCaptures().size
        }
        assertEquals(1, waitingAfter(29))
        assertEquals(0, waitingAfter(30))
    }

    @Test
    fun onlyTheSignedInAccountsCapturesAreRetriedInTheBackground() {
        val context = RuntimeEnvironment.getApplication()
        val storage = context.getSharedPreferences("capture-test", Context.MODE_PRIVATE)
        WorkManagerTestInitHelper.initializeTestWorkManager(context)
        val id = config.getPendingCaptures().single()["id"]
        fun retries(): Int {
            NotificationCaptureConfig(context, storage)
            return WorkManager.getInstance(context)
                .getWorkInfosForUniqueWork("notification_capture_retry_$id").get().size
        }
        config.clearAuthContext()
        assertEquals(0, retries())
        signIn("other", 3600, "actor-2")
        assertEquals(0, retries())
        signIn("again", 3600)
        assertEquals(1, retries())
    }

    @Test
    fun deletingAnAccountErasesOnlyItsWaitingCaptures() {
        config.clearAuthContext()
        config.erasePendingCaptures("actor-2")
        signIn("again", 3600)
        assertEquals(1, config.getPendingCaptures().size)
        config.clearAuthContext()
        config.erasePendingCaptures("actor-1")
        signIn("again", 3600)
        assertTrue(config.getPendingCaptures().isEmpty())
    }

    @Test
    fun aCaptureAlreadySavedInALeftSpaceIsRetiredAndSentOnce() {
        signIn("valid", 3600)
        var sent = 0
        repeat(2) {
            NotificationCaptureDispatcher.drain(config, "actor-1",
                sendRequest = { _, _, _, _ ->
                    sent += 1
                    403 to "{\"success\":false,\"code\":\"SAVED_NOT_ACCESSIBLE\"}"
                })
        }
        assertEquals(1, sent)
        assertTrue(config.getPendingCaptures().isEmpty())
    }

    @Test
    fun functionsRunNextToTheDatabaseUntilThatRegionFails() {
        val answers = ArrayDeque<String>()
        val regions = mutableListOf<String?>()
        ServerSocket(0, 1, InetAddress.getLoopbackAddress()).use { server ->
            thread(isDaemon = true) {
                runCatching {
                    while (true) server.accept().use { socket ->
                        val input = socket.getInputStream().bufferedReader(Charsets.ISO_8859_1)
                        val headers = generateSequence { input.readLine()?.ifEmpty { null } }
                            .drop(1).associate { it.substringBefore(": ").lowercase() to it.substringAfter(": ") }
                        repeat(headers.getValue("content-length").toInt()) { input.read() }
                        regions.add(headers["x-region"])
                        socket.getOutputStream().write(
                            "HTTP/1.1 ${answers.removeFirst()}\r\nContent-Length: 2\r\nConnection: close\r\n\r\n{}"
                                .toByteArray())
                    }
                }
            }
            config.syncAuthContext("http://127.0.0.1:${server.localPort}", "anon", "valid", "actor-1",
                System.currentTimeMillis() / 1000 + 3600)
            fun attempt(answer: String) {
                answers.add(answer)
                NotificationCaptureDispatcher.drain(config, "actor-1")
            }
            // An error of the function itself and too many calls keep the region.
            attempt("503 Error\r\nx-deno-execution-id: run-1")
            attempt("429 Too Many Requests")
            // Supabase answered in place of the function: the next calls name none.
            attempt("503 Service Unavailable")
            attempt("503 Error\r\nx-deno-execution-id: run-1")
            ShadowSystemClock.advanceBy(Duration.ofMinutes(11))
            attempt("503 Error\r\nx-deno-execution-id: run-1")
        }
        assertEquals(listOf("us-east-1", "us-east-1", "us-east-1", null, "us-east-1"), regions)
        assertEquals(1, config.getPendingCaptures().size)
    }

    /** The text of a captured notification, and a second one that waits next to the one from setUp. */
    private fun textOf(body: JSONObject) = body.getJSONObject("notification").getString("text")
    private fun captureSecond() = assertTrue(config.enqueuePendingCapture(JSONObject().apply {
        put("userId", "actor-1")
        put("notification", JSONObject().put("text", "second"))
    }, "second-event"))
    private fun submit(drain: () -> Map<String, Any>): Future<Map<String, Any>> =
        NotificationCaptureDispatcher.executor.submit(drain)

    @Test
    fun aNotificationIsSentWhileAnEarlierOneIsStillOnItsWay() {
        signIn("valid", 3600)
        captureSecond()
        val order = Collections.synchronizedList(mutableListOf<String>())
        val firstOnItsWay = CountDownLatch(1)
        val answerFirst = CountDownLatch(1)
        fun live() = submit {
            NotificationCaptureDispatcher.drain(config, "actor-1", waitForOthers = false,
                sendRequest = { _, _, _, body ->
                    order.add("sent " + textOf(body))
                    if (textOf(body) != "second") {
                        firstOnItsWay.countDown()
                        assertTrue(answerFirst.await(20, TimeUnit.SECONDS))
                    }
                    order.add("answered " + textOf(body))
                    200 to """{"success":true,"data":{"id":"row"}}"""
                })
        }
        val first = live()
        assertTrue(firstOnItsWay.await(20, TimeUnit.SECONDS))
        val second = live()
        try {
            second.get(5, TimeUnit.SECONDS)
        } finally {
            answerFirst.countDown()
        }
        first.get(20, TimeUnit.SECONDS)
        val earlier = "تم استلام ١٠ ر.س من أحمد"
        assertEquals(listOf("sent $earlier", "sent second", "answered second", "answered $earlier"), order)
        assertTrue(config.getPendingCaptures().isEmpty())
        assertEquals(2L, config.captureRevision)
    }

    @Test
    fun aNotificationOnItsWayIsNotSentAgainAndItsResultIsWaitedFor() {
        signIn("valid", 3600)
        val id = config.getPendingCaptures().single()["id"] as String
        val onItsWay = CountDownLatch(1)
        val answer = CountDownLatch(1)
        var sends = 0
        fun request(url: String, key: String, token: String, body: JSONObject): Pair<Int, String> {
            sends += 1
            onItsWay.countDown()
            assertTrue(answer.await(20, TimeUnit.SECONDS))
            return send(url, key, token, body)
        }
        val live = submit {
            NotificationCaptureDispatcher.drain(config, "actor-1", sendRequest = ::request, waitForOthers = false)
        }
        assertTrue(onItsWay.await(20, TimeUnit.SECONDS))
        // The next live notification leaves it alone; the retry worker, sign-out
        // and the app coming back wait until it is through.
        val next = submit {
            NotificationCaptureDispatcher.drain(config, "actor-1", sendRequest = ::request, waitForOthers = false)
        }
        assertEquals(1, next.get(5, TimeUnit.SECONDS)["remaining"])
        val worker = submit { NotificationCaptureDispatcher.drain(config, "actor-1", id, sendRequest = ::request) }
        Thread.sleep(200)
        assertFalse(worker.isDone)
        answer.countDown()
        assertEquals(1, live.get(20, TimeUnit.SECONDS)["synced"])
        val result = worker.get(20, TimeUnit.SECONDS)
        assertEquals(0, result["synced"])
        assertEquals(0, result["remaining"])
        assertEquals(1, sends)
        assertEquals(1L, config.captureRevision)
    }

    @Test
    fun notificationsSentSideBySideRenewTheSessionOnce() {
        for ((token, seconds) in listOf("ended" to -60L, "rejected" to 3600L)) {
            setUp()
            refreshes.clear()
            signIn(token, seconds)
            captureSecond()
            // Both are refused before either renews, or both find the session ended.
            val bothRefused = CountDownLatch(2)
            val tokens = Collections.synchronizedList(mutableListOf<String>())
            val runs = config.getPendingCaptures().map { record ->
                submit {
                    NotificationCaptureDispatcher.drain(config, "actor-1", record["id"] as String,
                        recoverAccessToken = { cfg, actor, force ->
                            Thread.sleep(200)
                            recover(cfg, actor, force)
                        },
                        sendRequest = { _, _, used, _ ->
                            tokens.add(used)
                            if (used == "fresh") 200 to """{"success":true,"data":{"id":"row"}}"""
                            else {
                                bothRefused.countDown()
                                assertTrue(bothRefused.await(5, TimeUnit.SECONDS))
                                401 to "{}"
                            }
                        })
                }
            }
            runs.forEach { assertEquals(token, 1, it.get(20, TimeUnit.SECONDS)["synced"]) }
            assertEquals(token, listOf(token == "rejected"), refreshes)
            assertEquals(token, 2, tokens.count { it == "fresh" })
            assertTrue(token, config.getPendingCaptures().isEmpty())
        }
    }

    @Test
    fun transientAndMalformedResponsesRetainRecordsButTerminalRejectionRetiresThem() {
        signIn("valid", 3600)
        for (response in listOf(503 to "{}", 429 to "{}", 409 to "REQUEST_IN_PROGRESS",
                200 to "{\"success\":true}")) {
            NotificationCaptureDispatcher.drain(config, "actor-1",
                sendRequest = { _, _, _, _ -> response })
            assertEquals(1, config.getPendingCaptures().size)
        }
        NotificationCaptureDispatcher.drain(config, "actor-1",
            sendRequest = { _, _, _, _ -> 403 to "{}" })
        assertTrue(config.getPendingCaptures().isEmpty())
        assertEquals(0L, config.captureRevision)
    }
}
