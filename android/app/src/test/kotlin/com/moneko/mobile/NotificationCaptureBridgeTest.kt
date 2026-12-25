package com.moneko.mobile

import android.app.Application
import android.content.Intent
import android.os.Looper
import android.provider.Settings
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.FlutterException
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import io.flutter.plugin.common.StandardMethodCodec
import org.junit.After
import org.junit.Assert.*
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.RuntimeEnvironment
import org.robolectric.Shadows.shadowOf
import org.robolectric.annotation.Config
import java.nio.ByteBuffer

@RunWith(RobolectricTestRunner::class)
@Config(sdk = [28], application = Application::class)
class NotificationCaptureBridgeTest {
    private val context get() = RuntimeEnvironment.getApplication()
    private val messenger = CaptureMessenger()
    private val gate = NotificationCaptureForegroundGate()

    @After fun clearCallback() {
        NotificationCaptureDispatcher.onCaptured = null
    }

    @Test fun channelDefersForegroundReplyAndKeepsItsHandlerAfterReadiness() {
        NotificationCaptureBridge(context, messenger, gate)
        var replies = 0
        messenger.call("awaitForegroundHost") { value ->
            assertEquals(true, value)
            replies++
        }
        assertEquals(0, replies)
        gate.markReady()
        gate.markReady()
        assertEquals(1, replies)
        messenger.call("awaitForegroundHost") { replies++ }
        assertEquals(2, replies)
        assertEquals(1, messenger.registrations)
    }

    @Test fun settingsLaunchIsExplicitAndUsesApplicationNewTask() {
        NotificationCaptureBridge(context, messenger, gate)
        assertNull(shadowOf(context).nextStartedActivity)
        messenger.call("openNotificationSettings") { assertEquals(true, it) }
        val intent = shadowOf(context).nextStartedActivity
        assertEquals(Settings.ACTION_NOTIFICATION_LISTENER_SETTINGS, intent.action)
        assertTrue(intent.flags and Intent.FLAG_ACTIVITY_NEW_TASK != 0)
    }

    @Test fun sessionRequestEndpointDoesNotReplaceTheCaptureHandler() {
        NotificationCaptureBridge(context, messenger, gate)
        val sessionEndpoint = MethodChannel(messenger, "moneko/notification_capture")
        sessionEndpoint.invokeMethod("getCurrentSessionForNotificationCapture",
            mapOf("userId" to "owner", "forceRefresh" to true))
        assertEquals("getCurrentSessionForNotificationCapture", messenger.outgoing.single().method)
        assertEquals(mapOf("userId" to "owner", "forceRefresh" to true),
            messenger.outgoing.single().arguments)
        gate.markReady()
        var replies = 0
        messenger.call("awaitForegroundHost") { replies++ }
        assertEquals(1, replies)
        assertEquals(1, messenger.registrations)
    }

    @Test fun captureCallbacksContinueWithoutAnyActivityAndUseMainMessenger() {
        NotificationCaptureBridge(context, messenger, gate)
        val worker = Thread { NotificationCaptureDispatcher.onCaptured?.invoke("owner", 42L) }
        worker.start()
        worker.join()
        shadowOf(Looper.getMainLooper()).idle()
        val call = messenger.outgoing.single()
        assertEquals("capturesChanged", call.method)
        assertEquals(mapOf("userId" to "owner", "revision" to 42L), call.arguments)
        gate.markReady()
        NotificationCaptureDispatcher.onCaptured?.invoke("owner", 43L)
        shadowOf(Looper.getMainLooper()).idle()
        assertEquals(2, messenger.outgoing.size)
    }

    @Test fun configHandlersKeepTheirExistingContractWithoutAnActivity() {
        NotificationCaptureBridge(context, messenger, gate)
        messenger.call("setConfig", mapOf("enabled" to true, "scopeId" to "space",
            "accountId" to "wallet", "accountCurrency" to "EUR")) { assertEquals(true, it) }
        messenger.call("getConfig") { value ->
            val config = value as Map<*, *>
            assertEquals(true, config["enabled"])
            assertEquals("space", config["scopeId"])
            assertEquals("wallet", config["accountId"])
            assertEquals("EUR", config["accountCurrency"])
            assertEquals(false, config["hasNotificationAccess"])
        }
    }

