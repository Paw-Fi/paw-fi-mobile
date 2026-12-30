import Flutter
import UIKit
import CoreText
import XCTest
import FirebaseCore
import firebase_messaging
import app_links
import receive_sharing_intent
@testable import Runner

class RunnerTests: XCTestCase {

  func testCatalogRefreshIsContentBasedAndResetsForLogoutAndRecovery() {
    var state = ShortcutCatalogRefreshState()
    var updates = 0
    state.refresh(catalog: "owner-1:original") { updates += 1 }
    state.refresh(catalog: "owner-1:original") { updates += 1 }
    XCTAssertEqual(updates, 1)
    state.refresh(catalog: "owner-1:renamed") { updates += 1 }
    state.refresh(catalog: "owner-1:deleted-wallet") { updates += 1 }
    state.refresh(catalog: "owner-2:original") { updates += 1 }
    XCTAssertEqual(updates, 4)
    state.reset()
    state.refresh(catalog: "owner-2:original") { updates += 1 }
    XCTAssertEqual(updates, 5)
    state.refresh(catalog: "owner-2:original", recover: true) { updates += 1 }
    state.refresh(catalog: "owner-2:original", recover: true) { updates += 1 }
    XCTAssertEqual(updates, 6)
  }

  func testFinancialClarificationPreservesOriginalRequestAndReferenceTime() async throws {
    let original: [String: Any] = [
      "action": "v2.spend.total", "resolutionVersion": 1,
      "periodText": "先月", "scopeText": "旅行", "referenceInstant": "2026-03-01T00:30:00Z",
    ]
    var requests: [[String: Any]] = []
    let result = try await SiriFinancialAssistant.resolve(body: original, send: { body in
      requests.append(body)
      if requests.count == 1 {
        return ["resolutionVersion": 1, "status": "needs_clarification",
          "field": "scope", "question": "どの旅行スペースですか？"]
      }
      return ["resolutionVersion": 1, "status": "complete", "speech": "Verified result"]
    }, clarify: { field, question in
      XCTAssertEqual(field, "scope")
      XCTAssertEqual(question, "どの旅行スペースですか？")
      return "家族の旅行"
    })
    XCTAssertEqual(result["speech"] as? String, "Verified result")
    XCTAssertEqual(requests[1]["periodText"] as? String, "先月")
    XCTAssertEqual(requests[1]["referenceInstant"] as? String, original["referenceInstant"] as? String)
    XCTAssertEqual((requests[1]["answers"] as? [[String: String]])?.first?["answer"], "家族の旅行")
  }

  func testFinancialAssistantAsksForABudgetCurrencyThatIsNotSaved() async throws {
    let original: [String: Any] = ["action": "v2.budget.status", "resolutionVersion": 1]
    var requests: [[String: Any]] = []
    _ = try await SiriFinancialAssistant.resolve(body: original, send: { body in
      requests.append(body)
      if requests.count == 1 {
        return ["resolutionVersion": 1, "status": "needs_clarification",
          "field": "currency", "question": "この予算の通貨は何ですか？"]
      }
      return ["resolutionVersion": 1, "status": "complete"]
    }, clarify: { field, question in
      XCTAssertEqual(field, "currency")
      XCTAssertEqual(question, "この予算の通貨は何ですか？")
      return "ユーロ"
    })
    XCTAssertEqual(requests.count, 2)
    // The words go back as they were said; the server reads them.
    XCTAssertNil(requests[1]["currency"])
    XCTAssertEqual(requests[1]["answers"] as? [[String: String]],
      [["field": "currency", "question": "この予算の通貨は何ですか？", "answer": "ユーロ"]])
  }

  func testFinancialAssistantRejectsLegacyBackendAndBoundsClarification() async {
    for legacy in [true, false] {
      var questions = 0
      do {
        _ = try await SiriFinancialAssistant.resolve(body: ["action": "v2.budget.set_total"], send: { _ in
          legacy ? ["speech": "Unsafe legacy result"] :
            ["resolutionVersion": 1, "status": "needs_clarification",
             "field": "period", "question": "Which dates?"]
        }, clarify: { _, _ in questions += 1; return "03/04" })
        XCTFail("Unverified or unresolved financial requests must not complete")
      } catch {
        XCTAssertEqual(questions, legacy ? 0 : 3)
      }
    }
  }

  func testFinancialBudgetConfirmationSendsOnlyTheConfirmedTargetToken() async throws {
    let original: [String: Any] = [
      "action": "v2.budget.set_total", "resolutionVersion": 1,
      "scopeText": "Travel", "periodText": "last month", "amount": 100,
    ]
    var requests: [[String: Any]] = []
    var confirmations = 0
    _ = try await SiriFinancialAssistant.resolve(body: original, send: { body in
      requests.append(body)
      if requests.count == 1 {
        return ["resolutionVersion": 1, "status": "needs_confirmation",
          "question": "Set the EUR Travel budget to €100?", "budgetConfirmation": "signed-target"]
      }
      return ["resolutionVersion": 1, "status": "complete"]
    }, confirm: { question in
      confirmations += 1
      XCTAssertEqual(question, "Set the EUR Travel budget to €100?")
    }, clarify: { _, _ in
      XCTFail("No clarification expected")
      return ""
    })
    XCTAssertEqual(confirmations, 1)
    XCTAssertEqual(requests.count, 2)
    XCTAssertEqual(requests[1]["budgetConfirmation"] as? String, "signed-target")
    XCTAssertEqual(Set(requests[1].keys), ["action", "resolutionVersion", "budgetConfirmation"])
  }

  private func withSharedPhoto(_ test: (ReceiveSharingIntentPlugin, URL) throws -> Void) throws {
    let groupId = try XCTUnwrap(Bundle.main.object(forInfoDictionaryKey: "AppGroupId") as? String)
    let defaults = try XCTUnwrap(UserDefaults(suiteName: groupId))
    let previousMedia = defaults.object(forKey: "ShareKey")
    let previousMessage = defaults.object(forKey: "ShareMessageKey")
    let plugin = ReceiveSharingIntentPlugin.instance
    let photo = FileManager.default.temporaryDirectory.appendingPathComponent("receipt-旅行.jpg")
    try Data([0xff, 0xd8, 0xff, 0xd9]).write(to: photo)
    defer {
      defaults.set(previousMedia, forKey: "ShareKey")
      defaults.set(previousMessage, forKey: "ShareMessageKey")
      plugin.handle(FlutterMethodCall(methodName: "reset", arguments: nil)) { _ in }
      _ = plugin.onCancel(withArguments: nil)
      try? FileManager.default.removeItem(at: photo)
    }
    defaults.set(try JSONSerialization.data(withJSONObject: [[
      "path": photo.absoluteString.removingPercentEncoding!,
      "mimeType": "image/jpeg", "type": "image",
    ]]), forKey: "ShareKey")
    defaults.removeObject(forKey: "ShareMessageKey")
    plugin.handle(FlutterMethodCall(methodName: "reset", arguments: nil)) { _ in }
    try test(plugin, photo)
  }