    @Test fun accountDeletionErasesOnlyTheSettingsThatAccountSaved() {
        val storage = context.getSharedPreferences("capture-auth-test", 0)
        storage.edit().putString("user_id", "owner").commit()
        val config = NotificationCaptureConfig(context, storage)
        NotificationCaptureBridge(context, messenger, gate) { config }
        messenger.call("setConfig", mapOf("enabled" to true, "accountName" to "Private wallet")) {}

        config.eraseSettings("other")
        assertTrue(config.isEnabled)
        assertEquals("Private wallet", config.accountName)

        config.eraseSettings("owner")
        assertFalse(config.isEnabled)
        assertEquals("", config.accountName)
    }

    @Test fun settingsFromBeforeOwnersWereRecordedBelongToTheNextSignedInAccount() {
        context.getSharedPreferences("moneko_notification_capture", 0).edit()
            .putBoolean("notification_capture_enabled", true)
            .putString("notification_default_account_name", "Private wallet").commit()
        val storage = context.getSharedPreferences("capture-auth-legacy", 0)
        val config = NotificationCaptureConfig(context, storage)
        fun signIn(userId: String) = config.syncAuthContext("https://x.test", "anon", "token", userId, Long.MAX_VALUE / 2000)
        signIn("owner")
        signIn("other")

        config.eraseSettings("other")
        signIn("owner")
        assertTrue(config.isEnabled)
        config.eraseSettings("owner")
        assertFalse(config.isEnabled)
        assertEquals("", config.accountName)
    }

    @Test fun theNextAccountOnThisPhoneStartsWithoutTheFirstOnesSettings() {
        val config = NotificationCaptureConfig(context, context.getSharedPreferences("capture-auth-accounts", 0))
        NotificationCaptureBridge(context, messenger, gate) { config }
        fun signIn(userId: String) {
            config.clearAuthContext()
            config.syncAuthContext("https://x.test", "anon", "token", userId, Long.MAX_VALUE / 2000)
        }
        signIn("first")
        messenger.call("setConfig", mapOf("enabled" to true, "scopeId" to "space", "scopeName" to "Family",
            "isPortfolio" to true, "accountId" to "wallet", "accountName" to "Private wallet",
            "accountCurrency" to "EUR")) {}
        messenger.call("setPackageEnabled", mapOf("packageName" to "first.bank", "enabled" to true)) {}

        fun assertNothingOfTheFirstAccount() {
            assertFalse(config.isPackageEnabled("first.bank"))
            messenger.call("getConfig") { value ->
                val shown = value as Map<*, *>
                assertEquals("personal", shown["scopeId"])
                assertEquals("Personal", shown["scopeName"])
                assertEquals(false, shown["isPortfolio"])
                assertEquals("", shown["accountId"])
                assertEquals("", shown["accountName"])
                assertEquals("", shown["accountCurrency"])
                assertEquals(emptyList<String>(), shown["enabledPackages"])
            }
        }
        signIn("next")
        // The listener reads no notification unless capture is on.
        assertFalse(config.isEnabled)
        assertNothingOfTheFirstAccount()

        // Untouched, they are in force again when the first account returns.
        signIn("first")
        assertTrue(config.isEnabled)
        assertTrue(config.isPackageEnabled("first.bank"))
        assertEquals("space", config.scopeId)
        assertEquals("wallet", config.accountId)

        // What the next account does not set itself stays at its default.
        signIn("next")
        messenger.call("setConfig", mapOf("enabled" to true)) {}
        assertTrue(config.isEnabled)
        assertNothingOfTheFirstAccount()
        messenger.call("setPackageEnabled", mapOf("packageName" to "next.bank", "enabled" to true)) {}
        assertEquals(setOf("next.bank"), config.getEnabledPackages())

        // Deleting the first account leaves the next one's alone.
        config.eraseSettings("first")
        assertTrue(config.isEnabled)
        signIn("first")
        assertFalse(config.isEnabled)
        assertNothingOfTheFirstAccount()
    }

    @Test fun choosingAnAppAloneDoesNotTakeOverAnotherAccountsSettings() {
        val config = NotificationCaptureConfig(context, context.getSharedPreferences("capture-auth-apps", 0))
        NotificationCaptureBridge(context, messenger, gate) { config }
        config.syncAuthContext("https://x.test", "anon", "token", "first", Long.MAX_VALUE / 2000)
        messenger.call("setConfig", mapOf("enabled" to true, "scopeId" to "space")) {}

        config.syncAuthContext("https://x.test", "anon", "token", "next", Long.MAX_VALUE / 2000)
        messenger.call("setPackageEnabled", mapOf("packageName" to "next.bank", "enabled" to true)) {}
        assertEquals(setOf("next.bank"), config.getEnabledPackages())
        assertFalse(config.isEnabled)
        assertEquals("personal", config.scopeId)
    }

    @Test fun settingsStoredBy603StayInForceForTheirAccountBeforeTheAppIsOpened() {
        // Written by 6.0.3, or by an older version that recorded no owner. The
        // listener runs again right after the update, before any sign-in sync.
        for (owner in listOf("owner", null)) {
            context.getSharedPreferences("moneko_notification_capture", 0).edit().clear()
                .putBoolean("notification_capture_enabled", true)
                .putString("notification_default_scope_id", "space")
                .putString("notification_default_account_id", "wallet")
                .putString("notification_default_account_currency", "EUR")
                .putString("enabled_notification_packages", "[\"owner.bank\"]")
                .putString("notification_settings_user_id", owner).commit()
            val storage = context.getSharedPreferences("capture-auth-603-$owner", 0)
            storage.edit().putString("user_id", "owner").commit()
            val config = NotificationCaptureConfig(context, storage)
            assertTrue("$owner", config.isEnabled)
            assertTrue("$owner", config.isPackageEnabled("owner.bank"))
            assertEquals("space", config.scopeId)
            assertEquals("wallet", config.accountId)
            assertEquals("EUR", config.accountCurrency)

            fun signIn(userId: String) = config.syncAuthContext("https://x.test", "anon", "token", userId, Long.MAX_VALUE / 2000)
            signIn("owner")
            signIn("next")
            assertFalse("$owner", config.isEnabled)
            assertFalse("$owner", config.isPackageEnabled("owner.bank"))
            assertEquals("personal", config.scopeId)
            signIn("owner")
            assertTrue("$owner", config.isEnabled)
            assertTrue("$owner", config.isPackageEnabled("owner.bank"))
            assertEquals("space", config.scopeId)
        }
    }

    @Test fun unavailableAuthStorageReturnsOnlyTheStageAndExceptionTypes() {
        val failure = NotificationCaptureConfig.authStorageFailureDetails(
            "encrypted_preferences",
            IllegalStateException("private file path", SecurityException("private key alias")),
        )
        NotificationCaptureBridge(context, messenger, gate) { appContext ->
            NotificationCaptureConfig(appContext, null, failure)
        }
        for (method in listOf("syncAuthContext", "suspendAuthContext")) {
            var envelope: ByteBuffer? = null
            messenger.receive(method, mapOf("accessToken" to "private token")) { envelope = it }
            val error = assertThrows(FlutterException::class.java) {
                StandardMethodCodec.INSTANCE.decodeEnvelope(requireNotNull(envelope))
            }
            assertEquals("AUTH_STORAGE_UNAVAILABLE", error.code)
            assertEquals(
                mapOf(
                    "stage" to "encrypted_preferences",
                    "exceptionTypes" to listOf(
                        "java.lang.IllegalStateException",
                        "java.lang.SecurityException",
                    ),
                ),
                error.details,
            )
        }
    }

    @Test fun undecryptableKeysetIsResetOnceAndReopened() {
        val restored = context.getSharedPreferences("restored_capture_auth", 0)
        var opens = 0
        var resets = 0
        val (storage, failure) = NotificationCaptureConfig.openAuthStorageForTest(
            open = {
                opens++
                if (resets == 0) {
                    throw java.security.GeneralSecurityException(
                        "keyset read", javax.crypto.AEADBadTagException("tag mismatch"),
                    )
                }
                restored
            },
            reset = { resets++ },
        )
        assertSame(restored, storage)
        assertNull(failure)
        assertEquals(1, resets)
        assertEquals(3, opens)
    }