  func testColdSceneShareRemainsAvailableBeforeDartSubscribes() throws {
    try withSharedPhoto { plugin, photo in
      let bundleId = try XCTUnwrap(Bundle.main.bundleIdentifier)
      let url = try XCTUnwrap(URL(string: "ShareMedia-\(bundleId):share"))
      SceneDelegate().forward(url: url, isInitial: true)

      var initial: String?
      plugin.handle(FlutterMethodCall(methodName: "getInitialMedia", arguments: nil)) {
        initial = $0 as? String
      }
      let data = try XCTUnwrap(initial?.data(using: .utf8))
      let media = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [[String: Any]])
      XCTAssertEqual(media.count, 1)
      XCTAssertEqual(media.first?["path"] as? String, photo.path)
      XCTAssertEqual(media.first?["type"] as? String, "image")
    }
  }

  func testWarmSceneShareEmitsMediaToTheExistingDartStream() throws {
    try withSharedPhoto { plugin, photo in
      var events: [String] = []
      _ = plugin.onListen(withArguments: nil) {
        if let json = $0 as? String { events.append(json) }
      }
      let bundleId = try XCTUnwrap(Bundle.main.bundleIdentifier)
      let url = try XCTUnwrap(URL(string: "ShareMedia-\(bundleId):share"))
      SceneDelegate().forward(url: url)

      XCTAssertEqual(events.count, 1)
      let data = try XCTUnwrap(events.first?.data(using: .utf8))
      let media = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [[String: Any]])
      XCTAssertEqual(media.first?["path"] as? String, photo.path)
      plugin.handle(FlutterMethodCall(methodName: "getInitialMedia", arguments: nil)) {
        XCTAssertNil($0, "Warm shares must not be replayed as initial media")
      }
    }
  }

  func testSceneStillForwardsNonShareLinksToAppLinks() throws {
    let url = try XCTUnwrap(URL(string: "moneko://auth/callback?code=scene-regression"))
    SceneDelegate().forward(url: url)
    AppLinks.shared.handle(FlutterMethodCall(methodName: "getLatestLink", arguments: nil)) {
      XCTAssertEqual($0 as? String, url.absoluteString)
    }
  }

  func testRoundedSystemFontDataPreservesTheActualSystemTypeface() throws {
    for weight in [UIFont.Weight.regular, .semibold, .bold, .heavy] {
      let descriptor = try XCTUnwrap(
        UIFont.systemFont(ofSize: 36, weight: weight).fontDescriptor.withDesign(.rounded)
      )
      let source = UIFont(descriptor: descriptor, size: 36)
      let data = try XCTUnwrap(RoundedSystemFont.fontData(source as CTFont))
      let provider = try XCTUnwrap(CGDataProvider(data: data as CFData))
      let restored = try XCTUnwrap(CGFont(provider))
      XCTAssertEqual(restored.postScriptName as String?,
        CTFontCopyGraphicsFont(source as CTFont, nil).postScriptName as String?)
      XCTAssertNotEqual(source.fontName, UIFont.systemFont(ofSize: 36, weight: weight).fontName)
      XCTAssertEqual(data.count % 4, 0)
    }
  }

  private func captureContext(expired: Bool = false, userId: String = "user-1") -> SiriShortcutAuthContext {
    SiriShortcutAuthContext(
      supabaseUrl: "https://example.supabase.co", supabaseAnonKey: "anon-key",
      accessToken: expired ? "expired-token" : "fresh-token", userId: userId,
      expiresAt: Int(Date().timeIntervalSince1970) + (expired ? -3600 : 3600)
    )
  }

  func testExpiredOnlineCaptureRefreshesThenSavesWithoutQueuing() async throws {
    var events: [String] = []
    let result = try await WalletCaptureOnlineDispatcher.submit(
      context: captureContext(expired: true),
      refresh: { force in
        XCTAssertFalse(force)
        events.append("refresh")
        return self.captureContext()
      },
      save: { context in
        XCTAssertEqual(context.accessToken, "fresh-token")
        events.append("save")
        return .saved
      }
    )
    XCTAssertEqual(events, ["refresh", "save"])
    XCTAssertEqual(result, .saved)
  }

  func testFreshCaptureSavesWithoutRefresh() async throws {
    _ = try await WalletCaptureOnlineDispatcher.submit(
      context: captureContext(),
      refresh: { _ in XCTFail("Fresh token must not refresh"); return self.captureContext() },
      save: { _ in .saved }
    )
  }

  func testRejectedTokenRetriesOnlyOnceWithSameCapture() async throws {
    var attempts = 0
    var refreshes = 0
    let body: [String: Any] = ["idempotencyKey": "original-key", "merchant": "旅行", "amount": 24.1]
    var dispatchedBodies: [[String: Any]] = []
    do {
      _ = try await WalletCaptureOnlineDispatcher.submit(
        context: captureContext(),
        refresh: { force in
          XCTAssertTrue(force)
          refreshes += 1
          return self.captureContext()
        },
        save: { _ in
          attempts += 1
          dispatchedBodies.append(body)
          throw SiriShortcutIntentError.missingSession
        }
      )
      XCTFail("Persistent rejection must remain queueable")
    } catch let error as SiriShortcutIntentError {
      XCTAssertTrue(error.canQueueCapture)
    }
    XCTAssertEqual(attempts, 2)
    XCTAssertEqual(refreshes, 1)
    XCTAssertTrue(NSDictionary(dictionary: dispatchedBodies[0]).isEqual(to: dispatchedBodies[1]))
  }

  func testAuthRejectionRecoversWithCurrentSession() async throws {
    var attempts = 0
    _ = try await WalletCaptureOnlineDispatcher.submit(
      context: captureContext(),
      refresh: { force in XCTAssertTrue(force); return self.captureContext() },
      save: { _ in
        attempts += 1
        if attempts == 1 { throw SiriShortcutIntentError.missingSession }
        return .saved
      }
    )
    XCTAssertEqual(attempts, 2)
  }

  func testFailedRefreshRetainsQueueableFailureWithoutSending() async throws {
    do {
      _ = try await WalletCaptureOnlineDispatcher.submit(
        context: captureContext(expired: true),
        refresh: { _ in throw SiriShortcutIntentError.networkFailure },
        save: { _ in XCTFail("Cannot save without current credentials"); return .saved }
      )
      XCTFail("Offline refresh must fail")
    } catch let error as SiriShortcutIntentError {
      XCTAssertTrue(error.canQueueCapture)
    }
  }

  func testRefreshCannotDispatchAnotherUserOrExpiredSession() async throws {
    for candidate in [captureContext(userId: "user-2"), captureContext(expired: true)] {
      do {
        _ = try await WalletCaptureOnlineDispatcher.submit(
          context: captureContext(expired: true),
          refresh: { _ in candidate },
          save: { _ in XCTFail("Invalid refresh must not dispatch"); return .saved }
        )
        XCTFail("Invalid refresh must fail")
      } catch let error as SiriShortcutIntentError {
        XCTAssertTrue(error.canQueueCapture)
      }
    }
  }

  @MainActor
  func testColdEngineSessionRequestRetriesUntilDartHandlerIsReady() async throws {
    let context = captureContext()
    var attempts = 0
    let current: SiriShortcutAuthContext = try await withCheckedThrowingContinuation { continuation in
      let request = WalletCaptureSessionRequest(
        context: context, forceRefresh: false,
        invoke: { arguments, reply in
          XCTAssertEqual(arguments["userId"] as? String, "user-1")
          attempts += 1
          if attempts == 1 { return false }
          if attempts == 2 { reply(FlutterMethodNotImplemented) }
          else { reply(["accessToken": "fresh-token", "userId": "user-1", "expiresAt": context.expiresAt]) }
          return true
        },
        completion: { continuation.resume(with: $0) }
      )
      request.start()
    }
    XCTAssertEqual(current.userId, "user-1")
    XCTAssertEqual(attempts, 3)
  }

  /// Until the app is opened after an update, the phone has the old build's key.
  @MainActor
  func testSessionReplyBringsTheKeyOfTheRunningBuild() async throws {
    let stored = captureContext()
    func context(from extra: [String: Any]) async throws -> SiriShortcutAuthContext {
      let session: [String: Any] = ["accessToken": "fresh-token", "userId": "user-1", "expiresAt": stored.expiresAt]
      return try await withCheckedThrowingContinuation { continuation in
        WalletCaptureSessionRequest(
          context: stored, forceRefresh: false,
          invoke: { _, reply in reply(session.merging(extra) { $1 }); return true },
          completion: { continuation.resume(with: $0) }
        ).start()
      }
    }
    let new = try await context(from: ["supabaseUrl": "https://new.test", "supabaseAnonKey": "sb_publishable_new"])
    XCTAssertEqual(new.supabaseUrl, "https://new.test")
    XCTAssertEqual(new.supabaseAnonKey, "sb_publishable_new")
    for extra in [[:], ["supabaseUrl": "", "supabaseAnonKey": ""]] as [[String: Any]] {
      let kept = try await context(from: extra)
      XCTAssertEqual(kept.supabaseUrl, stored.supabaseUrl)
      XCTAssertEqual(kept.supabaseAnonKey, stored.supabaseAnonKey)
    }
  }

  @MainActor
  func testSessionRequestRejectsInvalidDartCredentialsAndRefreshErrors() async throws {
    let context = captureContext()
    let replies: [Any] = [
      ["accessToken": "fresh-token", "userId": "user-2", "expiresAt": context.expiresAt],
      ["accessToken": "fresh-token", "userId": "user-1", "expiresAt": 1],
      ["accessToken": "", "userId": "user-1", "expiresAt": context.expiresAt],
      FlutterError(code: "capture_session_unavailable", message: nil, details: nil),
      FlutterError(code: "error", message: "Offline", details: nil),
    ]
    for reply in replies {
      do {
        let _: SiriShortcutAuthContext = try await withCheckedThrowingContinuation { continuation in
          let request = WalletCaptureSessionRequest(
            context: context, forceRefresh: false,
            invoke: { _, completion in completion(reply); return true },
            completion: { continuation.resume(with: $0) }
          )
          request.start()
        }
        XCTFail("Invalid Dart credentials must remain queueable")
      } catch let error as SiriShortcutIntentError {
        XCTAssertTrue(error.canQueueCapture)
      }
    }
  }

  @MainActor
  func testSessionRequestTimeoutCompletesOnceAndIgnoresLateReply() async throws {
    var reply: FlutterResult?
    var completions = 0
    let completed = expectation(description: "bounded session request")
    let context = captureContext()
    let request = WalletCaptureSessionRequest(
      context: context, forceRefresh: false,
      invoke: { _, callback in reply = callback; return true }, timeout: 0.01,
      completion: { result in
        completions += 1
        if case .success = result { XCTFail("Unavailable Dart must time out") }
        completed.fulfill()
      }
    )
    request.start()
    await fulfillment(of: [completed], timeout: 1)
    reply?(["accessToken": "fresh-token", "userId": "user-1", "expiresAt": context.expiresAt])
    XCTAssertEqual(completions, 1)
  }

  func testSceneUsesTheEngineRegisteredAtApplicationLaunch() throws {
    let appDelegate = try XCTUnwrap(UIApplication.shared.delegate as? AppDelegate)
    let engine = try XCTUnwrap(appDelegate.flutterEngine)
    let controller = try XCTUnwrap(appDelegate.window?.rootViewController as? FlutterViewController)

    XCTAssertTrue(controller.engine === engine)
    XCTAssertTrue(engine.hasPlugin("FLTFirebaseMessagingPlugin"))
    XCTAssertTrue(engine.hasPlugin("AppLinksIosPlugin"))
  }

  func testFirebaseMessagingReceivesLaunchAndCompletesInitialMessageRead() throws {
    let appDelegate = try XCTUnwrap(UIApplication.shared.delegate as? AppDelegate)
    let engine = try XCTUnwrap(appDelegate.flutterEngine)
    let plugin = try XCTUnwrap(
      engine.valuePublished(byPlugin: "FLTFirebaseMessagingPlugin") as? FLTFirebaseMessagingPlugin
    )
    if FirebaseApp.app() == nil {
      FirebaseApp.configure()
    }
    let completed = expectation(description: "Firebase Messaging initialized at launch")

    // Without the launch callback, the plugin leaves this request pending forever.
    plugin.handle(FlutterMethodCall(methodName: "Messaging#getInitialMessage", arguments: nil)) { result in
      XCTAssertFalse(result is FlutterError)
      completed.fulfill()
    }
    wait(for: [completed], timeout: 2)
  }

  func testWalletCaptureRetainsTemporaryServerFailuresForRetry() {
    for statusCode in [408, 425, 429, 500, 502, 503, 504, 599] {
      XCTAssertTrue(WalletCaptureRetryPolicy.isRetryable(statusCode: statusCode))
    }
    for statusCode in [200, 400, 401, 403, 404, 409, 422] {
      XCTAssertFalse(WalletCaptureRetryPolicy.isRetryable(statusCode: statusCode))
    }
  }

  func testFunctionsRunNextToTheDatabaseUntilThatRegionFails() async throws {
    UserDefaults.standard.removeObject(forKey: FunctionRegion.pausedUntilKey)
    defer { UserDefaults.standard.removeObject(forKey: FunctionRegion.pausedUntilKey) }
    let configuration = URLSessionConfiguration.ephemeral
    configuration.protocolClasses = [FunctionRegionStub.self]
    let session = URLSession(configuration: configuration)
    let request = URLRequest(url: try XCTUnwrap(URL(string: "https://x.test/functions/v1/save-expense")))
    let start = Date()
    func regions(_ answer: FunctionRegionStub.Answer, minutes: Double = 0) async -> [String?] {
      FunctionRegionStub.answer = answer
      FunctionRegionStub.regions = []
      _ = try? await FunctionRegion.send(request, session: session, now: start.addingTimeInterval(minutes * 60))
      return FunctionRegionStub.regions
    }

    // A refusal of the function itself, an expired sign-in and a phone without a connection keep the region.
    for answer in [FunctionRegionStub.Answer.function(200), .function(422), .function(503), .gateway(401),
                   .gateway(429), .failure(.notConnectedToInternet)] {
      let sent = await regions(answer)
      XCTAssertEqual(sent, ["us-east-1"])
    }
    // Supabase answered in place of the function, or nobody did: sent once, and the next calls name no region.
    for answer in [FunctionRegionStub.Answer.gateway(503), .failure(.timedOut)] {
      UserDefaults.standard.removeObject(forKey: FunctionRegion.pausedUntilKey)
      let failed = await regions(answer)
      let next = await regions(.function(200), minutes: 9)
      let later = await regions(.function(200), minutes: 11)
      XCTAssertEqual([failed, next, later], [["us-east-1"], [nil], ["us-east-1"]])
    }
  }

  func testAFailingWalletCaptureGoesBehindTheOnesWaitingForIt() {
    let queue: [[String: Any]] = [
      ["idempotencyKey": "fails", "lastAttemptAt": "2026-12-23T10:00:15.250Z", "attemptCount": 9],
      ["idempotencyKey": "tried-earlier", "lastAttemptAt": "2026-12-23T10:00:00.000Z", "attemptCount": 12],
      ["idempotencyKey": "new", "attemptCount": 0],
    ]
    let order = pendingWalletCapturesInRetryOrder(queue).compactMap { $0["idempotencyKey"] as? String }
    XCTAssertEqual(order, ["new", "tried-earlier", "fails"])
  }

  func testWaitingCapturesBelongToTheAccountThatMadeThem() throws {
    // Stored by the 6.0.3 app, before the update and a sign-out.
    let stored = #"[{"amount":12.5,"attemptCount":0,"endpoint":"save-wallet-transaction","userId":"user-a","id":"C27DF65F-7889-4644-9822-4238277967EF","idempotencyKey":"8bdc00458b14674588775e5796e072de470918baa66ecaf4a7d23f005505d17a","body":{"clientCreatedAt":"2026-12-25T09:27:53Z","idempotencyKey":"8bdc00458b14674588775e5796e072de470918baa66ecaf4a7d23f005505d17a","captureSource":"ios_wallet_shortcut","transaction":{"amount":12.5,"merchantName":"Bäckerei Schmidt"},"accountId":"11111111-1111-4111-8111-111111111111"},"queuedAt":"2026-12-25T09:27:53.089Z","merchantName":"Bäckerei Schmidt"}]"#
    let records = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(stored.utf8)) as? [[String: Any]])
    XCTAssertEqual(pendingWalletCaptures(records, of: "user-a").count, 1)
    XCTAssertTrue(pendingWalletCaptures(records, of: "user-b").isEmpty)
    XCTAssertTrue(pendingWalletCaptures(records, of: nil).isEmpty)
  }

  func testWalletCaptureInProgressIsRetryableAndMalformedSuccessIsUnconfirmed() {
    XCTAssertTrue(WalletCaptureRetryPolicy.isRetryable(statusCode: 409,
      responseBody: Data(#"{"code":"REQUEST_IN_PROGRESS"}"#.utf8)))
    XCTAssertFalse(WalletCaptureRetryPolicy.isRetryable(statusCode: 409,
      responseBody: Data(#"{"code":"DUPLICATE_REQUEST"}"#.utf8)))
    for body in ["not-json", #"{"success":true}"#, #"{"success":false,"ignored":true}"#] {
      XCTAssertFalse(WalletCaptureRetryPolicy.isConfirmedSuccess(responseBody: Data(body.utf8)))
    }
    for body in [#"{"success":true,"ignored":true}"#, #"{"success":true,"duplicate":true}"#,
                 #"{"success":true,"data":{"id":"saved-id"}}"#] {
      XCTAssertTrue(WalletCaptureRetryPolicy.isConfirmedSuccess(responseBody: Data(body.utf8)))
    }
  }

  // The save endpoints send code UNAUTHORIZED for an expired session (401) and
  // for a Space the user may not save into (403). Only the first is fixed by a
  // new token; the second refuses that one record.
  func testSpaceRefusalIsTerminalAndOnlyA401WaitsForASession() {
    let refused = resolveWalletCaptureIntentError(statusCode: 403,
      data: Data(#"{"success":false,"code":"UNAUTHORIZED","error":"Forbidden household scope"}"#.utf8))
    guard case .spaceUnavailable = refused else {
      return XCTFail("A Space refusal is not an expired session: \(refused)")
    }
    XCTAssertFalse(refused.canQueueCapture)
    for body in [#"{"code":"UNAUTHORIZED"}"#, #"{"code":"AUTH_REQUIRED"}"#, "not-json"] {
      let rejected = resolveWalletCaptureIntentError(statusCode: 401, data: Data(body.utf8))
      guard case .missingSession = rejected else {
        return XCTFail("A rejected token waits for a session refresh: \(rejected)")
      }
    }
  }

  func testSpaceRefusalIsReportedWithoutRefreshingOrQueuingTheSiriSave() async throws {
    let captures = try SiriTransactionCapture.prepare(items: [siriItem(), siriItem()], userId: "user-1",
      captureKey: "capture", preferredTimezone: "UTC", capturedAt: siriCapturedAt)
    let refusal = Data(#"{"success":false,"code":"UNAUTHORIZED","error":"Requested Space is unavailable"}"#.utf8)
    var refreshes = 0
    var finished: [String] = []
    let outcome = try await SiriTransactionCapture.dispatch(captures, enqueue: { true },
      submit: { capture in
        _ = try await WalletCaptureOnlineDispatcher.submit(
          context: self.captureContext(),
          refresh: { _ in refreshes += 1; return self.captureContext() },
          save: { _ in
            if capture.idempotencyKey == captures[0].idempotencyKey {
              throw resolveWalletCaptureIntentError(statusCode: 403, data: refusal)
            }
            return .saved
          })
      },
      finish: { finished.append($0) })
    XCTAssertEqual(refreshes, 0)
    XCTAssertEqual(outcome.queued, 0)
    XCTAssertEqual(outcome.saved, 1)
    XCTAssertEqual(outcome.failures, ["You don't have access to that Moneko Space."])
    XCTAssertEqual(finished, captures.map(\.idempotencyKey))
  }

  // Stored by an earlier attempt, before the user left the Space.
  func testACaptureSavedInALeftSpaceIsRetiredAndNeverQueued() async throws {
    let stored = Data(#"{"success":false,"code":"SAVED_NOT_ACCESSIBLE","error":"This was already saved in a Space you can no longer access."}"#.utf8)
    let error = resolveWalletCaptureIntentError(statusCode: 403, data: stored)
    guard case .savedNotAccessible = error else {
      return XCTFail("Already saved is not a failed save: \(error)")
    }
    XCTAssertFalse(error.canQueueCapture)
    var finished = false
    do {
      _ = try await NotificationShortcutCaptureDispatcher.submit(
        enqueue: { true }, send: { throw error }, finish: { finished = true })
      XCTFail("Expected the already-saved notice")
    } catch {}
    XCTAssertTrue(finished)
  }

  func testNotificationCaptureCommitsBeforeSendAndRetainsRetryableFailures() async {
    for error in [SiriShortcutIntentError.networkFailure, .missingSession, .retryableFailure(statusCode: 409), .retryableFailure(statusCode: 503)] {
      var queued = false
      var finished = false
      do {
        _ = try await NotificationShortcutCaptureDispatcher.submit(
          enqueue: { queued = true; return true },
          send: { XCTAssertTrue(queued); throw error },
          finish: { finished = true }
        )
        XCTFail("Expected retryable error")
      } catch {}
      XCTAssertTrue(queued)
      XCTAssertFalse(finished)
    }
  }

  func testNotificationCapturePersistenceFailurePreventsRemoteSave() async {
    var sent = false
    do {
      _ = try await NotificationShortcutCaptureDispatcher.submit(
        enqueue: { false }, send: { sent = true; return .saved }, finish: {}
      )
      XCTFail("Expected persistence failure")
    } catch {}
    XCTAssertFalse(sent)
  }

  func testNotificationAcknowledgementsKeepIgnoredDetailsPrivateAndRetireOnce() async throws {
    let replies: [(String, WalletCaptureAcknowledgement)] = [
      ("missing_notification_attribution", .missingAttribution),
      ("ambiguous_notification_currency", .unresolvedCurrency),
      ("classification_conflict", .unverified),
      ("unsupported_notification_evidence", .unverified),
      ("not_posted", .ignored),
      ("private-input", .ignored),
    ]
    for (reason, expected) in replies {
      var finishes = 0
      let result = try await NotificationShortcutCaptureDispatcher.submit(
        enqueue: { true },
        send: { .confirmed(["success": true, "ignored": true, "reasonCode": reason]) },
        finish: { finishes += 1 }
      )
      XCTAssertEqual(result, expected)
      XCTAssertEqual(finishes, 1)
      XCTAssertFalse(result.notificationDialog.contains(reason))
      XCTAssertFalse(isCatalogKey(result.notificationDialog))
    }
    XCTAssertEqual(WalletCaptureAcknowledgement.confirmed(["duplicate": true]), .duplicate)
    XCTAssertEqual(WalletCaptureAcknowledgement.confirmed(["data": ["id": "row"]]), .saved)
    XCTAssertEqual(Set(replies.map { $0.1.notificationDialog }).count, 4)
  }

  private func isCatalogKey(_ text: String) -> Bool { !text.contains(" ") }

  func testCaptureNamesThePaymentAndOnlyAKnownCurrency() {
    let irish = Locale(identifier: "en_IE")
    XCTAssertEqual(capturedPaymentLabel(merchantName: "Tesco", amount: 12.99, currencyCode: "EUR", locale: irish),
      "\u{2068}Tesco (€12.99)\u{2069}")
    XCTAssertEqual(capturedPaymentLabel(merchantName: "Tesco", amount: 12.5, currencyCode: nil, locale: irish),
      "\u{2068}Tesco (12.50)\u{2069}")
    XCTAssertEqual(capturedPaymentLabel(merchantName: "松屋", amount: 800, currencyCode: nil, locale: Locale(identifier: "ja_JP")),
      "\u{2068}松屋 (800)\u{2069}")
  }

  func testAFailedCaptureSaysWhatToDoAndNeverShowsATechnicalError() {
    let technical: [Error] = [
      resolveWalletCaptureIntentError(statusCode: 500, data: Data(#"{"detail":"violates unique constraint"}"#.utf8)),
      resolveWalletCaptureIntentError(statusCode: 502, data: Data("<html>Bad gateway</html>".utf8)),
      resolveWalletCaptureIntentError(statusCode: 400, data: Data(#"{"error":"Invalid accountId","code":"VALIDATION_ERROR"}"#.utf8)),
      SiriShortcutIntentError.invalidInput,
      URLError(.badURL),
    ]
    for error in technical {
      XCTAssertEqual(captureFailureDialog(for: error, otherwise: "Not added"), "Not added")
      XCTAssertFalse(error.localizedDescription.contains("constraint"))
      XCTAssertFalse(error.localizedDescription.contains("html"))
    }
    let fixable: [Error] = [
      SiriShortcutIntentError.notConfigured, SiriShortcutIntentError.invalidDestination,
      SiriShortcutIntentError.invalidCurrency, SiriShortcutIntentError.savedNotAccessible,
      resolveWalletCaptureIntentError(statusCode: 403,
        data: Data(#"{"error":"To use wallet capture, see https://moneko.io/pricing","code":"SUBSCRIPTION_REQUIRED"}"#.utf8)),
    ]
    let dialogs = fixable.map { captureFailureDialog(for: $0, otherwise: "Not added") }
    XCTAssertEqual(Set(dialogs).count, fixable.count)
    for dialog in dialogs {
      XCTAssertNotEqual(dialog, "Not added")
      XCTAssertFalse(isCatalogKey(dialog))
      XCTAssertFalse(dialog.contains("http"))
    }
    let disabled = resolveWalletCaptureIntentError(statusCode: 403,
      data: Data(#"{"error":"Wallet capture is disabled","code":"WALLET_CAPTURE_DISABLED"}"#.utf8))
    XCTAssertEqual(captureFailureDialog(for: disabled, otherwise: "Not added"), dialogs[0])
  }

  // The server refuses a sentence that needs AI while the account has it off.
  func testAiThatIsTurnedOffIsExplainedInTheLanguageOfThePhone() {
    let off = resolveWalletCaptureIntentError(statusCode: 422,
      data: Data(#"{"success":false,"code":"AI_PROCESSING_OFF","error":"from the server"}"#.utf8))
    XCTAssertEqual(off.localizedDescription, String(localized: "aiProcessingOff"))
    XCTAssertFalse(isCatalogKey(off.localizedDescription))
    XCTAssertFalse(off.canQueueCapture)
    // An automation says the same about a notification it could not read.
    XCTAssertEqual(captureFailureDialog(for: off, otherwise: "Not added"), off.localizedDescription)
  }

  func testEveryCaptureReplyIsWrittenInEveryLanguage() throws {
    let keys = ["capturePaymentSaved", "capturePaymentDuplicate", "capturePaymentOffline", "capturePaymentFailed",
      "captureNotificationSaved", "captureNotificationDuplicate", "captureNotificationIgnored",
      "captureNotificationOffline", "captureNotificationFailed", "captureNotSetUp", "capturePlusRequired",
      "captureDestinationInvalid", "captureCurrencyInvalid", "captureSavedNotAccessible",
      "notificationCaptureMissingAttribution", "notificationCaptureUnresolvedCurrency", "notificationCaptureUnverified",
      "aiProcessingOff"]
    let languages = Set(Bundle.main.localizations).subtracting(["Base"])
    XCTAssertEqual(languages.count, 15)
    for key in keys {
      let texts = try languages.map { language in
        let path = try XCTUnwrap(Bundle.main.path(forResource: language, ofType: "lproj"))
        return try XCTUnwrap(Bundle(path: path)?.localizedString(forKey: key, value: "", table: nil))
      }
      XCTAssertEqual(Set(texts).count, languages.count, "\(key) is missing or not translated")
      let hasPayment = key == "capturePaymentSaved" || key == "capturePaymentOffline"
      for text in texts {
        XCTAssertEqual(text.components(separatedBy: "%@").count, hasPayment ? 2 : 1, text)
      }
    }
  }

  func testSeparateNotificationReportsHaveDistinctKeysAndOptionalFields() throws {
    let instant = Date(timeIntervalSince1970: 123.125)
    func key(_ title: String?) -> String {
      NotificationShortcutCapturePayload.makeIdempotencyKey(
        userId: "actor", scopeKey: "wallet", title: title, subtitle: nil,
        message: "44.91元", sourceAppName: "Example Pay", date: instant)
    }
    XCTAssertNotEqual(key("交易提醒"), key("你的亲情卡剩余156.22元"))
    XCTAssertEqual(key(nil), key(" "))
    let fields = try XCTUnwrap(NotificationShortcutCapturePayload.makeNotification(
      title: nil, subtitle: "退款提醒", message: "0.41元", sourceAppName: nil,
      capturedAt: instant))
    XCTAssertEqual(fields["notificationPostTime"] as? String, "1970-01-01T00:02:03.125Z")
    XCTAssertEqual(fields["subText"] as? String, "退款提醒")
    XCTAssertEqual(fields["text"] as? String, "0.41元")
    XCTAssertNil(fields["title"])
    XCTAssertNil(fields["sourceAppLabel"])
  }

  func testNotificationCaptureRemovesOnlyConfirmedOrTerminalRequests() async throws {
    var finished = false
    let result = try await NotificationShortcutCaptureDispatcher.submit(
      enqueue: { true }, send: { .ignored }, finish: { finished = true }
    )
    XCTAssertEqual(result, .ignored)
    XCTAssertTrue(finished)
    finished = false
    do {
      _ = try await NotificationShortcutCaptureDispatcher.submit(
        enqueue: { true }, send: { throw SiriShortcutIntentError.invalidInput },
        finish: { finished = true }
      )
      XCTFail("Expected terminal rejection")
    } catch {}
    XCTAssertTrue(finished)
  }

  func testNotificationShortcutPayloadMapsVisibleFields() {
    let notification = NotificationShortcutCapturePayload.makeNotification(
      title: "Card purchase",
      subtitle: "Coffee Shop",
      message: "USD 12.50 completed",
      sourceAppName: "Example Bank"
    )

    XCTAssertEqual(notification?["packageName"] as? String, "ios.notification.shortcut")
    XCTAssertEqual(notification?["title"] as? String, "Card purchase")
    XCTAssertEqual(notification?["subText"] as? String, "Coffee Shop")
    XCTAssertEqual(notification?["text"] as? String, "USD 12.50 completed")
    XCTAssertEqual(notification?["sourceAppLabel"] as? String, "Example Bank")
  }

  func testNotificationShortcutPayloadRejectsEmptyContent() {
    XCTAssertNil(
      NotificationShortcutCapturePayload.makeNotification(
        title: " ",
        subtitle: nil,
        message: "\n",
        sourceAppName: "Example Bank"
      )
    )
  }

  func testNotificationShortcutIdempotencyIsStableWithinMinute() {
    let date = Date(timeIntervalSince1970: 1_800_000_000)
    let first = NotificationShortcutCapturePayload.makeIdempotencyKey(
      userId: "user-1",
      scopeKey: "personal",
      title: "Purchase",
      subtitle: nil,
      message: "USD 12.50 at Coffee Shop",
      sourceAppName: "Example Bank",
      date: date
    )
    let second = NotificationShortcutCapturePayload.makeIdempotencyKey(
      userId: "user-1",
      scopeKey: "personal",
      title: " purchase ",
      subtitle: nil,
      message: "usd 12.50 at coffee shop",
      sourceAppName: "example bank",
      date: date.addingTimeInterval(30)
    )

    XCTAssertEqual(first, second)
  }

  @available(iOS 17.0, *)
  func testShortcutDestinationCatalogFiltersWalletsBySelectedSpace() {
    let catalog = ShortcutDestinationCatalog(
      spaces: [
        ShortcutDestinationSpace(id: "personal", name: "Personal", isPortfolio: false),
        ShortcutDestinationSpace(id: "space-1", name: "Familia", isPortfolio: false),
        ShortcutDestinationSpace(id: "space-2", name: "旅行", isPortfolio: true),
      ],
      wallets: [
        ShortcutDestinationWallet(
          id: "wallet-personal",
          name: "Cash",
          spaceId: "personal",
          currency: "USD"
        ),
        ShortcutDestinationWallet(
          id: "wallet-family",
          name: "共同",
          spaceId: "space-1",
          currency: "JPY"
        ),
        ShortcutDestinationWallet(
          id: "wallet-travel",
          name: "Viaggi",
          spaceId: "space-2",
          currency: "EUR"
        ),
      ]
    )

    XCTAssertTrue(catalog.wallets(for: nil).isEmpty)
    XCTAssertEqual(catalog.wallets(for: "space-1").map(\.id), ["wallet-family"])
    XCTAssertEqual(catalog.wallets(for: "space-2").map(\.id), ["wallet-travel"])
  }

  @available(iOS 17.0, *)
  func testShortcutDestinationCatalogDropsInvalidAndOrphanedEntries() {
    let catalog = ShortcutDestinationCatalog(
      spaces: [
        ShortcutDestinationSpace(id: "personal", name: "Personal", isPortfolio: true),
        ShortcutDestinationSpace(id: " ", name: "Invalid", isPortfolio: false),
      ],
      wallets: [
        ShortcutDestinationWallet(
          id: "wallet-valid",
          name: "Main",
          spaceId: "personal",
          currency: "usd"
        ),
        ShortcutDestinationWallet(
          id: "wallet-orphan",
          name: "Old",
          spaceId: "deleted-space",
          currency: "EUR"
        ),
        ShortcutDestinationWallet(
          id: "wallet-invalid-currency",
          name: "Broken",
          spaceId: "personal",
          currency: "US"
        ),
      ]
    )

    XCTAssertEqual(catalog.spaces.map(\.id), ["personal"])
    XCTAssertFalse(catalog.spaces[0].isPortfolio)
    XCTAssertEqual(catalog.wallets.map(\.id), ["wallet-valid"])
    XCTAssertEqual(catalog.wallets.first?.currency, "USD")
  }

  private var cardCatalog: ShortcutDestinationCatalog {
    let work = ShortcutDestinationSpace(id: "33333333-3333-4333-8333-333333333333", name: "Work", isPortfolio: true)
    let family = ShortcutDestinationSpace(id: siriSpaceId, name: "Family", isPortfolio: false)
    let wallet = ShortcutDestinationWallet(
      id: "44444444-4444-4444-8444-444444444444", name: "Travel", spaceId: work.id, currency: "EUR"
    )
    return ShortcutDestinationCatalog(spaces: [work, family], wallets: [wallet])
  }

  @available(iOS 17.0, *)
  func testSelectedShortcutDestinationOverridesLegacyConfiguration() throws {
    let destination = try resolveShortcutCaptureDestination(
      selectedSpace: ShortcutDestinationSpace(
        id: "33333333-3333-4333-8333-333333333333",
        name: "旅行",
        isPortfolio: true
      ),
      selectedWallet: ShortcutDestinationWallet(
        id: "44444444-4444-4444-8444-444444444444",
        name: "Viaggi",
        spaceId: "33333333-3333-4333-8333-333333333333",
        currency: "EUR"
      ),
      fallback: ShortcutCaptureDestination(householdId: siriSpaceId, isPortfolio: false, accountId: siriWalletId),
      catalog: cardCatalog
    )

    XCTAssertEqual(destination.householdId, "33333333-3333-4333-8333-333333333333")
    XCTAssertTrue(destination.isPortfolio)
    XCTAssertEqual(destination.accountId, "44444444-4444-4444-8444-444444444444")
  }

  @available(iOS 17.0, *)
  func testSelectingSpaceWithoutWalletDoesNotReuseLegacyWallet() throws {
    let destination = try resolveShortcutCaptureDestination(
      selectedSpace: ShortcutDestinationSpace(
        id: "33333333-3333-4333-8333-333333333333",
        name: "旅行",
        isPortfolio: true
      ),
      selectedWallet: nil,
      fallback: ShortcutCaptureDestination(householdId: siriSpaceId, isPortfolio: false, accountId: siriWalletId),
      catalog: cardCatalog
    )

    XCTAssertEqual(destination.householdId, "33333333-3333-4333-8333-333333333333")
    XCTAssertNil(destination.accountId)
  }

  @available(iOS 17.0, *)
  func testWalletFromAnotherSelectedSpaceIsRejected() {
    XCTAssertThrowsError(
      try resolveShortcutCaptureDestination(
        selectedSpace: ShortcutDestinationSpace(
          id: siriSpaceId,
          name: "Familia",
          isPortfolio: false
        ),
        selectedWallet: ShortcutDestinationWallet(
          id: "44444444-4444-4444-8444-444444444444",
          name: "Viaggi",
          spaceId: "33333333-3333-4333-8333-333333333333",
          currency: "EUR"
        ),
        fallback: nil, catalog: cardCatalog
      )
    )
  }

  @available(iOS 17.0, *)
  func testWalletWithoutSelectedSpaceIsRejected() {
    XCTAssertThrowsError(
      try resolveShortcutCaptureDestination(
        selectedSpace: nil,
        selectedWallet: ShortcutDestinationWallet(
          id: "44444444-4444-4444-8444-444444444444",
          name: "Viaggi",
          spaceId: "33333333-3333-4333-8333-333333333333",
          currency: "EUR"
        ),
        fallback: ShortcutCaptureDestination(householdId: siriSpaceId, isPortfolio: false, accountId: siriWalletId),
        catalog: cardCatalog
      )
    )
  }

  @available(iOS 17.0, *)
  func testLegacyConfigurationRemainsTheFallback() throws {
    let destination = try resolveShortcutCaptureDestination(
      selectedSpace: nil,
      selectedWallet: nil,
      fallback: ShortcutCaptureDestination(householdId: siriSpaceId, isPortfolio: false, accountId: siriWalletId),
      catalog: nil
    )

    XCTAssertEqual(destination.householdId, siriSpaceId)
    XCTAssertFalse(destination.isPortfolio)
    XCTAssertEqual(destination.accountId, siriWalletId)
  }

  func testCardTapRequestUsesShortcutSelectionOrIntegrationSettings() throws {
    let intent = CaptureWalletTransactionIntent()
    let fallback = ShortcutCaptureDestination(householdId: siriSpaceId, isPortfolio: false, accountId: siriWalletId)
    func requestBody() throws -> [String: Any] {
      let destination = try resolveShortcutCaptureDestination(
        selectedSpace: intent.destinationSpace, selectedWallet: intent.destinationWallet,
        fallback: fallback, catalog: cardCatalog
      )
      return makeWalletCaptureRequestBody(
        idempotencyKey: "payment", merchantName: "Bakery", amount: 12.5,
        currencyCode: "EUR", destination: destination
      )
    }

    let legacy = try requestBody()
    XCTAssertEqual(legacy["householdId"] as? String, siriSpaceId)
    XCTAssertEqual(legacy["accountId"] as? String, siriWalletId)
    XCTAssertEqual(legacy["captureSource"] as? String, "ios_wallet_shortcut")
    XCTAssertEqual(legacy["idempotencyKey"] as? String, "payment")

    intent.destinationSpace = ShortcutDestinationSpace(
      id: "personal", name: "Personal", isPortfolio: false
    )
    let personal = try requestBody()
    XCTAssertNil(personal["householdId"])
    XCTAssertNil(personal["isPortfolio"])
    XCTAssertNil(personal["accountId"]) // Omission requests the default wallet in this Space.

    intent.destinationSpace = ShortcutDestinationSpace(id: "33333333-3333-4333-8333-333333333333", name: "Work", isPortfolio: true)
    intent.destinationWallet = ShortcutDestinationWallet(
      id: "44444444-4444-4444-8444-444444444444", name: "Travel", spaceId: "33333333-3333-4333-8333-333333333333", currency: "EUR"
    )
    let selected = try requestBody()
    XCTAssertEqual(selected["householdId"] as? String, "33333333-3333-4333-8333-333333333333")
    XCTAssertEqual(selected["isPortfolio"] as? Bool, true)
    XCTAssertEqual(selected["accountId"] as? String, "44444444-4444-4444-8444-444444444444")
    let transaction = try XCTUnwrap(selected["transaction"] as? [String: Any])
    XCTAssertEqual(transaction["merchantName"] as? String, "Bakery")
    XCTAssertEqual(transaction["amount"] as? Double, 12.5)
    XCTAssertEqual(transaction["currency"] as? String, "EUR")
  }

  func testCardKeysRecognizeOnePaymentAndSeparateWalletOverridesAndPurchases() throws {
    let walletB = "44444444-4444-4444-8444-444444444444"
    func keys(_ wallet: String?, amount: Double = 12.5) throws -> (payment: String, request: String) {
      try makeWalletIdempotencyKey(
        userId: "tester", merchantName: " Bakery ", amount: amount, currencyCode: "EUR",
        transactionDate: nil,
        destination: ShortcutCaptureDestination(householdId: nil, isPortfolio: false, accountId: wallet)
      )
    }
    let override = try keys(walletB)
    // The automation can run twice for one payment; the phone recognizes it by this key.
    XCTAssertEqual(override.payment, try keys(walletB).payment)
    XCTAssertEqual(Set(try [keys(nil), keys(siriWalletId), keys(walletB)].map { $0.payment }).count, 3)
    // The server saves a key once: a second identical payment has its own.
    XCTAssertNotEqual(override.request, try keys(walletB).request)
    XCTAssertTrue(override.request.hasPrefix(override.payment))
    XCTAssertThrowsError(try keys(nil, amount: .greatestFiniteMagnitude))
    XCTAssertThrowsError(try keys(nil, amount: .infinity))
  }

  func testAccountDeletionErasesOnlyThatAccountsAppGroupData() throws {
    let suite = "test.erase-account." + UUID().uuidString
    let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    func fill(settingsOwner: String) {
      defaults.set(#"{"userId":"gone"}"#, forKey: "widget_snapshot_personal_EUR")
      defaults.set(#"{"userId":"other"}"#, forKey: "widget_snapshot_space_EUR")
      defaults.set("personal", forKey: "config_scope_1")
      defaults.set("{\"userId\":\"\(settingsOwner)\"}", forKey: "shortcut_destination_catalog_v1")
      defaults.set(settingsOwner, forKey: "shortcut_destination_catalog_user_id")
      defaults.set("[]", forKey: "config_wallets")
      defaults.set(settingsOwner, forKey: "wallet_config_user_id")
      defaults.set(true, forKey: "wallet_capture_enabled")
      defaults.set("Private wallet", forKey: "wallet_default_account_name")
    }
    let settings = ["shortcut_destination_catalog_v1", "shortcut_destination_catalog_user_id", "config_wallets",
                    "wallet_config_user_id", "wallet_capture_enabled", "wallet_default_account_name"]

    fill(settingsOwner: "gone")
    eraseAppGroupAccountData(userId: "gone", defaults: defaults)
    XCTAssertNil(defaults.object(forKey: "widget_snapshot_personal_EUR"))
    XCTAssertNotNil(defaults.object(forKey: "widget_snapshot_space_EUR"))
    XCTAssertNotNil(defaults.object(forKey: "config_scope_1"))
    for key in settings { XCTAssertNil(defaults.object(forKey: key), key) }

    fill(settingsOwner: "other")
    eraseAppGroupAccountData(userId: "gone", defaults: defaults)
    for key in settings { XCTAssertNotNil(defaults.object(forKey: key), key) }
  }

  func testUpgradeMinuteGivesInterleavedPaymentsTheirOwnKeys() throws {
    // Queued by 6.0.3, which gave this purchase one key for a whole minute.
    let queued = "f626c2949830fa8cf265dfc4d1aadbc03334cfada4f34c194b535078fb338d4b"
    let a = ShortcutCaptureDestination(householdId: nil, isPortfolio: false, accountId: siriWalletId)
    let b = ShortcutCaptureDestination(householdId: nil, isPortfolio: false, accountId: nil)
    let keys = try [a, b, a, b].map {
      try makeWalletIdempotencyKey(userId: "tester", merchantName: " Bakery ", amount: 12.5,
        currencyCode: "EUR", transactionDate: nil, destination: $0)
    }
    XCTAssertEqual(Set(keys.map { $0.request } + [queued]).count, 5)
    XCTAssertEqual(keys.map { $0.payment == keys[0].payment }, [true, false, true, false])
  }

  func testMalformedDestinationsCannotBecomePersonalCaptures() {
    for id in ["", "missing", "33333333-3333-7333-8333-333333333333"] {
      let space = ShortcutDestinationSpace(id: id, name: "Old space", isPortfolio: false)
      XCTAssertThrowsError(try resolveShortcutCaptureDestination(selectedSpace: space, selectedWallet: nil, fallback: nil,
        catalog: ShortcutDestinationCatalog(spaces: [space], wallets: [])))
      let fallback = ShortcutCaptureDestination(householdId: id, isPortfolio: false, accountId: nil)
      XCTAssertThrowsError(try resolveShortcutCaptureDestination(selectedSpace: nil, selectedWallet: nil, fallback: fallback, catalog: nil))
    }
  }

  func testSavedMissingEntityIDsRemainDistinctFromOmittedParameters() async throws {
    let missing = UUID().uuidString.lowercased()
    let spaces = try await ShortcutDestinationSpaceQuery().entities(for: [missing])
    let wallets = try await ShortcutDestinationWalletQuery().entities(for: [missing])
    XCTAssertEqual(spaces.map(\.id), [missing])
    XCTAssertEqual(wallets.map(\.id), [missing])

    let fallback = ShortcutCaptureDestination(householdId: nil, isPortfolio: false, accountId: nil)
    let personal = try XCTUnwrap(cardCatalog.spaces.first { $0.id == "personal" })
    // The server saves these to Personal, or without a wallet.
    let leftSpace = try resolveShortcutCaptureDestination(
      selectedSpace: spaces.first, selectedWallet: wallets.first, fallback: fallback, catalog: cardCatalog
    )
    XCTAssertEqual(leftSpace.householdId, missing)
    XCTAssertEqual(leftSpace.accountId, missing)
    let deletedWallet = try resolveShortcutCaptureDestination(
      selectedSpace: personal, selectedWallet: wallets.first, fallback: fallback, catalog: cardCatalog
    )
    XCTAssertNil(deletedWallet.householdId)
    XCTAssertEqual(deletedWallet.accountId, missing)
  }

  func testSavedShortcutSelectionsCannotFallBackAfterDeletionOrAccountChange() throws {
    let wallet = try XCTUnwrap(cardCatalog.wallets.first)
    let space = try XCTUnwrap(cardCatalog.spaces.first { $0.id == wallet.spaceId })
    let fallback = ShortcutCaptureDestination(householdId: nil, isPortfolio: false, accountId: nil)
    func resolve(_ catalog: ShortcutDestinationCatalog?, wallet selectedWallet: ShortcutDestinationWallet?) throws -> ShortcutCaptureDestination {
      try resolveShortcutCaptureDestination(
        selectedSpace: space, selectedWallet: selectedWallet, fallback: fallback, catalog: catalog
      )
    }
    XCTAssertThrowsError(try resolve(nil, wallet: wallet))
    XCTAssertEqual(try resolve(ShortcutDestinationCatalog(spaces: [], wallets: []), wallet: nil).householdId, space.id)
    let deletedWallet = ShortcutDestinationCatalog(spaces: [space], wallets: [])
    XCTAssertEqual(try resolve(deletedWallet, wallet: wallet).accountId, wallet.id)
    XCTAssertNil(try resolve(deletedWallet, wallet: nil).accountId)
    let moved = ShortcutDestinationWallet(id: wallet.id, name: wallet.name, spaceId: "personal", currency: "EUR")
    XCTAssertThrowsError(try resolve(ShortcutDestinationCatalog(spaces: [space], wallets: [moved]), wallet: wallet))
  }

  func testShortcutForAnotherAccountsSpaceIsRefusedButALeftSpaceIsSent() throws {
    let suite = "test.shortcut-other-account." + UUID().uuidString
    let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    let theirs = "33333333-3333-4333-8333-333333333333"
    let left = "44444444-4444-4444-8444-444444444444"
    let shared = "55555555-5555-4555-8555-555555555555"
    let unknown = "66666666-6666-4666-8666-666666666666"
    for (key, owner) in ["personal_EUR": "previous", "\(theirs)_EUR": "previous", "\(left)_EUR": "current",
                         "\(left)_USD": "previous", "\(shared)_EUR": "previous"] {
      defaults.set("{\"version\":1,\"userId\":\"\(owner)\"}", forKey: "widget_snapshot_" + key)
    }
    defaults.set("unreadable", forKey: "widget_snapshot_\(unknown)_EUR")
    let spaces = "[{\"id\":\"\(shared)\",\"name\":\"Home\",\"isPortfolio\":false}]"
    func resolve(_ id: String) throws -> String? {
      try resolveShortcutCaptureDestination(
        selectedSpace: ShortcutDestinationSpace(id: id, name: "Unavailable Space", isPortfolio: false),
        selectedWallet: nil, fallback: nil,
        catalog: ShortcutDestinationCatalog.load(from: defaults, userId: "current")
      ).householdId
    }
    func check() {
      XCTAssertThrowsError(try resolve(theirs))
      XCTAssertEqual(try resolve(left), left)
      XCTAssertEqual(try resolve(shared), shared)
      XCTAssertEqual(try resolve(unknown), unknown)
      XCTAssertNil(try resolve("personal"))
    }
    // The settings as saved before the first start of the new version, then after it.
    defaults.set("current", forKey: "shortcut_destination_catalog_user_id")
    defaults.set(spaces, forKey: "config_households")
    check()
    defaults.set("{\"userId\":\"current\",\"spaces\":\(spaces),\"wallets\":[]}", forKey: "shortcut_destination_catalog_v1")
    check()
  }

  func testShortcutCatalogUpgradesWithoutMixingAccountData() throws {
    let suite = "test.shortcut-catalog." + UUID().uuidString
    let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    defaults.set("old", forKey: "shortcut_destination_catalog_user_id")
    defaults.set(#"[{"id":"personal","name":"Former","isPortfolio":false}]"#, forKey: "config_households")
    func name(_ user: String) -> String? {
      ShortcutDestinationCatalog.load(from: defaults, userId: user)?.spaces.first?.name
    }
    XCTAssertEqual(name("old"), "Former")
    XCTAssertNil(name("new"))
    defaults.set(#"{"userId":"new","spaces":[{"id":"personal","name":"Current","isPortfolio":false}],"wallets":[]}"#,
                 forKey: "shortcut_destination_catalog_v1")
    XCTAssertEqual(name("new"), "Current")
    XCTAssertNil(name("old"))
    defaults.set("unreadable", forKey: "shortcut_destination_catalog_v1")
    XCTAssertNil(name("old"))
    XCTAssertNil(name("new"))
  }

  private let siriSpaceId = "11111111-1111-4111-8111-111111111111"
  private let siriWalletId = "22222222-2222-4222-8222-222222222222"
  private let siriCapturedAt = Date(timeIntervalSince1970: 1_800_000_000)

  private func siriItem(currency: String = "USD", household: Bool = false) -> [String: Any] {
    [
      "type": "expense", "amount": 20.0, "category": "groceries", "currency": currency,
      "date": "2026-10-05", "merchant": "Tesco", "description": "Lunch",
      "explicitFields": ["amount", "currency", "merchant", "date", "transactionTime", "walletId"],
      "transactionTime": "13:05:00",
      "destination": ["householdId": household ? siriSpaceId as Any : NSNull(),
                      "isPortfolio": household, "accountId": siriWalletId, "accountCurrency": currency]
    ]
  }

  private func siriReady(_ items: [[String: Any]]) -> [String: Any] {
    ["success": true, "data": ["interactiveVersion": 1, "requireCorrection": false,
      "items": items, "preferredTimezone": "Europe/Dublin"]]
  }

  func testSiriPreservesNativeFieldsAndEachAuthorizedDestination() throws {
    var income = siriItem(currency: "JPY", household: true)
    income["type"] = "income"
    income["merchant"] = "給与"
    income["merchant_id"] = siriSpaceId
    income["merchant_structured_name"] = "会社"
    income["payerUserId"] = "33333333-3333-4333-8333-333333333333"
    income["customSplits"] = ["splitType": "equal"]
    let prepared = try SiriTransactionCapture.prepare(items: [siriItem(), income],
      userId: "user-1", captureKey: "capture", preferredTimezone: "Europe/Dublin", capturedAt: siriCapturedAt)
    XCTAssertEqual(prepared.map(\.endpoint), ["save-expense", "save-income"])
    XCTAssertEqual(prepared.map(\.idempotencyKey), ["capture-0", "capture-1"])
    XCTAssertNil(prepared[0].body["householdId"])
    XCTAssertEqual(prepared[1].body["householdId"] as? String, siriSpaceId)
    XCTAssertEqual(prepared[1].body["accountId"] as? String, siriWalletId)
    XCTAssertEqual(prepared[1].body["currency"] as? String, "JPY")
    XCTAssertEqual(prepared[1].body["merchant"] as? String, "給与")
    XCTAssertEqual(prepared[1].body["merchantId"] as? String, siriSpaceId)
    XCTAssertEqual(prepared[1].body["merchantStructuredName"] as? String, "会社")
    XCTAssertEqual(prepared[1].body["date"] as? String, "2026-10-05")
    XCTAssertEqual(prepared[1].body["clientCreatedAt"] as? String, "2026-10-05T12:05:00Z")
    XCTAssertNotNil(prepared[1].body["payerUserId"])
    XCTAssertNotNil(prepared[1].body["customSplits"])
    XCTAssertEqual(prepared[0].body["categoryAlreadyResolved"] as? Bool, true)
  }

  func testSiriMerchantBlockerIsTrueOnlyAndSurvivesDurablePlanRoundtrip() throws {
    for type in ["expense", "income"] {
      for marker: Any in [true, false, NSNull(), "true"] {
        var item = siriItem()
        item["type"] = type
        item["merchant"] = "原文の相手"
        if !(marker is NSNull) { item["merchant_auto_resolution_blocked"] = marker }
        let prepared = try SiriTransactionCapture.prepare(items: [item],
          userId: "user-1", captureKey: "capture", preferredTimezone: "UTC", capturedAt: siriCapturedAt)
        let blocked = (marker as? Bool) == true
        XCTAssertEqual(prepared[0].body["merchantAutoResolutionBlocked"] as? Bool, blocked ? true : nil)
        var records: [[String: Any]] = []
        XCTAssertTrue(SiriTransactionCapture.enqueue(prepared, userId: "user-1", load: { records }, save: { records = $0; return true }))
        let data = try JSONSerialization.data(withJSONObject: records)
        let restored = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [[String: Any]])
        let body = try XCTUnwrap(restored[0]["body"] as? [String: Any])
        XCTAssertEqual(body["merchantAutoResolutionBlocked"] as? Bool, blocked ? true : nil)
        XCTAssertEqual(body["merchant"] as? String, "原文の相手")
        XCTAssertEqual(body["amount"] as? Double, 20)
        XCTAssertEqual(body["currency"] as? String, "USD")
        XCTAssertEqual(body["date"] as? String, "2026-10-05")
        XCTAssertEqual(body["clientCreatedAt"] as? String, "2026-10-05T13:05:00Z")
        XCTAssertEqual(restored[0]["endpoint"] as? String, type == "income" ? "save-income" : "save-expense")
      }
    }
  }

  func testSiriNeverPreparesASaveInACurrencyNobodyChose() throws {
    for type in ["expense", "income"] {
      for marker: Any in [true, false, NSNull(), "true"] {
        var item = siriItem()
        item["type"] = type
        if !(marker is NSNull) { item["currencyIsFallback"] = marker }
        let prepare = {
          try SiriTransactionCapture.prepare(items: [item], userId: "user-1", captureKey: "capture",
            preferredTimezone: "UTC", capturedAt: self.siriCapturedAt)
        }
        if (marker as? Bool) == true {
          XCTAssertThrowsError(try prepare())
        } else {
          let body = try prepare()[0].body
          XCTAssertEqual(body["currency"] as? String, "USD")
          XCTAssertNil(body["currencyIsFallback"])
        }
      }
    }
  }

  func testSiriAsksForTheCurrencyNobodyChoseAndSavesTheAnswer() async throws {
    var guessed = siriItem()
    guessed["merchant"] = "食堂"
    guessed["amount"] = 1234.5
    guessed["destination"] = ["householdId": NSNull(), "isPortfolio": false,
                              "accountId": NSNull(), "accountCurrency": NSNull()] as [String: Any]
    var answered = guessed
    answered["currency"] = "TRY"
    guessed["currencyIsFallback"] = true
    let stated = siriItem(currency: "GBP")
    var requests: [[String: Any]] = []
    var questions: [String] = []
    let captures = try await SiriTransactionCapture.resolve(
      body: ["userId": "user-1", "text": "Tescoで20ポンド、食堂で1234.5"], capturedAt: siriCapturedAt,
      analyze: { request in
        requests.append(request)
        return self.siriReady([stated, requests.count == 1 ? guessed : answered])
      }, clarify: { questions.append($0); return " トルコリラ " })
    XCTAssertEqual(captures.map { $0.body["currency"] as? String }, ["GBP", "TRY"])
    XCTAssertEqual(questions.count, 1)
    // The question names only the entry whose currency is missing.
    let question = try XCTUnwrap(questions.first)
    XCTAssertTrue(question.contains("食堂"), question)
    XCTAssertTrue(question.contains("1234"), question)
    XCTAssertFalse(question.contains("Tesco"), question)
    let retry = try XCTUnwrap(requests.last)
    XCTAssertEqual(retry["text"] as? String, "Tescoで20ポンド、食堂で1234.5")
    XCTAssertEqual((retry["interactive"] as? [String: Any])?["answers"] as? [[String: String]],
      [["question": question, "answer": "トルコリラ"]])
  }

  func testSiriSavesNothingWhenTheCurrencyStaysUnclear() async {
    var guessed = siriItem()
    guessed["currencyIsFallback"] = true
    var questions = 0
    do {
      _ = try await SiriTransactionCapture.resolve(body: ["userId": "user-1", "text": "昼食20"],
        capturedAt: siriCapturedAt, analyze: { _ in self.siriReady([guessed]) },
        clarify: { _ in questions += 1; return "わかりません" })
      XCTFail("A guessed currency must not be saved")
    } catch {
      XCTAssertEqual(error.localizedDescription, SiriShortcutIntentError.invalidCurrency.localizedDescription)
      XCTAssertEqual(questions, 2)
    }
  }

  func testSiriCurrencyQuestionNamesTheEntryInEveryLanguage() throws {
    for language in Bundle.main.localizations where language != "Base" {
      let path = try XCTUnwrap(Bundle.main.path(forResource: language, ofType: "lproj"))
      let prompt = try XCTUnwrap(Bundle(path: path)?
        .localizedString(forKey: "siriTransactionCurrencyPrompt", value: nil, table: nil))
      XCTAssertEqual(prompt.components(separatedBy: "%@").count, 2, "\(language): \(prompt)")
    }
  }

  func testSiriNamesNoCurrencyWhenNoneIsKnownAndKeepsTheSpace() throws {
    var payload = siriDefaultsPayload(spaceId: siriSpaceId)
    payload.removeValue(forKey: "currency")
    payload.removeValue(forKey: "accountId")
    let previous = SiriTransactionDefaults.resolve(siriDefaultsPayload(spaceId: siriSpaceId), expectedUserId: "user-1")
    let defaults = try XCTUnwrap(SiriTransactionDefaults.resolve(payload, expectedUserId: "user-1", previous: previous))
    XCTAssertNil(defaults.currency)
    XCTAssertNil(defaults.payload["currency"])
    let stored = try XCTUnwrap(SiriTransactionDefaults.resolve(defaults.payload, expectedUserId: "user-1"))
    let body = try SiriTransactionCapture.analysisBody(text: "昼食 20", userId: "user-1",
      typeHint: "expense", defaults: stored)
    XCTAssertNil(body["currency"])
    XCTAssertNil(body["accountId"])
    XCTAssertEqual(body["householdId"] as? String, siriSpaceId)
    let spoken = try SiriTransactionCapture.analysisBody(text: "昼食 20", userId: "user-1",
      typeHint: "expense", defaults: stored, currencyCode: "JPY")
    XCTAssertEqual(spoken["currency"] as? String, "JPY")
  }

  private func siriDefaultsPayload(spaceId: String = "personal", currency: String = "EUR") -> [String: Any] {
    ["version": 1, "userId": "user-1", "currency": currency, "spaceId": spaceId,
     "isPortfolio": false, "accountId": siriWalletId, "walletsReady": true]
  }

  func testSiriUsesAppSelectionsWithoutAnotherQuestionWhenFieldsAreOmitted() async throws {
    let defaults = try XCTUnwrap(SiriTransactionDefaults.resolve(
      siriDefaultsPayload(spaceId: siriSpaceId), expectedUserId: "user-1"))
    let source = "午餐20，在乐购"
    let body = try SiriTransactionCapture.analysisBody(text: source, userId: "user-1",
      typeHint: "expense", defaults: defaults)
    var item = siriItem(currency: "EUR", household: true)
    item["explicitFields"] = ["amount", "merchant"]
    item.removeValue(forKey: "transactionTime")
    var destination = item["destination"] as! [String: Any]
    destination["isPortfolio"] = false
    item["destination"] = destination
    var analyses = 0
    let captures = try await SiriTransactionCapture.resolve(body: body, capturedAt: siriCapturedAt,
      analyze: { request in
        analyses += 1
        XCTAssertEqual(request["text"] as? String, source)
        XCTAssertEqual(request["currency"] as? String, "EUR")
        XCTAssertEqual(request["householdId"] as? String, self.siriSpaceId)
        XCTAssertEqual(request["accountId"] as? String, self.siriWalletId)
        XCTAssertNil(request["explicitFields"])
        return self.siriReady([item])
      }, clarify: { _ in XCTFail("Omitted destination fields already have app defaults"); return "" })
    XCTAssertEqual(analyses, 1)
    XCTAssertEqual(captures[0].body["currency"] as? String, "EUR")
    XCTAssertEqual(captures[0].body["householdId"] as? String, siriSpaceId)
    XCTAssertEqual(captures[0].body["accountId"] as? String, siriWalletId)
  }

  func testSiriSpokenOverridesRemainAuthoritativeOverAppDefaults() async throws {
    let defaults = SiriTransactionDefaults.resolve(siriDefaultsPayload(spaceId: siriSpaceId), expectedUserId: "user-1")
    let body = try SiriTransactionCapture.analysisBody(text: "Personal, 20 US dollars at Tesco",
      userId: "user-1", typeHint: "expense", defaults: defaults)
    let captures = try await SiriTransactionCapture.resolve(body: body, capturedAt: siriCapturedAt,
      analyze: { _ in self.siriReady([self.siriItem()]) },
      clarify: { _ in XCTFail("Verified explicit overrides need no extra confirmation"); return "" })
    XCTAssertEqual(captures[0].body["currency"] as? String, "USD")
    XCTAssertNil(captures[0].body["householdId"])
  }

  func testSiriShortcutOverridesNeverReuseAnIncompatibleDefaultWallet() throws {
    let defaults = SiriTransactionDefaults.resolve(siriDefaultsPayload(spaceId: siriSpaceId), expectedUserId: "user-1")
    let currency = try SiriTransactionCapture.analysisBody(text: "déjeuner 20", userId: "user-1",
      typeHint: "expense", defaults: defaults, currencyCode: "USD")
    XCTAssertEqual(currency["currency"] as? String, "USD")
    XCTAssertEqual(currency["householdId"] as? String, siriSpaceId)
    XCTAssertNil(currency["accountId"])
    let personal = try SiriTransactionCapture.analysisBody(text: "20 almuerzo", userId: "user-1",
      typeHint: "expense", defaults: defaults, spaceId: "personal")
    XCTAssertNil(personal["householdId"])
    XCTAssertNil(personal["isPortfolio"])
    XCTAssertNil(personal["accountId"])
    XCTAssertEqual(personal["currency"] as? String, "EUR")
  }

  func testSiriRetainsCachedWalletDuringRefreshOnlyForTheSameActorSpaceAndCurrency() throws {
    let previous = SiriTransactionDefaults.resolve(siriDefaultsPayload(), expectedUserId: "user-1")
    var refreshing = siriDefaultsPayload()
    refreshing.removeValue(forKey: "accountId")
    refreshing["walletsReady"] = false
    XCTAssertEqual(SiriTransactionDefaults.resolve(refreshing, expectedUserId: "user-1", previous: previous)?.accountId, siriWalletId)
    for field in ["currency", "spaceId", "userId"] {
      var changed = refreshing
      changed[field] = field == "currency" ? "USD" : field == "spaceId" ? siriSpaceId : "user-2"
      XCTAssertNil(SiriTransactionDefaults.resolve(changed, expectedUserId: changed["userId"] as! String, previous: previous)?.accountId)
    }
    refreshing["walletsReady"] = true
    XCTAssertNil(SiriTransactionDefaults.resolve(refreshing, expectedUserId: "user-1", previous: previous)?.accountId)
  }

  func testSiriDefaultsSurviveColdReadAndRejectAnotherActorOrMalformedSnapshot() throws {
    let suiteName = "SiriDefaultsTests-" + UUID().uuidString
    let store = try XCTUnwrap(UserDefaults(suiteName: suiteName))
    defer { store.removePersistentDomain(forName: suiteName) }
    let snapshot = try XCTUnwrap(SiriTransactionDefaults.resolve(siriDefaultsPayload(), expectedUserId: "user-1"))
    store.set(snapshot.payload, forKey: "siri_transaction_defaults")
    let coldStore = try XCTUnwrap(UserDefaults(suiteName: suiteName))
    XCTAssertEqual(SiriTransactionDefaults.load(expectedUserId: "user-1", defaults: coldStore)?.accountId, siriWalletId)
    XCTAssertNil(SiriTransactionDefaults.load(expectedUserId: "user-2", defaults: coldStore))
    for field in ["version", "currency", "spaceId", "accountId"] {
      var malformed = siriDefaultsPayload()
      malformed[field] = "invalid"
      XCTAssertNil(SiriTransactionDefaults.resolve(malformed, expectedUserId: "user-1"))
    }
    let body = try SiriTransactionCapture.analysisBody(text: "20 lunch", userId: "user-2", typeHint: "expense", defaults: snapshot)
    XCTAssertNil(body["currency"])
    XCTAssertNil(body["accountId"])
  }

  func testSiriRejectsIncompleteAndConflictingDestinationsWithoutPartialPreparation() {
    for field in ["currency", "date", "explicitFields", "destination"] {
      var invalid = siriItem()
      invalid.removeValue(forKey: field)
      XCTAssertThrowsError(try SiriTransactionCapture.prepare(items: [siriItem(), invalid],
        userId: "user-1", captureKey: "capture", preferredTimezone: "UTC", capturedAt: siriCapturedAt))
    }
    var conflict = siriItem()
    var destination = conflict["destination"] as! [String: Any]
    destination["accountCurrency"] = "EUR"
    conflict["destination"] = destination
    XCTAssertThrowsError(try SiriTransactionCapture.prepare(items: [conflict],
      userId: "user-1", captureKey: "capture", preferredTimezone: "UTC", capturedAt: siriCapturedAt))
  }

  func testSiriPreservesRecurringIntentAndDoesNotInventPaidTime() throws {
    var item = siriItem()
    item.removeValue(forKey: "transactionTime")
    item["isRecurring"] = true
    item["recurrence_rule"] = ["frequency": "monthly", "anchor_date": "2026-10-05"]
    let prepared = try SiriTransactionCapture.prepare(items: [item], userId: "user-1",
      captureKey: "capture", preferredTimezone: "UTC", capturedAt: siriCapturedAt)
    XCTAssertEqual(prepared[0].body["isRecurring"] as? Bool, true)
    XCTAssertNotNil(prepared[0].body["recurrence_rule"])
    XCTAssertEqual(prepared[0].body["clientCreatedAt"] as? String, ISO8601DateFormatter().string(from: siriCapturedAt))
  }

  func testSiriClockPreservesMidnightSecondsAndFixedOffset() throws {
    XCTAssertEqual(try SiriTransactionCapture.createdAt(date: "2026-10-05", time: "00:00:00", timezone: "UTC+08:00"), "2026-10-04T16:00:00Z")
    XCTAssertEqual(try SiriTransactionCapture.createdAt(date: "2026-10-05", time: "21:30:07", timezone: "America/New_York"), "2026-10-06T01:30:07Z")
    XCTAssertThrowsError(try SiriTransactionCapture.createdAt(date: "2026-10-05", time: "25:00:00", timezone: "UTC"))
  }

  func testSiriClockRequestsClarificationForDaylightSavingGapsAndRepeats() {
    for (date, reason) in [("2026-03-08", "nonexistent_wall_time"), ("2026-11-01", "ambiguous_wall_time")] {
      let time = reason == "nonexistent_wall_time" ? "02:30:00" : "01:30:00"
      XCTAssertThrowsError(try SiriTransactionCapture.createdAt(date: date, time: time, timezone: "America/New_York", itemIndex: 2)) { error in
        XCTAssertEqual((error as? SiriTransactionClockIssue)?.reason, reason)
        XCTAssertEqual((error as? SiriTransactionClockIssue)?.itemIndex, 2)
      }
    }
  }

  func testSiriClarificationKeepsOriginalMultilingualSourceAndAcceptedAnswers() async throws {
    let source = "昨日、家族のスペースで財布から昼食に20ドル、テスコで"
    var calls = 0
    let captures = try await SiriTransactionCapture.resolve(body: ["userId": "user-1", "text": source],
      capturedAt: siriCapturedAt,
      analyze: { request in
        XCTAssertEqual(request["text"] as? String, source)
        let interactive = request["interactive"] as! [String: Any]
        XCTAssertEqual(interactive["version"] as? Int, 1)
        let answers = interactive["answers"] as! [[String: String]]
        calls += 1
        if calls == 1 {
          XCTAssertTrue(answers.isEmpty)
          return ["success": true, "data": ["interactiveVersion": 1, "requireCorrection": true,
            "items": [self.siriItem()], "correction": ["question": "どの通貨ですか？", "choices": ["USD", "CAD"], "allowCustomResponse": true]]]
        }
        XCTAssertEqual(answers, [["question": "どの通貨ですか？", "answer": "USD"]])
        return self.siriReady([self.siriItem()])
      },
      clarify: { prompt in
        XCTAssertTrue(prompt.contains("USD; CAD"))
        return "USD"
      })
    XCTAssertEqual(calls, 2)
    XCTAssertEqual(captures.count, 1)
  }

  func testSiriDoesNotSaveLegacyOrUnverifiedAnalysis() async throws {
    for response: [String: Any] in [
      ["success": true, "data": ["items": [siriItem()]]],
      ["success": false, "data": ["interactiveVersion": 1, "requireCorrection": false, "items": [siriItem()]]],
      ["success": true, "data": ["interactiveVersion": 1, "requireCorrection": true, "items": [siriItem()]]]
    ] {
      do {
        _ = try await SiriTransactionCapture.resolve(body: ["userId": "user-1", "text": "20 for lunch"],
          capturedAt: siriCapturedAt, analyze: { _ in response }, clarify: { _ in XCTFail("Invalid question"); return "USD" })
        XCTFail("Unverified analysis must not prepare a save")
      } catch { XCTAssertTrue(error is SiriShortcutIntentError) }
    }
  }

  func testSiriEqualItemsHaveDistinctStableRetryIdentities() async throws {
    var identities: [[String]] = []
    for _ in 0..<2 {
      let prepared = try await SiriTransactionCapture.resolve(body: ["userId": "user-1", "text": "午餐20美元，另一次午餐20美元"],
        capturedAt: siriCapturedAt, captureKey: "original-capture",
        analyze: { _ in self.siriReady([self.siriItem(), self.siriItem()]) },
        clarify: { _ in XCTFail("Ready input"); return "" })
      identities.append(prepared.map(\.idempotencyKey))
    }
    XCTAssertEqual(identities[0], identities[1])
    XCTAssertNotEqual(identities[0][0], identities[0][1])
    let separate = try await SiriTransactionCapture.resolve(body: ["userId": "user-1", "text": "午餐20美元，另一次午餐20美元"],
      capturedAt: siriCapturedAt, analyze: { _ in self.siriReady([self.siriItem(), self.siriItem()]) },
      clarify: { _ in XCTFail("Ready input"); return "" })
    XCTAssertNotEqual(separate.map(\.idempotencyKey), identities[0])
  }

  func testSiriPersistsCompletePlanBeforeAnyDispatchAndRetainsOfflineItem() async throws {
    let captures = try SiriTransactionCapture.prepare(items: [siriItem(), siriItem()], userId: "user-1",
      captureKey: "capture", preferredTimezone: "UTC", capturedAt: siriCapturedAt)
    var records: [[String: Any]] = []
    var attempts = 0
    let outcome = try await SiriTransactionCapture.dispatch(captures,
      enqueue: { SiriTransactionCapture.enqueue(captures, userId: "user-1", load: { records }, save: { records = $0; return true }) },
      submit: { capture in
        attempts += 1
        if attempts == 1 { XCTAssertEqual(records.count, 2) }
        XCTAssertEqual(capture.body["idempotencyKey"] as? String, capture.idempotencyKey)
        if attempts == 2 { throw SiriShortcutIntentError.networkFailure }
      },
      finish: { key in records.removeAll { ($0["idempotencyKey"] as? String) == key } })
    XCTAssertEqual(outcome.saved, 1)
    XCTAssertEqual(outcome.queued, 1)
    XCTAssertEqual(records.count, 1)
    XCTAssertEqual(records[0]["idempotencyKey"] as? String, "capture-1")
    XCTAssertEqual(records[0]["userId"] as? String, "user-1")
    XCTAssertEqual(records[0]["endpoint"] as? String, "save-expense")
    let retry = records[0]["body"] as! [String: Any]
    XCTAssertTrue(NSDictionary(dictionary: retry).isEqual(to: captures[1].body))
  }

  func testSiriCannotDispatchAfterPersistenceFailureAndTerminalRejectionIsVisible() async throws {
    let captures = try SiriTransactionCapture.prepare(items: [siriItem()], userId: "user-1",
      captureKey: "capture", preferredTimezone: "UTC", capturedAt: siriCapturedAt)
    do {
      _ = try await SiriTransactionCapture.dispatch(captures, enqueue: { false },
        submit: { _ in XCTFail("No durable write") }, finish: { _ in XCTFail("No dispatch") })
      XCTFail("Must fail local save")
    } catch { XCTAssertTrue(error is SiriShortcutIntentError) }
    var finished: [String] = []
    let outcome = try await SiriTransactionCapture.dispatch(captures, enqueue: { true },
      submit: { _ in throw SiriShortcutIntentError.backendError(message: "Wallet is archived", code: "ACCOUNT_INVALID") },
      finish: { finished.append($0) })
    XCTAssertEqual(outcome.saved, 0)
    XCTAssertEqual(outcome.queued, 0)
    XCTAssertEqual(outcome.failures, ["Wallet is archived"])
    XCTAssertEqual(finished, ["capture-0"])
  }

  func testSiriQueueDeduplicatesAndRejectsAFullPlanAtomically() throws {
    let captures = try SiriTransactionCapture.prepare(items: [siriItem(), siriItem()], userId: "user-1",
      captureKey: "capture", preferredTimezone: "UTC", capturedAt: siriCapturedAt)
    var records: [[String: Any]] = []
    for _ in 0..<2 {
      XCTAssertTrue(SiriTransactionCapture.enqueue(captures, userId: "user-1", load: { records }, save: { records = $0; return true }))
    }
    XCTAssertEqual(records.count, 2)
    let full = Array(repeating: ["idempotencyKey": "old", "userId": "user-1"], count: 99)
    XCTAssertFalse(SiriTransactionCapture.enqueue(captures, userId: "user-1", load: { full }, save: { _ in XCTFail("Partial plan"); return true }))
    XCTAssertTrue(SiriTransactionCapture.enqueue(captures, userId: "user-2", load: { full }, save: { $0.count == 101 }))
  }

}

/// Answers in place of the network and notes the region each request named.
private final class FunctionRegionStub: URLProtocol {
  enum Answer {
    case function(Int), gateway(Int), failure(URLError.Code)
  }
  static var answer = Answer.function(200)
  static var regions: [String?] = []

  override class func canInit(with request: URLRequest) -> Bool { true }
  override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
  override func stopLoading() {}

  override func startLoading() {
    Self.regions.append(request.value(forHTTPHeaderField: "x-region"))
    let status: Int
    var headers: [String: String] = [:]
    switch Self.answer {
    case .function(let code): (status, headers) = (code, ["x-deno-execution-id": "run-1"])
    case .gateway(let code): status = code
    case .failure(let code):
      client?.urlProtocol(self, didFailWithError: URLError(code))
      return
    }
    guard let url = request.url,
          let response = HTTPURLResponse(url: url, statusCode: status, httpVersion: nil, headerFields: headers)
    else { return }
    client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
    client?.urlProtocol(self, didLoad: Data("{}".utf8))
    client?.urlProtocolDidFinishLoading(self)
  }
}