    @Test fun onlyKnownUnreadableKeysetSignaturesQualifyForReset() {
        val unreadable = listOf(
            javax.crypto.AEADBadTagException("tag mismatch"),
            com.google.crypto.tink.shaded.protobuf.InvalidProtocolBufferException("truncated"),
            java.io.IOException("read", com.google.crypto.tink.shaded.protobuf
                .InvalidProtocolBufferException("truncated")),
            java.security.GeneralSecurityException("invalid keyset, corrupted key material"),
        )
        unreadable.forEach {
            assertTrue(it.toString(), NotificationCaptureConfig.isUnreadableKeysetFailure(it))
        }
    }

    @Test fun unrelatedAuthStorageFailuresNeverDeleteTheStore() {
        val unrelated = listOf(
            java.io.IOException("disk"),
            IllegalStateException("state"),
            java.security.KeyStoreException("the master key exists but is unusable",
                java.security.GeneralSecurityException("keystore")),
            java.security.ProviderException("keystore"),
            java.security.GeneralSecurityException("cannot read or generate keyset"),
        )
        for (error in unrelated) {
            var opens = 0
            val (storage, failure) = NotificationCaptureConfig.openAuthStorageForTest(
                open = {
                    opens++
                    throw error
                },
                reset = { fail("Unrelated failure must keep the store: $error") },
            )
            assertFalse(NotificationCaptureConfig.isUnreadableKeysetFailure(error))
            assertNull(storage)
            assertEquals(2, opens)
            assertEquals("encrypted_preferences", failure?.get("stage"))
            assertEquals(listOf(error.javaClass.name) +
                listOfNotNull(error.cause?.javaClass?.name), failure?.get("exceptionTypes"))
        }
    }

    @Test fun flakyAuthStorageOpenIsRetriedWithoutDiscardingTheStore() {
        val existing = context.getSharedPreferences("existing_capture_auth", 0)
        var opens = 0
        val (storage, _) = NotificationCaptureConfig.openAuthStorageForTest(
            open = {
                opens++
                if (opens == 1) throw javax.crypto.AEADBadTagException("busy")
                existing
            },
            reset = { fail("A store that opens on retry must keep its queued captures") },
        )
        assertSame(existing, storage)
        assertEquals(2, opens)
    }

    @Test fun authStorageThatStaysUnreadableReportsOnlySafeDetailsInConfig() {
        var resets = 0
        val (storage, failure) = NotificationCaptureConfig.openAuthStorageForTest(
            open = { throw javax.crypto.AEADBadTagException("private key alias") },
            reset = { resets++ },
        )
        assertNull(storage)
        assertEquals(1, resets)
        NotificationCaptureBridge(context, messenger, gate) { appContext ->
            NotificationCaptureConfig(appContext, null, failure)
        }
        messenger.call("getConfig") { value ->
            val config = value as Map<*, *>
            assertEquals(false, config["hasAuthStorage"])
            assertEquals(
                mapOf(
                    "stage" to "encrypted_preferences",
                    "exceptionTypes" to listOf("javax.crypto.AEADBadTagException"),
                ),
                config["authStorageFailure"],
            )
        }
    }

    private class CaptureMessenger : BinaryMessenger {
        private val codec = StandardMethodCodec.INSTANCE
        private var handler: BinaryMessenger.BinaryMessageHandler? = null
        var registrations = 0
        val outgoing = mutableListOf<MethodCall>()

        override fun setMessageHandler(channel: String, handler: BinaryMessenger.BinaryMessageHandler?) {
            assertEquals("moneko/notification_capture", channel)
            registrations++
            this.handler = handler
        }

        override fun send(channel: String, message: ByteBuffer?) = send(channel, message, null)

        override fun send(channel: String, message: ByteBuffer?, callback: BinaryMessenger.BinaryReply?) {
            assertSame(Looper.getMainLooper(), Looper.myLooper())
            assertEquals("moneko/notification_capture", channel)
            outgoing.add(codec.decodeMethodCall(readable(requireNotNull(message))))
        }

        fun call(method: String, arguments: Any? = null, reply: (Any?) -> Unit) {
            receive(method, arguments) { response ->
                reply(response?.let { codec.decodeEnvelope(it) })
            }
        }

        fun receive(method: String, arguments: Any?, reply: (ByteBuffer?) -> Unit) {
            val message = readable(codec.encodeMethodCall(MethodCall(method, arguments)))
            requireNotNull(handler).onMessage(message) { response ->
                reply(response?.let(::readable))
            }
        }

        private fun readable(buffer: ByteBuffer): ByteBuffer = buffer.duplicate().apply { flip() }
    }
}
