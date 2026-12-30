import UIKit
import Flutter
import AVFoundation
import AppIntents
import Foundation
import NaturalLanguage
import Security
import CryptoKit
import StoreKit
import app_links
import UserNotifications
import FirebasePerformance

private enum AppStoreCommitmentChannel {
  static let name = "moneko/app_store_commitment"
}

private enum SiriShortcutChannel {
  static let name = "moneko/siri_shortcut_auth"
  static let syncAuthContext = "syncAuthContext"
  static let syncTransactionDefaults = "syncTransactionDefaults"
  static let getStatus = "getStatus"
  static let clearAuthContext = "clearAuthContext"
  static let getWalletCaptureDebugReport = "getWalletCaptureDebugReport"
  static let clearWalletCaptureDebugReport = "clearWalletCaptureDebugReport"
  static let appendWalletCaptureDebugEntry = "appendWalletCaptureDebugEntry"
  static let syncPendingWalletCaptures = "syncPendingWalletCaptures"
}

private let walletPendingCaptureQueue = DispatchQueue(label: "com.moneko.wallet.pending-captures")

enum NotificationShortcutCapturePayload {
  static func makeNotification(
    title: String?,
    subtitle: String?,
    message: String?,
    sourceAppName: String?,
    capturedAt: Date = Date()
  ) -> [String: Any]? {
    let normalizedTitle = normalized(title)
    let normalizedSubtitle = normalized(subtitle)
    let normalizedMessage = normalized(message)
    guard normalizedTitle != nil || normalizedSubtitle != nil || normalizedMessage != nil else {
      return nil
    }

    // Shortcuts exposes invocation time, not the original push timestamp.
    let formatter = ISO8601DateFormatter()
    formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
    var notification: [String: Any] = [
      "packageName": "ios.notification.shortcut",
      "notificationPostTime": formatter.string(from: capturedAt),
    ]
    if let normalizedTitle {
      notification["title"] = normalizedTitle
    }
    if let normalizedSubtitle {
      notification["subText"] = normalizedSubtitle
    }
    if let normalizedMessage {
      notification["text"] = normalizedMessage
    }
    if let sourceAppName = normalized(sourceAppName) {
      notification["sourceAppLabel"] = sourceAppName
    }
    return notification
  }

  static func makeIdempotencyKey(
    userId: String,
    scopeKey: String,
    title: String?,
    subtitle: String?,
    message: String?,
    sourceAppName: String?,
    date: Date = Date()
  ) -> String {
    let minuteBucket = Int(date.timeIntervalSince1970 / 60)
    let values = [sourceAppName, title, subtitle, message]
      .map { normalized($0)?.lowercased() ?? "" }
    let raw = (["ios_notification_shortcut", userId, scopeKey] + values + [String(minuteBucket)])
      .joined(separator: "|")
    let digest = SHA256.hash(data: Data(raw.utf8))
    return digest.map { String(format: "%02x", $0) }.joined()
  }

  private static func normalized(_ value: String?) -> String? {
    let trimmed = value?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    return trimmed.isEmpty ? nil : String(trimmed.prefix(2_000))
  }
}

@available(iOS 16.0, watchOS 9.0, *)
enum WalletCaptureAcknowledgement {
  case saved, duplicate, ignored, missingAttribution, unresolvedCurrency, unverified

  // Only called after the transport has checked the success acknowledgement.
  static func confirmed(_ json: [String: Any]) -> Self {
    if json["duplicate"] as? Bool == true { return .duplicate }
    guard json["ignored"] as? Bool == true else { return .saved }
    switch json["reasonCode"] as? String {
    case "missing_notification_attribution":
      return .missingAttribution
    case "ambiguous_notification_currency", "unsupported_currency":
      return .unresolvedCurrency
    case "classification_conflict", "unsupported_notification_evidence",
         "unsupported_amount_precision", "missing_transaction_details",
         "unclear_or_conflicting_direction", "unclear_movement_scope", "uncertain":
      return .unverified
    default:
      return .ignored
    }
  }

  var notificationDialog: String {
    switch self {
    case .saved:
      return String(localized: "captureNotificationSaved")
    case .duplicate:
      return String(localized: "captureNotificationDuplicate")
    case .ignored:
      return String(localized: "captureNotificationIgnored")
    case .missingAttribution:
      return String(localized: "notificationCaptureMissingAttribution")
    case .unresolvedCurrency:
      return String(localized: "notificationCaptureUnresolvedCurrency")
    case .unverified:
      return String(localized: "notificationCaptureUnverified")
    }
  }
}

enum NotificationShortcutCaptureDispatcher {
  static func submit(
    enqueue: () -> Bool,
    send: () async throws -> WalletCaptureAcknowledgement,
    finish: () -> Void
  ) async throws -> WalletCaptureAcknowledgement {
    guard enqueue() else { throw SiriShortcutIntentError.offlineSaveFailed }
    do {
      let result = try await send()
      finish()
      return result
    } catch let error as SiriShortcutIntentError {
      if !error.canQueueCapture { finish() }
      throw error
    }
  }
}

@available(iOS 16.0, watchOS 9.0, *)
private struct SiriAssistantResultPayload {
  let speech: String
  let shouldOpenApp: Bool
}

@available(iOS 16.0, watchOS 9.0, *)
private func normalizeSiriCurrencyCode(_ rawValue: String?) -> String? {
  guard let rawValue else { return nil }
  let normalized = rawValue.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
  guard normalized.range(of: "^[A-Z]{3}$", options: .regularExpression) != nil else { return nil }
  return normalized
}

enum SiriFinancialAssistant {
  static func resolve(
    body original: [String: Any],
    send: ([String: Any]) async throws -> [String: Any],
    confirm: ((String) async throws -> Void)? = nil,
    clarify: (String, String) async throws -> String
  ) async throws -> [String: Any] {
    var body = original
    var answers: [[String: String]] = []
    for _ in 0...4 {
      let payload = try await send(body)
      guard payload["resolutionVersion"] as? Int == 1 else {
        throw SiriShortcutIntentError.requestFailed
      }
      if payload["status"] as? String == "complete" { return payload }
      guard body["budgetConfirmation"] == nil else {
        throw SiriShortcutIntentError.requestFailed
      }
      if payload["status"] as? String == "needs_confirmation",
         let confirm, let question = payload["question"] as? String,
         !question.isEmpty, let token = payload["budgetConfirmation"] as? String,
         !token.isEmpty {
        try await confirm(question)
        body = [
          "action": original["action"] as? String ?? "",
          "resolutionVersion": 1,
          "budgetConfirmation": token,
        ]
        continue
      }
      guard payload["status"] as? String == "needs_clarification",
            let field = payload["field"] as? String, ["scope", "period", "currency"].contains(field),
            let question = payload["question"] as? String,
            !question.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
            question.utf16.count <= 1200, answers.count < 3 else {
        throw SiriShortcutIntentError.requestFailed
      }
      let answer = try await clarify(field, question)
        .trimmingCharacters(in: .whitespacesAndNewlines)
      guard !answer.isEmpty, answer.utf16.count <= 600 else { throw SiriShortcutIntentError.invalidInput }
      answers.append(["field": field, "question": question, "answer": answer])
      body["answers"] = answers
    }
    throw SiriShortcutIntentError.requestFailed
  }
}

struct SiriPreparedTransaction {
  let endpoint: String
  let body: [String: Any]
  let idempotencyKey: String
}

struct SiriTransactionClockIssue: Error {
  let itemIndex: Int
  let reason: String

  var payload: [String: Any] {
    ["itemIndex": itemIndex, "field": "transactionTime", "reason": reason]
  }
}

struct SiriTransactionSaveOutcome {
  var saved = 0
  var queued = 0
  var failures: [String] = []
}

/// Last app selection, stored atomically and isolated by authenticated owner.
@available(iOS 16.0, watchOS 9.0, *)
struct SiriTransactionDefaults {
  let userId: String
  /// Nil when none is known: the server then uses the saved one or marks its
  /// guess, and Siri asks.
  let currency: String?
  let spaceId: String
  let isPortfolio: Bool
  let accountId: String?

  static func resolve(
    _ payload: [String: Any], expectedUserId: String,
    previous: SiriTransactionDefaults? = nil
  ) -> SiriTransactionDefaults? {
    guard (payload["version"] as? Int) == 1,
          let userId = payload["userId"] as? String, !userId.isEmpty,
          userId == expectedUserId,
          let spaceId = payload["spaceId"] as? String,
          spaceId == "personal" || UUID(uuidString: spaceId) != nil,
          let isPortfolio = payload["isPortfolio"] as? Bool,
          spaceId != "personal" || !isPortfolio,
          let walletsReady = payload["walletsReady"] as? Bool else { return nil }
    var currency: String?
    if let value = payload["currency"], !(value is NSNull) {
      guard let raw = value as? String, let code = normalizeSiriCurrencyCode(raw) else { return nil }
      currency = code
    }
    let accountId = payload["accountId"] as? String
    if let accountId, UUID(uuidString: accountId) == nil { return nil }
    // A refresh without a new wallet value cannot erase a matching cached
    // default. A changed actor, Space or currency must never inherit it.
    let retainedAccountId = !walletsReady && accountId == nil &&
      previous?.userId == userId && previous?.spaceId == spaceId && previous?.currency == currency
      ? previous?.accountId : nil
    return SiriTransactionDefaults(userId: userId, currency: currency,
      spaceId: spaceId, isPortfolio: isPortfolio, accountId: accountId ?? retainedAccountId)
  }

  var payload: [String: Any] {
    var value: [String: Any] = ["version": 1, "userId": userId,
      "spaceId": spaceId, "isPortfolio": isPortfolio, "walletsReady": true]
    if let currency { value["currency"] = currency }
    if let accountId { value["accountId"] = accountId }
    return value
  }

  static func load(expectedUserId: String, defaults: UserDefaults? = UserDefaults(suiteName: SiriShortcutKeys.appGroupId)) -> SiriTransactionDefaults? {
    guard let payload = defaults?.dictionary(forKey: SiriShortcutKeys.transactionDefaults) else { return nil }
    return resolve(payload, expectedUserId: expectedUserId)
  }
}

/// Consumes only the backend's verified, versioned machine contract. Spoken
/// currency, destination, dates and names are interpreted by the multilingual AI.
@available(iOS 16.0, watchOS 9.0, *)
enum SiriTransactionCapture {
  static func analysisBody(
    text: String, userId: String, typeHint: String,
    defaults: SiriTransactionDefaults?, currencyCode: String? = nil,
    spaceId: String? = nil, isPortfolio: Bool = false
  ) throws -> [String: Any] {
    let defaults = defaults?.userId == userId ? defaults : nil
    var currency = defaults?.currency
    if let currencyCode, !currencyCode.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
      guard let normalized = normalizeSiriCurrencyCode(currencyCode) else { throw SiriShortcutIntentError.invalidCurrency }
      currency = normalized
    }
    let selectedSpaceId = spaceId ?? defaults?.spaceId ?? "personal"
    var body: [String: Any] = ["userId": userId, "text": text, "typeHint": typeHint,
      "language": detectSiriInputLanguage(for: text)]
    if let currency { body["currency"] = currency }
    if selectedSpaceId != "personal" {
      body["householdId"] = selectedSpaceId
      body["isPortfolio"] = spaceId == nil ? defaults?.isPortfolio ?? false : isPortfolio
    }
    if selectedSpaceId == defaults?.spaceId, currency == defaults?.currency,
       let accountId = defaults?.accountId { body["accountId"] = accountId }
    // These are caller defaults, never explicitFields. The existing semantic
    // contract applies each spoken override independently and verifies access.
    return body
  }

  static func enqueue(
    _ captures: [SiriPreparedTransaction], userId: String,
    load: () -> [[String: Any]], save: ([[String: Any]]) -> Bool
  ) -> Bool {
    var records = load()
    let keys = Set(records.compactMap { $0["idempotencyKey"] as? String })
    let newCaptures = captures.filter { !keys.contains($0.idempotencyKey) }
    guard pendingWalletCaptures(records, of: userId).count + newCaptures.count <= 100 else { return false }
    for capture in newCaptures {
      records.append([
        "id": UUID().uuidString, "idempotencyKey": capture.idempotencyKey, "userId": userId,
        "merchantName": "Siri transaction", "amount": capture.body["amount"] ?? 0,
        "endpoint": capture.endpoint, "queuedAt": makeDiagnosticsTimestamp(),
        "attemptCount": 0, "body": capture.body
      ])
    }
    return save(records)
  }

  static func dispatch(
    _ captures: [SiriPreparedTransaction],
    enqueue: () -> Bool,
    submit: (SiriPreparedTransaction) async throws -> Void,
    finish: (String) -> Void
  ) async throws -> SiriTransactionSaveOutcome {
    guard enqueue() else { throw SiriShortcutIntentError.offlineSaveFailed }
    var outcome = SiriTransactionSaveOutcome()
    for capture in captures {
      do {
        try await submit(capture)
        finish(capture.idempotencyKey)
        outcome.saved += 1
      } catch let error as SiriShortcutIntentError where error.canQueueCapture {
        outcome.queued += 1
      } catch {
        finish(capture.idempotencyKey)
        outcome.failures.append(error.localizedDescription)
      }
    }
    return outcome
  }

  static func resolve(
    body: [String: Any],
    capturedAt: Date,
    captureKey: String = "siri-" + UUID().uuidString,
    analyze: ([String: Any]) async throws -> [String: Any],
    clarify: (String) async throws -> String
  ) async throws -> [SiriPreparedTransaction] {
    var answers: [[String: String]] = []
    var clockIssue: SiriTransactionClockIssue?
    var currencyQuestions = 0
    func ask(_ question: String, prompt: String) async throws {
      let answer = try await clarify(prompt).trimmingCharacters(in: .whitespacesAndNewlines)
      guard !answer.isEmpty, answer.count <= 4000 else {
        throw SiriShortcutIntentError.invalidInput
      }
      answers.append(["question": question, "answer": answer])
    }
    while answers.count <= 12 {
      var request = body
      var interactive: [String: Any] = ["version": 1, "answers": answers]
      if let clockIssue { interactive["clientIssue"] = clockIssue.payload }
      request["interactive"] = interactive
      let response = try await analyze(request)
      guard (response["success"] as? Bool) == true,
            let data = response["data"] as? [String: Any],
            (data["interactiveVersion"] as? Int) == 1,
            let requiresCorrection = data["requireCorrection"] as? Bool else {
        // A legacy response cannot verify explicit destination/provenance.
        throw SiriShortcutIntentError.requestFailed
      }
      if requiresCorrection {
        guard answers.count < 12,
              let correction = data["correction"] as? [String: Any],
              let question = correction["question"] as? String,
              !question.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              question.count <= 1200,
              let choices = correction["choices"] as? [String],
              (2...4).contains(choices.count),
              choices.allSatisfy({ !$0.isEmpty && $0.count <= 400 }),
              (correction["allowCustomResponse"] as? Bool) == true else {
          throw SiriShortcutIntentError.requestFailed
        }
        let prompt = question + " " + choices.joined(separator: "; ") + ". You can also say another answer."
        try await ask(question, prompt: prompt)
        clockIssue = nil
        continue
      }
      guard let items = data["items"] as? [[String: Any]],
            let userId = body["userId"] as? String else {
        throw SiriShortcutIntentError.noExpenseDetected
      }
      // Nobody chose this currency and none is saved: ask, and never save the
      // default the amount was read with.
      let guessed = items.filter { ($0["currencyIsFallback"] as? Bool) == true }
      if !guessed.isEmpty {
        guard currencyQuestions < 2, answers.count < 12 else {
          throw SiriShortcutIntentError.invalidCurrency
        }
        currencyQuestions += 1
        let question = currencyQuestion(for: guessed)
        try await ask(question, prompt: question)
        continue
      }
      do {
        // Identity belongs to this invocation, not its text or amount. Two
        // identical purchases stay distinct; durable retries reuse this plan.
        return try prepare(
          items: items, userId: userId, captureKey: captureKey,
          preferredTimezone: data["preferredTimezone"] as? String, capturedAt: capturedAt
        )
      } catch let issue as SiriTransactionClockIssue {
        // Ask the backend for a semantic clarification; never silently shift a
        // nonexistent clock or choose one of two daylight-saving instants.
        guard clockIssue == nil else { throw SiriShortcutIntentError.requestFailed }
        clockIssue = issue
      }
    }
    throw SiriShortcutIntentError.requestFailed
  }

  /// Names the entries, so that the answer is not used for one whose currency
  /// was said.
  private static func currencyQuestion(for items: [[String: Any]]) -> String {
    let number = NumberFormatter()
    number.numberStyle = .decimal
    number.usesGroupingSeparator = false
    number.maximumFractionDigits = 3
    let entries = items.prefix(5).map { item -> String in
      let amount = (item["amount"] as? NSNumber).flatMap { number.string(from: $0) } ?? ""
      let name = (item["merchant"] as? String) ?? (item["description"] as? String) ?? ""
      return "\(amount) \(name.prefix(60))".trimmingCharacters(in: .whitespaces)
    }.joined(separator: "; ")
    return String(format: String(localized: "siriTransactionCurrencyPrompt"),
      items.count > 5 ? entries + "…" : entries)
  }

  static func prepare(
    items: [[String: Any]], userId: String, captureKey: String,
    preferredTimezone: String?, capturedAt: Date
  ) throws -> [SiriPreparedTransaction] {
    guard !items.isEmpty, items.count <= 40 else { throw SiriShortcutIntentError.noExpenseDetected }
    return try items.enumerated().map { index, item in
      guard (item["currencyIsFallback"] as? Bool) != true,
            let type = item["type"] as? String, ["expense", "income"].contains(type),
            let amount = item["amount"] as? NSNumber, amount.doubleValue.isFinite, amount.doubleValue > 0,
            let category = item["category"] as? String, !category.isEmpty,
            let currency = item["currency"] as? String, normalizeSiriCurrencyCode(currency) == currency,
            let date = item["date"] as? String, date.range(of: "^\\d{4}-\\d{2}-\\d{2}$", options: .regularExpression) != nil,
            let explicitFields = item["explicitFields"] as? [String],
            let destination = item["destination"] as? [String: Any],
            let isPortfolio = destination["isPortfolio"] as? Bool,
            destination["householdId"] != nil, destination["accountId"] != nil else {
        throw SiriShortcutIntentError.requestFailed
      }
      let householdId = destination["householdId"] as? String
      let accountId = destination["accountId"] as? String
      guard (destination["householdId"] is NSNull || householdId.flatMap(UUID.init(uuidString:)) != nil),
            (destination["accountId"] is NSNull || accountId.flatMap(UUID.init(uuidString:)) != nil),
            accountId == nil || (destination["accountCurrency"] as? String) == currency,
            householdId != nil || !isPortfolio else {
        throw SiriShortcutIntentError.requestFailed
      }
      let key = "\(captureKey)-\(index)"
      var body: [String: Any] = [
        "userId": userId, "amount": amount, "category": category,
        "categoryAlreadyResolved": true, "currency": currency, "date": date,
        "idempotencyKey": key, "clientMutationId": key,
        "clientCreatedAt": ISO8601DateFormatter().string(from: capturedAt)
      ]
      if let householdId { body["householdId"] = householdId; body["isPortfolio"] = isPortfolio }
      // The verified destination is authoritative, including an unassigned wallet.
      body["accountId"] = destination["accountId"]
      for field in ["description", "merchant", "breakdown", "receiptImageUrl", "payerUserId", "customSplits", "ownerType", "privacyScope", "isRecurring", "recurrence_rule"] {
        if let value = item[field], !(value is NSNull) { body[field] = value }
      }
      for (source, target) in [("merchant_id", "merchantId"), ("merchant_structured_name", "merchantStructuredName"), ("merchant_evidence_descriptor", "merchantEvidenceDescriptor"), ("merchant_evidence_allow_structured", "merchantEvidenceAllowStructured")] {
        if let value = item[source], !(value is NSNull) { body[target] = value }
      }
      if (item["merchant_auto_resolution_blocked"] as? Bool) == true {
        body["merchantAutoResolutionBlocked"] = true
      }
      if let time = item["transactionTime"] as? String {
        guard explicitFields.contains("transactionTime"), (item["isRecurring"] as? Bool) != true else {
          throw SiriShortcutIntentError.requestFailed
        }
        body["clientCreatedAt"] = try createdAt(date: date, time: time, timezone: preferredTimezone, itemIndex: index)
      }
      return SiriPreparedTransaction(endpoint: type == "income" ? "save-income" : "save-expense", body: body, idempotencyKey: key)
    }
  }

  static func createdAt(date: String, time: String, timezone: String?, itemIndex: Int = 0) throws -> String {
    guard date.range(of: "^\\d{4}-\\d{2}-\\d{2}$", options: .regularExpression) != nil,
          time.range(of: "^([01]\\d|2[0-3]):[0-5]\\d:[0-5]\\d$", options: .regularExpression) != nil else {
      throw SiriShortcutIntentError.requestFailed
    }
    let zone: TimeZone
    if let timezone, !timezone.isEmpty {
      if let named = TimeZone(identifier: timezone) { zone = named }
      else {
        let raw = timezone.replacingOccurrences(of: "UTC", with: "").replacingOccurrences(of: "GMT", with: "")
        guard raw.range(of: "^[+-]\\d{2}:\\d{2}$", options: .regularExpression) != nil else {
          throw SiriShortcutIntentError.requestFailed
        }
        let parts = raw.dropFirst().split(separator: ":").compactMap { Int($0) }
        guard parts.count == 2, parts[0] <= 14, parts[1] < 60, parts[0] < 14 || parts[1] == 0,
              let offset = TimeZone(secondsFromGMT: (parts[0] * 3600 + parts[1] * 60) * (raw.first == "-" ? -1 : 1)) else {
          throw SiriShortcutIntentError.requestFailed
        }
        zone = offset
      }
    } else { zone = .current }
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = zone
    let days = date.split(separator: "-").compactMap { Int($0) }
    let clock = time.split(separator: ":").compactMap { Int($0) }
    let components = DateComponents(year: days[0], month: days[1], day: days[2], hour: clock[0], minute: clock[1], second: clock[2])
    guard let day = calendar.date(from: DateComponents(year: days[0], month: days[1], day: days[2])) else {
      throw SiriShortcutIntentError.requestFailed
    }
    let first = calendar.nextDate(after: day.addingTimeInterval(-1), matching: components, matchingPolicy: .strict, repeatedTimePolicy: .first)
    let last = calendar.nextDate(after: day.addingTimeInterval(-1), matching: components, matchingPolicy: .strict, repeatedTimePolicy: .last)
    guard let first, let last else {
      throw SiriTransactionClockIssue(itemIndex: itemIndex, reason: "nonexistent_wall_time")
    }
    guard first == last else { throw SiriTransactionClockIssue(itemIndex: itemIndex, reason: "ambiguous_wall_time") }
    return ISO8601DateFormatter().string(from: first)
  }
}

@available(iOS 16.0, watchOS 9.0, *)
private func analyzeSiriTransactions(body: [String: Any], context: SiriShortcutAuthContext) async throws -> [String: Any] {
  try await WalletCaptureOnlineDispatcher.withSession(
    context: context,
    refresh: { try await WalletCaptureSessionBridge.shared.currentContext(for: context, forceRefresh: $0) },
    operation: { current in
      guard let url = URL(string: "\(current.supabaseUrl)/functions/v1/analyze-expense") else {
        throw SiriShortcutIntentError.notConfigured
      }
      var request = URLRequest(url: url)
      request.httpMethod = "POST"
      request.timeoutInterval = 60
      request.setValue("application/json", forHTTPHeaderField: "Content-Type")
      request.setValue("Bearer \(current.accessToken)", forHTTPHeaderField: "Authorization")
      request.setValue(current.supabaseAnonKey, forHTTPHeaderField: "apikey")
      request.httpBody = try JSONSerialization.data(withJSONObject: body)
      let data: Data
      let response: URLResponse
      do { (data, response) = try await FunctionRegion.send(request) }
      catch { throw SiriShortcutIntentError.networkFailure }
      guard let http = response as? HTTPURLResponse else { throw SiriShortcutIntentError.networkFailure }
      guard (200...299).contains(http.statusCode) else {
        throw resolveWalletCaptureIntentError(statusCode: http.statusCode, data: data)
      }
      guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
        throw SiriShortcutIntentError.requestFailed
      }
      return json
    }
  )
}

@available(iOS 16.0, watchOS 9.0, *)
private func performSiriTransactionLogging(
  text: String, currencyCode: String?, scopeName: String?, typeHint: String,
  clarify: (String) async throws -> String
) async throws -> String {
  let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
  guard !text.isEmpty, text.count <= 16000 else { throw SiriShortcutIntentError.invalidInput }
  guard let context = SiriShortcutAuthContext.load() else { throw SiriShortcutIntentError.notConfigured }
  let capturedAt = Date()
  // Omit date/timezone defaults: the backend resolves Moneko's preferred zone.
  var configuredSpace: SiriShortcutStoredSpace?
  if let scopeName, !scopeName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
    let name = normalizeScopeLookupValue(scopeName)
    let spaces = loadStoredSpaces().filter { normalizeScopeLookupValue($0.id) == name || normalizeScopeLookupValue($0.name) == name }
    guard spaces.count == 1 else {
      throw SiriShortcutIntentError.backendError(message: "That Space is unavailable or ambiguous. Include its name in your transaction sentence instead.", code: nil)
    }
    configuredSpace = spaces[0]
  }
  let body = try SiriTransactionCapture.analysisBody(
    text: text, userId: context.userId, typeHint: typeHint,
    defaults: SiriTransactionDefaults.load(expectedUserId: context.userId),
    currencyCode: currencyCode, spaceId: configuredSpace?.id,
    isPortfolio: configuredSpace?.isPortfolio ?? false
  )
  let captures = try await SiriTransactionCapture.resolve(
    body: body, capturedAt: capturedAt,
    analyze: { try await analyzeSiriTransactions(body: $0, context: context) }, clarify: clarify
  )
  // Commit the complete verified plan before dispatch so partial success and
  // interrupted requests retry the original body with the same per-item key.
  let outcome = try await SiriTransactionCapture.dispatch(
    captures,
    enqueue: { enqueuePreparedSiriTransactions(captures, userId: context.userId) },
    submit: { _ = try await submitWalletCaptureRequestBody($0.body, context: context, endpoint: $0.endpoint) },
    finish: { _ = mergePendingWalletCaptureSyncResults(completedIdempotencyKeys: [$0], updatedRecordsByIdempotencyKey: [:]) }
  )
  let saved = outcome.saved
  let queued = outcome.queued
  let errors = outcome.failures
  if saved > 0 { await WalletCaptureSessionBridge.shared.notifySiriSave(userId: context.userId) }
  var messages: [String] = []
  if saved > 0 { messages.append("Logged \(saved) transaction\(saved == 1 ? "" : "s") in Moneko.") }
  if queued > 0 { messages.append("Saved \(queued) transaction\(queued == 1 ? "" : "s") locally. Moneko will sync them when you next open the app online.") }
  if let error = errors.first { messages.append("\(errors.count) transaction\(errors.count == 1 ? "" : "s") could not be saved. \(error)") }
  return messages.joined(separator: " ")
}

private func enqueuePreparedSiriTransactions(_ captures: [SiriPreparedTransaction], userId: String) -> Bool {
  walletPendingCaptureQueue.sync {
    SiriTransactionCapture.enqueue(captures, userId: userId,
      load: loadPendingWalletCaptureRecordsUnlocked, save: savePendingWalletCaptureRecordsUnlocked)
  }
}

@available(iOS 16.0, watchOS 9.0, *)
private func performSiriAssistantAction(
  action: String,
  scopeName: String?,
  currencyCode: String?,
  amount: Double? = nil,
  periodName: String? = nil,
  confirm: ((String) async throws -> Void)? = nil,
  clarify: (String, String) async throws -> String
) async throws -> SiriAssistantResultPayload {
  let defaults = UserDefaults(suiteName: SiriShortcutKeys.appGroupId)
  let generation = defaults?.string(forKey: SiriShortcutKeys.authContextGeneration)
  guard let context = SiriShortcutAuthContext.load() else {
    throw SiriShortcutIntentError.notConfigured
  }

  func currentSession() throws -> SiriShortcutAuthContext {
    guard let current = SiriShortcutAuthContext.load(logFailure: false),
          current.userId == context.userId,
          defaults?.string(forKey: SiriShortcutKeys.authContextGeneration) == generation else {
      throw SiriShortcutIntentError.notConfigured
    }
    return current
  }

  // Distinct action names fail closed against an older backend: in particular,
  // an old server cannot ignore raw fields and write a Personal/current budget.
  var body: [String: Any] = [
    "action": "v2.\(action)",
    "resolutionVersion": 1,
    "referenceInstant": ISO8601DateFormatter().string(from: Date()),
    "deviceTimeZone": TimeZone.current.identifier,
  ]
  if let value = periodName, !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { body["periodText"] = value }
  if let value = scopeName, !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { body["scopeText"] = value }
  if let value = currencyCode, !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { body["currency"] = value }
  if let amount { body["amount"] = amount }
  var rejectedAccessToken: String?
  var refreshedSession: SiriShortcutAuthContext?
  let dataObject = try await SiriFinancialAssistant.resolve(body: body, send: { currentBody in
    let shared = try currentSession()
    let current: SiriShortcutAuthContext
    if let refreshedSession, !refreshedSession.isAccessTokenExpired,
       shared.isAccessTokenExpired || shared.accessToken == rejectedAccessToken {
      current = refreshedSession
    } else {
      current = shared
    }
    return try await WalletCaptureOnlineDispatcher.withSession(
      context: current,
      refresh: { force in
        let latest = try currentSession()
        if force, latest.accessToken != rejectedAccessToken, !latest.isAccessTokenExpired {
          return latest
        }
        let refreshed = try await WalletCaptureSessionBridge.shared.currentContext(for: latest, forceRefresh: force)
        refreshedSession = refreshed
        return refreshed
      },
      operation: { current in
        _ = try currentSession()
        guard let url = URL(string: "\(current.supabaseUrl)/functions/v1/siri-assistant") else {
          throw SiriShortcutIntentError.notConfigured
        }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.timeoutInterval = 30
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("Bearer \(current.accessToken)", forHTTPHeaderField: "Authorization")
        request.setValue(current.supabaseAnonKey, forHTTPHeaderField: "apikey")
        request.httpBody = try JSONSerialization.data(withJSONObject: currentBody)
        let data: Data
        let response: URLResponse
        do { (data, response) = try await FunctionRegion.send(request) }
        catch { throw SiriShortcutIntentError.networkFailure }
        _ = try currentSession()
        guard let http = response as? HTTPURLResponse else { throw SiriShortcutIntentError.networkFailure }
        if http.statusCode == 401 {
          rejectedAccessToken = current.accessToken
          throw SiriShortcutIntentError.missingSession
        }
        if http.statusCode == 403 { throw SiriShortcutIntentError.spaceUnavailable }
        guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
          throw SiriShortcutIntentError.requestFailed
        }
        guard (200...299).contains(http.statusCode), json["success"] as? Bool == true,
              let result = json["data"] as? [String: Any] else {
          throw SiriShortcutIntentError.backendError(
            message: json["error"] as? String ?? "I could not resolve that financial request.", code: nil)
        }
        return result
      }
    )
  }, confirm: confirm.map { confirm in
    { question in
      _ = try currentSession()
      try await confirm(question)
      _ = try currentSession()
    }
  }, clarify: { field, question in
    _ = try currentSession()
    let answer = try await clarify(field, question)
    _ = try currentSession()
    return answer
  })
  _ = try currentSession()
  let speech = (dataObject["speech"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
  guard !speech.isEmpty else {
    throw SiriShortcutIntentError.requestFailed
  }

  return SiriAssistantResultPayload(
    speech: speech,
    shouldOpenApp: dataObject["shouldOpenApp"] as? Bool ?? false
  )
}

@available(iOS 16.0, watchOS 9.0, *)
struct LogIncomeWithSiriIntent: AppIntent {
  static var title: LocalizedStringResource = "Log Income"
  static var description = IntentDescription("Log income in Moneko using your voice.")

  @available(*, deprecated, message: "Use supportedModes when available.")
  static var openAppWhenRun: Bool { false }

  @Parameter(title: "Income", description: "siriLogIncomeDescription", requestValueDialog: "siriLogIncomePrompt")
  var incomeText: String

  @Parameter(title: "Currency")
  var currencyCode: String?

  @Parameter(title: "Scope")
  var scopeName: String?

  func perform() async throws -> some IntentResult & ProvidesDialog {
    let message = try await performSiriTransactionLogging(
      text: incomeText,
      currencyCode: currencyCode,
      scopeName: scopeName,
      typeHint: "income",
      clarify: { try await $incomeText.requestValue(IntentDialog(stringLiteral: $0)) }
    )
    return .result(dialog: IntentDialog(stringLiteral: message))
  }
}

@available(iOS 16.0, watchOS 9.0, *)
struct SetBudgetWithSiriIntent: AppIntent {
  static var title: LocalizedStringResource = "Set Budget"
  static var description = IntentDescription("Set this month's budget in Moneko.")

  @available(*, deprecated, message: "Use supportedModes when available.")
  static var openAppWhenRun: Bool { false }

  @Parameter(title: "Amount")
  var amount: Double

  @Parameter(title: "Currency")
  var currencyCode: String?

  @Parameter(title: "Scope")
  var scopeName: String?

  @Parameter(title: "Period")
  var periodName: String?

  func perform() async throws -> some IntentResult & ProvidesDialog {
    guard amount.isFinite, amount > 0 else {
      throw SiriShortcutIntentError.invalidInput
    }

    let result = try await performSiriAssistantAction(
      action: "budget.set_total",
      scopeName: scopeName,
      currencyCode: currencyCode,
      amount: amount,
      periodName: periodName,
      confirm: { question in
        let dialog = IntentDialog(stringLiteral: question)
        if #available(iOS 18.0, watchOS 11.0, *) {
          try await requestConfirmation(dialog: dialog)
        } else {
          try await requestConfirmation(result: .result(dialog: dialog))
        }
      },
      clarify: { field, question in
        let dialog = IntentDialog(stringLiteral: question)
        if field == "scope" { return try await $scopeName.requestValue(dialog) }
        if field == "currency" { return try await $currencyCode.requestValue(dialog) }
        return try await $periodName.requestValue(dialog)
      }
    )
    return .result(dialog: IntentDialog(stringLiteral: result.speech))
  }
}

@available(iOS 16.0, watchOS 9.0, *)
struct CheckBudgetWithSiriIntent: AppIntent {
  static var title: LocalizedStringResource = "Check Budget"
  static var description = IntentDescription("Check your current budget status in Moneko.")

  @available(*, deprecated, message: "Use supportedModes when available.")
  static var openAppWhenRun: Bool { false }

  @Parameter(title: "Currency")
  var currencyCode: String?

  @Parameter(title: "Scope")
  var scopeName: String?

  @Parameter(title: "Period")
  var periodName: String?

  func perform() async throws -> some IntentResult & ProvidesDialog {
    let result = try await performSiriAssistantAction(
      action: "budget.status",
      scopeName: scopeName,
      currencyCode: currencyCode,
      periodName: periodName,
      clarify: { field, question in
        let dialog = IntentDialog(stringLiteral: question)
        if field == "scope" { return try await $scopeName.requestValue(dialog) }
        if field == "currency" { return try await $currencyCode.requestValue(dialog) }
        return try await $periodName.requestValue(dialog)
      }
    )
    return .result(dialog: IntentDialog(stringLiteral: result.speech))
  }
}

@available(iOS 16.0, watchOS 9.0, *)
struct CheckSpendingWithSiriIntent: AppIntent {
  static var title: LocalizedStringResource = "Check Spending"
  static var description = IntentDescription("Ask Moneko how much you spent in a period or space.")

  @available(*, deprecated, message: "Use supportedModes when available.")
  static var openAppWhenRun: Bool { false }

  @Parameter(title: "Period")
  var periodName: String?

  @Parameter(title: "Currency")
  var currencyCode: String?

  @Parameter(title: "Scope")
  var scopeName: String?

  func perform() async throws -> some IntentResult & ProvidesDialog {
    let result = try await performSiriAssistantAction(
      action: "spend.total",
      scopeName: scopeName,
      currencyCode: currencyCode,
      periodName: periodName,
      clarify: { field, question in
        let dialog = IntentDialog(stringLiteral: question)
        if field == "scope" { return try await $scopeName.requestValue(dialog) }
        return try await $periodName.requestValue(dialog)
      }
    )
    return .result(dialog: IntentDialog(stringLiteral: result.speech))
  }
}

@available(iOS 16.0, watchOS 9.0, *)
struct AnalyzeSpendingWithSiriIntent: AppIntent {
  static var title: LocalizedStringResource = "Analyze Spending"
  static var description = IntentDescription("Get a concise spending analysis from Moneko and open the app for details.")

  @available(*, deprecated, message: "Use supportedModes when available.")
  static var openAppWhenRun: Bool { true }

  @Parameter(title: "Period")
  var periodName: String?

  @Parameter(title: "Currency")
  var currencyCode: String?

  @Parameter(title: "Scope")
  var scopeName: String?

  func perform() async throws -> some IntentResult & ProvidesDialog {
    let result = try await performSiriAssistantAction(
      action: "spend.analysis",
      scopeName: scopeName,
      currencyCode: currencyCode,
      periodName: periodName,
      clarify: { field, question in
        let dialog = IntentDialog(stringLiteral: question)
        if field == "scope" { return try await $scopeName.requestValue(dialog) }
        return try await $periodName.requestValue(dialog)
      }
    )
    let dialog = result.shouldOpenApp
      ? "\(result.speech) Opening Moneko for more detail."
      : result.speech
    return .result(dialog: IntentDialog(stringLiteral: dialog))
  }
}

private func walletCaptureConfigOwnerMatches(
  defaults: UserDefaults,
  expectedUserId: String
) -> Bool {
  let ownerUserId = (defaults.string(forKey: SiriShortcutKeys.walletConfigUserId) ?? "")
    .trimmingCharacters(in: .whitespacesAndNewlines)
  guard !ownerUserId.isEmpty, ownerUserId == expectedUserId else {
    SiriShortcutDiagnostics.record(
      source: "native",
      action: "wallet-config-owner-mismatch",
      message: "Wallet capture config does not belong to the active user.",
      details: [
        "hasOwner": !ownerUserId.isEmpty,
        "expectedUserId": expectedUserId,
      ]
    )
    return false
  }
  return true
}

@available(iOS 16.0, watchOS 9.0, *)
@MainActor
private func loadWalletCaptureDestination(expectedUserId: String) -> ShortcutCaptureDestination? {
  guard let defaults = UserDefaults(suiteName: SiriShortcutKeys.appGroupId) else {
    SiriShortcutDiagnostics.record(
      source: "native",
      action: "wallet-scope-defaults-missing",
      message: "Unable to read wallet capture scope because app group defaults are unavailable."
    )
    return nil
  }

  guard walletCaptureConfigOwnerMatches(
    defaults: defaults,
    expectedUserId: expectedUserId
  ) else {
    return nil
  }

  guard defaults.bool(forKey: SiriShortcutKeys.walletCaptureEnabled) else {
    SiriShortcutDiagnostics.record(
      source: "native",
      action: "wallet-scope-disabled",
      message: "Wallet capture scope requested while wallet capture is disabled."
    )
    return nil
  }

  let scopeId = (defaults.string(forKey: SiriShortcutKeys.walletDefaultScopeId) ?? "")
    .trimmingCharacters(in: .whitespacesAndNewlines)

  let personal = scopeId.isEmpty || scopeId == "personal"
  let accountId = (defaults.string(forKey: SiriShortcutKeys.walletDefaultAccountId) ?? "")
    .trimmingCharacters(in: .whitespacesAndNewlines)
  return ShortcutCaptureDestination(
    householdId: personal ? nil : scopeId,
    isPortfolio: !personal && defaults.bool(forKey: SiriShortcutKeys.walletDefaultIsPortfolio),
    accountId: accountId.isEmpty ? nil : accountId
  )
}

/// `payment` is the same for every run that reports this payment. `request` is
/// the run's own: the server saves a key once, and two identical payments are
/// two purchases.
@available(iOS 16.0, watchOS 9.0, *)
func makeWalletIdempotencyKey(
  userId: String,
  merchantName: String?,
  amount: Double,
  currencyCode: String?,
  transactionDate: String?,
  destination: ShortcutCaptureDestination
) throws -> (payment: String, request: String) {
  let normalizedMerchant = (merchantName ?? "")
    .lowercased()
    .components(separatedBy: .whitespacesAndNewlines)
    .filter { !$0.isEmpty }
    .joined(separator: " ")
  let normalizedCurrency = (currencyCode ?? "")
    .trimmingCharacters(in: .whitespacesAndNewlines)
    .uppercased()
  let normalizedDate = (transactionDate ?? "")
    .trimmingCharacters(in: .whitespacesAndNewlines)
  guard let amountCents = Int(exactly: (amount * 100).rounded()) else {
    throw SiriShortcutIntentError.invalidInput
  }
  let raw = "wallet|\(userId)|\(destination.scopeKey)|\(normalizedMerchant)|\(amountCents)|\(normalizedCurrency)|\(normalizedDate)"
  // The same resolved destination must give the same payment key even if the integration
  // settings change or a different shortcut supplies the identical wallet explicitly.
  let payment = SHA256.hash(data: Data((raw + "|wallet:" + (destination.accountId?.lowercased() ?? "default")).utf8))
    .map { String(format: "%02x", $0) }.joined()
  return (payment, payment + "-" + UUID().uuidString)
}

@available(iOS 16.0, watchOS 9.0, *)
private func reserveWalletIdempotencySlot(idempotencyKey: String) -> Bool {
  walletPendingCaptureQueue.sync {
    guard let defaults = UserDefaults(suiteName: SiriShortcutKeys.appGroupId) else {
      return true
    }

    let now = Int(Date().timeIntervalSince1970)
    // Not only the last one: another capture can come between two runs for one payment.
    var recent = (defaults.dictionary(forKey: SiriShortcutKeys.walletRecentRequests) as? [String: Int] ?? [:])
      .filter { abs(now - $0.value) <= 15 }

    if recent[idempotencyKey] != nil {
      return false
    }

    recent[idempotencyKey] = now
    defaults.set(recent, forKey: SiriShortcutKeys.walletRecentRequests)
    return true
  }
}

@available(iOS 16.0, watchOS 9.0, *)
private func clearWalletIdempotencySlot(idempotencyKey: String) {
  walletPendingCaptureQueue.sync {
    guard let defaults = UserDefaults(suiteName: SiriShortcutKeys.appGroupId) else {
      return
    }
    var recent = defaults.dictionary(forKey: SiriShortcutKeys.walletRecentRequests) ?? [:]
    recent[idempotencyKey] = nil
    defaults.set(recent, forKey: SiriShortcutKeys.walletRecentRequests)
  }
}

@available(iOS 16.0, watchOS 9.0, *)
func resolveWalletCaptureIntentError(
  statusCode: Int,
  data: Data
) -> SiriShortcutIntentError {
  guard
    let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
  else {
    return statusCode == 401 ? .missingSession : .requestFailed
  }

  let backendCode = (json["code"] as? String)?
    .trimmingCharacters(in: .whitespacesAndNewlines)
    .uppercased()
  let backendMessage = (json["error"] as? String)?
    .trimmingCharacters(in: .whitespacesAndNewlines)

  switch backendCode {
  case "WALLET_CAPTURE_DISABLED":
    return .backendError(
      message: backendMessage ?? "Wallet capture is disabled in Moneko.",
      code: backendCode
    )
  case "AUTH_REQUIRED":
    return .missingSession
  case "UNAUTHORIZED":
    // The save endpoints also send this code with 403 when the user may not
    // save into the requested Space (for example after leaving it). A new
    // token cannot change that, so only 401 waits for a session refresh.
    return statusCode == 403 ? .spaceUnavailable : .missingSession
  case "SAVED_NOT_ACCESSIBLE":
    // An earlier attempt stored it before the user left its Space.
    return .savedNotAccessible
  case "DUPLICATE_REQUEST":
    return .duplicateRequest
  default:
    break
  }

  if statusCode == 401 {
    return .missingSession
  }

  if let backendMessage, !backendMessage.isEmpty {
    return .backendError(message: backendMessage, code: backendCode)
  }

  // The response itself is never shown: it is not written for people.
  return .requestFailed
}

private func loadPendingWalletCaptureRecordsUnlocked() -> [[String: Any]] {
  guard
    let json = SharedKeychainStore.shared.read(
      account: SiriShortcutKeys.walletPendingCaptures,
      logFailure: false
    ),
    let data = json.data(using: .utf8),
    let records = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]]
  else {
    return []
  }
  return records
}

private func loadPendingWalletCaptureRecords() -> [[String: Any]] {
  walletPendingCaptureQueue.sync {
    loadPendingWalletCaptureRecordsUnlocked()
  }
}

private func savePendingWalletCaptureRecordsUnlocked(_ records: [[String: Any]]) -> Bool {
  guard !records.isEmpty else {
    SharedKeychainStore.shared.delete(account: SiriShortcutKeys.walletPendingCaptures)
    return SharedKeychainStore.shared.read(
      account: SiriShortcutKeys.walletPendingCaptures,
      logFailure: false
    ) == nil
  }

  do {
    let data = try JSONSerialization.data(withJSONObject: records)
    guard let json = String(data: data, encoding: .utf8) else {
      throw SiriShortcutIntentError.saveFailed
    }
    SharedKeychainStore.shared.write(
      value: json,
      account: SiriShortcutKeys.walletPendingCaptures
    )
    return SharedKeychainStore.shared.read(
      account: SiriShortcutKeys.walletPendingCaptures,
      logFailure: false
    ) == json
  } catch {
    SiriShortcutDiagnostics.record(
      source: "native",
      action: "wallet-pending-save-failed",
      message: "Unable to persist pending wallet captures.",
      details: [
        "error": error.localizedDescription,
      ]
    )
    return false
  }
}

/// One account's captures. Those of other accounts stay in the queue until
/// that account signs in again.
func pendingWalletCaptures(_ records: [[String: Any]], of userId: String?) -> [[String: Any]] {
  guard let userId else { return [] }
  return records.filter { ($0["userId"] as? String) == userId }
}

/// A deleted account never signs in again, so its captures have nowhere to go.
private func erasePendingWalletCaptures(userId: String) {
  walletPendingCaptureQueue.sync {
    let records = loadPendingWalletCaptureRecordsUnlocked()
    let kept = records.filter { ($0["userId"] as? String) != userId }
    if kept.count < records.count { _ = savePendingWalletCaptureRecordsUnlocked(kept) }
  }
}

private func mergePendingWalletCaptureSyncResults(
  completedIdempotencyKeys: Set<String>,
  updatedRecordsByIdempotencyKey: [String: [String: Any]]
) -> [[String: Any]] {
  walletPendingCaptureQueue.sync {
    let latestRecords = loadPendingWalletCaptureRecordsUnlocked()
    let mergedRecords = latestRecords.compactMap { record -> [String: Any]? in
      guard let idempotencyKey = record["idempotencyKey"] as? String else {
        return nil
      }
      if completedIdempotencyKeys.contains(idempotencyKey) {
        return nil
      }
      return updatedRecordsByIdempotencyKey[idempotencyKey] ?? record
    }
    _ = savePendingWalletCaptureRecordsUnlocked(mergedRecords)
    return mergedRecords
  }
}

private func updatedPendingWalletCaptureRecord(
  _ record: [String: Any],
  error: String
) -> [String: Any] {
  var updated = record
  let attemptCount = (record["attemptCount"] as? Int ?? 0) + 1
  updated["attemptCount"] = attemptCount
  updated["lastAttemptAt"] = makeDiagnosticsTimestamp()
  updated["lastError"] = error
  return updated
}

@available(iOS 16.0, watchOS 9.0, *)
private func enqueuePendingWalletCapture(
  body: [String: Any],
  idempotencyKey: String,
  userId: String,
  merchantName: String,
  amount: Double,
  endpoint: String = "save-wallet-transaction"
) -> Bool {
  walletPendingCaptureQueue.sync {
    var records = loadPendingWalletCaptureRecordsUnlocked()
    if records.contains(where: { ($0["idempotencyKey"] as? String) == idempotencyKey }) {
      SiriShortcutDiagnostics.record(
        source: "shortcut",
        action: "wallet-offline-queue-duplicate",
        message: "Wallet capture was already queued for offline sync.",
        details: [
          "idempotencyKey": idempotencyKey,
        ]
      )
      return records.contains { ($0["idempotencyKey"] as? String) == idempotencyKey && ($0["userId"] as? String) == userId }
    }

    guard pendingWalletCaptures(records, of: userId).count < 100 else {
      SiriShortcutDiagnostics.record(
        source: "shortcut",
        action: "wallet-offline-queue-full",
        message: "Wallet capture could not be queued because the offline queue is full.",
        details: [
          "pendingCount": records.count,
        ]
      )
      return false
    }

    records.append([
      "id": UUID().uuidString,
      "idempotencyKey": idempotencyKey,
      "userId": userId,
      "merchantName": merchantName,
      "amount": amount,
      "endpoint": endpoint,
      "queuedAt": makeDiagnosticsTimestamp(),
      "attemptCount": 0,
      "body": body,
    ])

    guard savePendingWalletCaptureRecordsUnlocked(records) else {
      SiriShortcutDiagnostics.record(
        source: "shortcut",
        action: "wallet-offline-queue-save-failed",
        message: "Wallet capture could not be saved locally for offline sync.",
        details: [
          "pendingCount": records.count,
        ]
      )
      return false
    }

    SiriShortcutDiagnostics.record(
      source: "shortcut",
      action: "wallet-offline-queued",
      message: "Wallet capture was saved locally for later sync.",
      details: [
        "pendingCount": records.count,
      ]
    )
    return true
  }
}

@available(iOS 16.0, watchOS 9.0, *)
func makeWalletCaptureRequestBody(
  idempotencyKey: String,
  merchantName: String,
  amount: Double,
  currencyCode: String?,
  destination: ShortcutCaptureDestination
) -> [String: Any] {
  var transaction: [String: Any] = [
    "amount": amount,
    "merchantName": merchantName,
  ]
  if let currencyCode {
    transaction["currency"] = currencyCode
  }
  var body: [String: Any] = [
    "captureSource": "ios_wallet_shortcut",
    "idempotencyKey": idempotencyKey,
    "clientCreatedAt": ISO8601DateFormatter().string(from: Date()),
    "transaction": transaction,
  ]
  destination.apply(to: &body)
  return body
}

@available(iOS 16.0, watchOS 9.0, *)
private func submitWalletCaptureRequestBody(
  _ body: [String: Any],
  context: SiriShortcutAuthContext,
  endpoint: String = "save-wallet-transaction"
) async throws -> WalletCaptureAcknowledgement {
  try await WalletCaptureOnlineDispatcher.submit(
    context: context,
    refresh: { forceRefresh in
      try await WalletCaptureSessionBridge.shared.currentContext(
        for: context,
        forceRefresh: forceRefresh
      )
    },
    save: { currentContext in
      try await submitWalletCaptureRequestBodyOnce(body, context: currentContext, endpoint: endpoint)
    }
  )
}

@available(iOS 16.0, watchOS 9.0, *)
private func submitWalletCaptureRequestBodyOnce(
  _ body: [String: Any],
  context: SiriShortcutAuthContext,
  endpoint: String = "save-wallet-transaction"
) async throws -> WalletCaptureAcknowledgement {
  let allowedEndpoints = ["save-wallet-transaction", "classify-notification-capture", "save-expense", "save-income"]
  guard
    allowedEndpoints.contains(endpoint),
    let url = URL(string: "\(context.supabaseUrl)/functions/v1/\(endpoint)")
  else {
    throw SiriShortcutIntentError.notConfigured
  }

  var request = URLRequest(url: url)
  request.httpMethod = "POST"
  request.timeoutInterval = 25
  request.setValue("application/json", forHTTPHeaderField: "Content-Type")
  request.setValue("Bearer \(context.accessToken)", forHTTPHeaderField: "Authorization")
  request.setValue(context.supabaseAnonKey, forHTTPHeaderField: "apikey")
  request.httpBody = try JSONSerialization.data(withJSONObject: body)
  if let key = body["idempotencyKey"] as? String { request.setValue(key, forHTTPHeaderField: "x-idempotency-key") }

  SiriShortcutDiagnostics.record(
    source: "shortcut",
    action: "wallet-request-start",
    message: "Calling \(endpoint) edge function.",
    details: [
      "url": url.absoluteString,
      "body": "<redacted capture payload>",
    ]
  )

  let data: Data
  let response: URLResponse
  do {
    (data, response) = try await FunctionRegion.send(request)
  } catch {
    SiriShortcutDiagnostics.record(
      source: "shortcut",
      action: "wallet-request-network-error",
      message: "Wallet capture network request failed.",
      details: [
        "error": error.localizedDescription,
      ]
    )
    throw SiriShortcutIntentError.networkFailure
  }
  guard let httpResponse = response as? HTTPURLResponse else {
    SiriShortcutDiagnostics.record(
      source: "shortcut",
      action: "wallet-request-invalid-response",
      message: "Wallet capture response was not HTTP."
    )
    throw SiriShortcutIntentError.networkFailure
  }

  SiriShortcutDiagnostics.record(
    source: "shortcut",
    action: "wallet-request-finished",
    message: "Wallet capture edge function returned a response.",
    details: [
      "statusCode": httpResponse.statusCode,
      "body": "<redacted capture response>",
    ]
  )

  if httpResponse.statusCode == 401 || httpResponse.statusCode == 403 {
    throw resolveWalletCaptureIntentError(
      statusCode: httpResponse.statusCode,
      data: data
    )
  }

  if httpResponse.statusCode == 409 {
    if WalletCaptureRetryPolicy.isRetryable(statusCode: 409, responseBody: data) {
      throw SiriShortcutIntentError.retryableFailure(statusCode: 409)
    }
    if endpoint == "save-expense" || endpoint == "save-income" {
      throw resolveWalletCaptureIntentError(statusCode: httpResponse.statusCode, data: data)
    }
    SiriShortcutDiagnostics.record(
      source: "shortcut",
      action: "wallet-duplicate-confirmed",
      message: "Wallet capture server reported a duplicate request."
    )
    return .duplicate
  }

  if WalletCaptureRetryPolicy.isRetryable(statusCode: httpResponse.statusCode) {
    throw SiriShortcutIntentError.retryableFailure(statusCode: httpResponse.statusCode)
  }

  guard (200...299).contains(httpResponse.statusCode) else {
    throw resolveWalletCaptureIntentError(
      statusCode: httpResponse.statusCode,
      data: data
    )
  }

  guard
    WalletCaptureRetryPolicy.isConfirmedSuccess(responseBody: data),
    let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
  else {
    throw SiriShortcutIntentError.networkFailure
  }

  if endpoint == "save-expense" || endpoint == "save-income" {
    guard let saved = json["data"] as? [String: Any], saved["id"] is String else {
      throw SiriShortcutIntentError.networkFailure
    }
  }

  let acknowledgement = WalletCaptureAcknowledgement.confirmed(json)
  if acknowledgement == .duplicate {
    SiriShortcutDiagnostics.record(
      source: "shortcut",
      action: "wallet-duplicate-json",
      message: "Wallet capture JSON payload marked this request as a duplicate."
    )
  }
  return acknowledgement
}

/// Never tried first, then the one tried longest ago. A capture that keeps
/// failing for now goes behind the others instead of holding them back.
func pendingWalletCapturesInRetryOrder(_ records: [[String: Any]]) -> [[String: Any]] {
  records.sorted {
    ($0["lastAttemptAt"] as? String ?? "") < ($1["lastAttemptAt"] as? String ?? "")
  }
}

@available(iOS 16.0, watchOS 9.0, *)
private func syncPendingWalletCaptures() async -> [String: Any] {
  let records = pendingWalletCaptures(
    loadPendingWalletCaptureRecords(),
    of: SharedKeychainStore.shared.read(account: SiriShortcutKeys.userIdAccount, logFailure: false)
  )
  guard !records.isEmpty else {
    return [
      "attempted": 0,
      "synced": 0,
      "remaining": 0,
    ]
  }

  SiriShortcutDiagnostics.record(
    source: "native",
    action: "wallet-pending-sync-start",
    message: "Starting pending wallet capture sync.",
    details: [
      "pendingCount": records.count,
    ]
  )

  guard let context = SiriShortcutAuthContext.load(logFailure: false) else {
    SiriShortcutDiagnostics.record(
      source: "native",
      action: "wallet-pending-sync-missing-auth",
      message: "Pending wallet captures could not sync because auth context is missing.",
      details: [
        "pendingCount": records.count,
      ]
    )
    return [
      "attempted": 0,
      "synced": 0,
      "remaining": records.count,
    ]
  }

  if context.isAccessTokenExpired {
    return [
      "attempted": 0,
      "synced": 0,
      "remaining": records.count,
      "requiresSessionRefresh": true,
    ]
  }

  var attempted = 0
  var synced = 0
  var requiresSessionRefresh = false
  var failedSiriCaptures: [[String: String]] = []
  var completedIdempotencyKeys = Set<String>()
  var updatedRecordsByIdempotencyKey: [String: [String: Any]] = [:]
  var temporaryServerFailures = 0

  for record in pendingWalletCapturesInRetryOrder(records) {
    guard let idempotencyKey = record["idempotencyKey"] as? String,
          let body = record["body"] as? [String: Any] else {
      SiriShortcutDiagnostics.record(
        source: "native",
        action: "wallet-pending-sync-invalid-record",
        message: "Dropping malformed pending wallet capture record."
      )
      continue
    }

    guard (record["userId"] as? String) == context.userId else {
      continue
    }

    attempted += 1
    do {
      let endpoint = (record["endpoint"] as? String) ?? "save-wallet-transaction"
      _ = try await submitWalletCaptureRequestBodyOnce(
        body,
        context: context,
        endpoint: endpoint
      )
      synced += 1
      completedIdempotencyKeys.insert(idempotencyKey)
    } catch SiriShortcutIntentError.networkFailure {
      let updated = updatedPendingWalletCaptureRecord(record, error: "networkFailure")
      updatedRecordsByIdempotencyKey[idempotencyKey] = updated
      break
    } catch SiriShortcutIntentError.missingSession {
      let updated = updatedPendingWalletCaptureRecord(record, error: "missingSession")
      updatedRecordsByIdempotencyKey[idempotencyKey] = updated
      requiresSessionRefresh = true
      break
    } catch SiriShortcutIntentError.retryableFailure(let statusCode) {
      updatedRecordsByIdempotencyKey[idempotencyKey] = updatedPendingWalletCaptureRecord(
        record,
        error: "HTTP \(statusCode)"
      )
      // The server answered, so the next capture can still be saved. After a
      // few such answers it is the server that is down.
      temporaryServerFailures += 1
      if temporaryServerFailures == 3 { break }
    } catch SiriShortcutIntentError.savedNotAccessible {
      // Stored by an earlier attempt: never held, sent again or reported lost.
      completedIdempotencyKeys.insert(idempotencyKey)
      failedSiriCaptures.append([
        "id": idempotencyKey, "userId": context.userId, "code": "SAVED_NOT_ACCESSIBLE",
      ])
    } catch SiriShortcutIntentError.spaceUnavailable {
      // The server refused this record, not the session. Drop it, report it
      // and continue with the records queued after it, as Android does.
      completedIdempotencyKeys.insert(idempotencyKey)
      failedSiriCaptures.append(["id": idempotencyKey, "userId": context.userId])
    } catch {
      let endpoint = record["endpoint"] as? String
      if endpoint == "save-expense" || endpoint == "save-income" {
        completedIdempotencyKeys.insert(idempotencyKey)
        failedSiriCaptures.append(["id": idempotencyKey, "userId": context.userId])
        continue
      }
      let updated = updatedPendingWalletCaptureRecord(record, error: error.localizedDescription)
      if (updated["attemptCount"] as? Int ?? 0) < 5 {
        updatedRecordsByIdempotencyKey[idempotencyKey] = updated
      } else {
        completedIdempotencyKeys.insert(idempotencyKey)
        SiriShortcutDiagnostics.record(
          source: "native",
          action: "wallet-pending-sync-dropped",
          message: "Dropping pending wallet capture after repeated sync failures.",
          details: [
            "error": error.localizedDescription,
            "attemptCount": updated["attemptCount"] as? Int ?? 0,
          ]
        )
      }
    }
  }

  let remainingCount = pendingWalletCaptures(mergePendingWalletCaptureSyncResults(
    completedIdempotencyKeys: completedIdempotencyKeys,
    updatedRecordsByIdempotencyKey: updatedRecordsByIdempotencyKey
  ), of: context.userId).count
  SiriShortcutDiagnostics.record(
    source: "native",
    action: "wallet-pending-sync-finished",
    message: "Pending wallet capture sync finished.",
    details: [
      "attempted": attempted,
      "synced": synced,
      "remaining": remainingCount,
    ]
  )

  return [
    "attempted": attempted,
    "synced": synced,
    "remaining": remainingCount,
    "requiresSessionRefresh": requiresSessionRefresh,
    "failedSiriCaptures": failedSiriCaptures,
  ]
}

@available(iOS 16.0, watchOS 9.0, *)
private func performWalletPaymentIntegrationCapture(
  merchantName: String?,
  amount: Double?,
  currencyCode: String?,
  destinationSpace: ShortcutDestinationSpace?,
  destinationWallet: ShortcutDestinationWallet?
) async throws -> String {
  let rawCurrencyCode = currencyCode?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
  let normalizedCurrencyCode = normalizeSiriCurrencyCode(rawCurrencyCode)
  if !rawCurrencyCode.isEmpty && normalizedCurrencyCode == nil {
    throw SiriShortcutIntentError.invalidCurrency
  }
  SiriShortcutDiagnostics.record(
    source: "shortcut",
    action: "wallet-perform-start",
    message: "Wallet shortcut execution started.",
    details: [
      "merchant": merchantName ?? "",
      "amount": amount ?? -1,
      "currency": normalizedCurrencyCode ?? "",
    ]
  )

  guard let amount, amount > 0 else {
    SiriShortcutDiagnostics.record(
      source: "shortcut",
      action: "wallet-invalid-amount",
      message: "Wallet shortcut rejected an invalid amount.",
      details: [
        "amount": amount ?? -1,
      ]
    )
    throw SiriShortcutIntentError.invalidInput
  }

  let normalizedMerchantName = merchantName?
    .trimmingCharacters(in: .whitespacesAndNewlines)
  let resolvedMerchantName = normalizedMerchantName

  guard let resolvedMerchantName, !resolvedMerchantName.isEmpty else {
    SiriShortcutDiagnostics.record(
      source: "shortcut",
      action: "wallet-invalid-merchant",
      message: "Wallet shortcut rejected an empty merchant name."
    )
    throw SiriShortcutIntentError.invalidInput
  }
  let payment = capturedPaymentLabel(
    merchantName: resolvedMerchantName, amount: amount, currencyCode: normalizedCurrencyCode)
  let savedOffline = String(format: String(localized: "capturePaymentOffline"), payment)

  guard let context = SiriShortcutAuthContext.load() else {
    SiriShortcutDiagnostics.record(
      source: "shortcut",
      action: "wallet-auth-missing",
      message: "Wallet shortcut could not load shared auth context."
    )
    throw SiriShortcutIntentError.notConfigured
  }

  guard let configuredDestination = await loadWalletCaptureDestination(expectedUserId: context.userId) else {
    SiriShortcutDiagnostics.record(
      source: "shortcut",
      action: "wallet-scope-missing",
      message: "Wallet shortcut could not load an enabled capture scope."
    )
    throw SiriShortcutIntentError.notConfigured
  }
  let destination = try resolveShortcutCaptureDestination(
    selectedSpace: destinationSpace,
    selectedWallet: destinationWallet,
    fallback: configuredDestination,
    catalog: ShortcutDestinationCatalog.load(for: context.userId)
  )

  let (paymentKey, idempotencyKey) = try makeWalletIdempotencyKey(
    userId: context.userId,
    merchantName: resolvedMerchantName,
    amount: amount,
    currencyCode: normalizedCurrencyCode,
    transactionDate: nil,
    destination: destination
  )
  // iOS does not name the payment and can run the automation twice for one:
  // the same content within seconds is the same payment.
  if !reserveWalletIdempotencySlot(idempotencyKey: paymentKey) {
    SiriShortcutDiagnostics.record(
      source: "shortcut",
      action: "wallet-duplicate-request",
      message: "Wallet shortcut request matched an existing idempotency slot.",
      details: [
        "idempotencyKey": paymentKey,
      ]
    )
    if loadPendingWalletCaptureRecords().contains(where: {
      ($0["idempotencyKey"] as? String)?.hasPrefix(paymentKey) == true && ($0["userId"] as? String) == context.userId
    }) {
      return savedOffline
    }
    return String(localized: "capturePaymentDuplicate")
  }

  var shouldKeepIdempotencySlot = false
  defer {
    if !shouldKeepIdempotencySlot {
      clearWalletIdempotencySlot(idempotencyKey: paymentKey)
    }
  }

  let body = makeWalletCaptureRequestBody(
    idempotencyKey: idempotencyKey,
    merchantName: resolvedMerchantName,
    amount: amount,
    currencyCode: normalizedCurrencyCode,
    destination: destination
  )

  do {
    let result = try await NotificationShortcutCaptureDispatcher.submit(
      enqueue: {
        enqueuePendingWalletCapture(body: body, idempotencyKey: idempotencyKey,
          userId: context.userId, merchantName: resolvedMerchantName, amount: amount)
      },
      send: {
        try await submitWalletCaptureRequestBody(body, context: context)
      },
      finish: {
        _ = mergePendingWalletCaptureSyncResults(completedIdempotencyKeys: [idempotencyKey],
          updatedRecordsByIdempotencyKey: [:])
      }
    )
    shouldKeepIdempotencySlot = true
    await WalletCaptureSessionBridge.shared.notifySiriSave(userId: context.userId)
    if result == .duplicate {
      return String(localized: "capturePaymentDuplicate")
    }
  } catch let error where (error as? SiriShortcutIntentError)?.canQueueCapture ?? true {
    // The queue already owns the original body and actor, including process death
    // during the first request. Do not rebuild or re-date it on retry.
    shouldKeepIdempotencySlot = true
    return savedOffline
  }

  SiriShortcutDiagnostics.record(
    source: "shortcut",
    action: "wallet-success",
    message: "Wallet transaction captured successfully.",
    details: [
      "merchant": resolvedMerchantName,
      "amount": amount,
      "currency": normalizedCurrencyCode ?? "",
      "scope": destination.scopeKey,
    ]
  )
  return String(format: String(localized: "capturePaymentSaved"), payment)
}

/// "Tesco (€12.99)". Without a currency the payment gets its wallet's, which is
/// not known here: the amount then stands alone.
func capturedPaymentLabel(
  merchantName: String, amount: Double, currencyCode: String?, locale: Locale = .current
) -> String {
  let value: String
  if let currencyCode {
    value = amount.formatted(.currency(code: currencyCode).locale(locale))
  } else {
    let digits = amount.rounded() == amount ? 0 : 2
    value = amount.formatted(.number.precision(.fractionLength(digits)).locale(locale))
  }
  // Keeps its own reading direction inside an Urdu sentence.
  return "\u{2068}\(merchantName) (\(value))\u{2069}"
}

@available(iOS 16.0, watchOS 9.0, *)
struct CaptureWalletTransactionIntent: AppIntent {
  static var title: LocalizedStringResource = "capture_wallet_transaction_title"
  static var description = IntentDescription("Capture a wallet transaction in Moneko using the merchant and amount from Shortcuts.")

  @available(*, deprecated, message: "Use supportedModes when available.")
  static var openAppWhenRun: Bool { false }

  @Parameter(
    title: "Merchant",
    requestValueDialog: IntentDialog("Where did you spend?")
  )
  var merchantName: String?

  @Parameter(
    title: "Amount",
    requestValueDialog: IntentDialog("How much did you spend?")
  )
  var amount: Double?

  @Parameter(
    title: "Currency (Optional, e.g. USD, GBP)",
    description: "Leave blank to use the destination wallet's currency, or your Moneko preferred currency if no wallet is set."
  )
  var currencyCode: String?

  @Parameter(
    title: "Destination Space",
    description: "Leave blank to use your Apple Pay Integration destination."
  )
  var destinationSpace: ShortcutDestinationSpace?

  @Parameter(
    title: "Destination Wallet",
    description: "Choose a wallet after selecting its Moneko space."
  )
  var destinationWallet: ShortcutDestinationWallet?

  func perform() async throws -> some IntentResult & ProvidesDialog {
    do {
      let message = try await performWalletPaymentIntegrationCapture(
        merchantName: merchantName,
        amount: amount,
        currencyCode: currencyCode,
        destinationSpace: destinationSpace,
        destinationWallet: destinationWallet
      )
      return .result(dialog: IntentDialog(stringLiteral: message))
    } catch let intentError as SiriShortcutIntentError {
      SiriShortcutDiagnostics.record(
        source: "shortcut",
        action: "wallet-intent-error",
        message: "Wallet shortcut finished with a handled intent error.",
        details: [
          "error": String(describing: intentError),
          "description": intentError.localizedDescription,
        ]
      )
      return .result(
        dialog: IntentDialog(
          stringLiteral: captureFailureDialog(
            for: intentError, otherwise: String(localized: "capturePaymentFailed"))
        )
      )
    } catch {
      let rawMessage = error.localizedDescription.trimmingCharacters(in: .whitespacesAndNewlines)
      let fallbackMessage = String(describing: error).trimmingCharacters(in: .whitespacesAndNewlines)
      SiriShortcutDiagnostics.record(
        source: "shortcut",
        action: "wallet-intent-unexpected-error",
        message: "Wallet shortcut finished with an unexpected error.",
        details: [
          "error": !rawMessage.isEmpty ? rawMessage : fallbackMessage,
          "type": String(describing: type(of: error)),
        ]
      )
      return .result(
        dialog: IntentDialog(
          stringLiteral: String(localized: "capturePaymentFailed")
        )
      )
    }
  }
}

@available(iOS 16.0, watchOS 9.0, *)
struct ShortcutDestinationSpace: AppEntity, Codable, Hashable {
  static var typeDisplayRepresentation = TypeDisplayRepresentation(name: "Moneko Space")
  static var defaultQuery = ShortcutDestinationSpaceQuery()

  let id: String
  let name: String
  let isPortfolio: Bool

  var displayRepresentation: DisplayRepresentation {
    let kind = id == "personal" ? "Personal" : isPortfolio ? "Portfolio" : "Household"
    return DisplayRepresentation(title: "\(name)", subtitle: "\(kind)")
  }
}

@available(iOS 16.0, watchOS 9.0, *)
struct ShortcutDestinationWallet: AppEntity, Codable, Hashable {
  static var typeDisplayRepresentation = TypeDisplayRepresentation(name: "Moneko Wallet")
  static var defaultQuery = ShortcutDestinationWalletQuery()

  let id: String
  let name: String
  let spaceId: String
  let currency: String

  var displayRepresentation: DisplayRepresentation {
    DisplayRepresentation(title: "\(name)", subtitle: "\(currency)")
  }
}

@available(iOS 16.0, watchOS 9.0, *)
struct ShortcutDestinationCatalog {
  let spaces: [ShortcutDestinationSpace]
  let wallets: [ShortcutDestinationWallet]
  /// Spaces that only other accounts used on this iPhone.
  let otherAccountSpaceIds: Set<String>

  init(
    spaces: [ShortcutDestinationSpace],
    wallets: [ShortcutDestinationWallet],
    otherAccountSpaceIds: Set<String> = []
  ) {
    var normalizedSpaces: [ShortcutDestinationSpace] = []
    var seenSpaceIds = Set<String>()
    for space in spaces {
      let id = space.id.trimmingCharacters(in: .whitespacesAndNewlines)
      let name = space.name.trimmingCharacters(in: .whitespacesAndNewlines)
      guard !id.isEmpty, !name.isEmpty, seenSpaceIds.insert(id).inserted else {
        continue
      }
      normalizedSpaces.append(
        ShortcutDestinationSpace(
          id: id,
          name: name,
          isPortfolio: id == "personal" ? false : space.isPortfolio
        )
      )
    }
    if !seenSpaceIds.contains("personal") {
      normalizedSpaces.insert(
        ShortcutDestinationSpace(id: "personal", name: "Personal", isPortfolio: false),
        at: 0
      )
      seenSpaceIds.insert("personal")
    }
    normalizedSpaces.sort { left, right in
      if left.id == "personal" { return true }
      if right.id == "personal" { return false }
      return left.name.localizedStandardCompare(right.name) == .orderedAscending
    }

    var normalizedWallets: [ShortcutDestinationWallet] = []
    var seenWalletIds = Set<String>()
    for wallet in wallets {
      let id = wallet.id.trimmingCharacters(in: .whitespacesAndNewlines)
      let name = wallet.name.trimmingCharacters(in: .whitespacesAndNewlines)
      let spaceId = wallet.spaceId.trimmingCharacters(in: .whitespacesAndNewlines)
      let currency = wallet.currency
        .trimmingCharacters(in: .whitespacesAndNewlines)
        .uppercased()
      let isIsoCurrencyCode = currency.utf8.count == 3 && currency.utf8.allSatisfy {
        $0 >= 65 && $0 <= 90
      }
      guard
        !id.isEmpty,
        !name.isEmpty,
        isIsoCurrencyCode,
        seenSpaceIds.contains(spaceId),
        seenWalletIds.insert(id).inserted
      else {
        continue
      }
      normalizedWallets.append(
        ShortcutDestinationWallet(
          id: id,
          name: name,
          spaceId: spaceId,
          currency: currency
        )
      )
    }
    normalizedWallets.sort { left, right in
      let nameOrder = left.name.localizedStandardCompare(right.name)
      return nameOrder == .orderedSame
        ? left.currency.localizedStandardCompare(right.currency) == .orderedAscending
        : nameOrder == .orderedAscending
    }

    self.spaces = normalizedSpaces
    self.wallets = normalizedWallets
    self.otherAccountSpaceIds = otherAccountSpaceIds.subtracting(seenSpaceIds)
  }

  func wallets(for spaceId: String?) -> [ShortcutDestinationWallet] {
    guard let spaceId else { return [] }
    return wallets.filter { $0.spaceId == spaceId }
  }

  static func load() -> ShortcutDestinationCatalog? {
    guard
      let currentUserId = SharedKeychainStore.shared.read(
        account: SiriShortcutKeys.userIdAccount,
        logFailure: false
      )?.trimmingCharacters(in: .whitespacesAndNewlines),
      !currentUserId.isEmpty
    else {
      return nil
    }

    return load(for: currentUserId)
  }

  static func load(for userId: String) -> ShortcutDestinationCatalog? {
    guard let defaults = UserDefaults(suiteName: SiriShortcutKeys.appGroupId) else { return nil }
    return load(from: defaults, userId: userId)
  }

  private struct Snapshot: Decodable {
    let userId: String
    let spaces: [ShortcutDestinationSpace]
    let wallets: [ShortcutDestinationWallet]
  }

  /// The widget numbers of each Space are saved with the account they belong to
  /// and stay when another account signs in.
  private static func otherAccountSpaceIds(in defaults: UserDefaults, userId: String) -> Set<String> {
    let prefix = "widget_snapshot_"
    var own = Set<String>()
    var others = Set<String>()
    for (key, value) in defaults.dictionaryRepresentation() where key.hasPrefix(prefix) {
      guard let owner = appGroupValueOwner(value) else { continue }
      let spaceId = String(key.dropFirst(prefix.count).prefix { $0 != "_" })
      if owner == userId { own.insert(spaceId) } else { others.insert(spaceId) }
    }
    return others.subtracting(own)
  }

  static func load(from defaults: UserDefaults, userId: String) -> ShortcutDestinationCatalog? {
    guard !userId.isEmpty else { return nil }
    if let snapshot = defaults.object(forKey: SiriShortcutKeys.shortcutDestinationCatalog) {
      guard let json = snapshot as? String,
            let value = try? JSONDecoder().decode(Snapshot.self, from: Data(json.utf8)),
            value.userId == userId else { return nil }
      return ShortcutDestinationCatalog(
        spaces: value.spaces, wallets: value.wallets,
        otherAccountSpaceIds: otherAccountSpaceIds(in: defaults, userId: userId)
      )
    }
    // Existing automations can run after an upgrade, before Flutter publishes its first snapshot.
    guard defaults.string(forKey: SiriShortcutKeys.shortcutDestinationCatalogUserId) == userId else {
      return nil
    }
    let decoder = JSONDecoder()
    let spaces = defaults.string(forKey: SiriShortcutKeys.shortcutDestinationSpaces)
      .flatMap { $0.data(using: .utf8) }
      .flatMap { try? decoder.decode([ShortcutDestinationSpace].self, from: $0) } ?? []
    let wallets = defaults.string(forKey: SiriShortcutKeys.shortcutDestinationWallets)
      .flatMap { $0.data(using: .utf8) }
      .flatMap { try? decoder.decode([ShortcutDestinationWallet].self, from: $0) } ?? []
    return ShortcutDestinationCatalog(
      spaces: spaces, wallets: wallets,
      otherAccountSpaceIds: otherAccountSpaceIds(in: defaults, userId: userId)
    )
  }
}

@available(iOS 16.0, watchOS 9.0, *)
struct ShortcutDestinationSpaceQuery: EntityStringQuery {
  func entities(for identifiers: [String]) async throws -> [ShortcutDestinationSpace] {
    let spaces = ShortcutDestinationCatalog.load()?.spaces ?? []
    // Omitting a saved ID makes Shortcuts pass nil for this optional parameter.
    // Retain the ID so a deleted selection cannot turn into the configured default.
    return identifiers.map { id in
      spaces.first { $0.id == id }
        ?? ShortcutDestinationSpace(id: id, name: "Unavailable Space", isPortfolio: false)
    }
  }

  func entities(matching string: String) async throws -> [ShortcutDestinationSpace] {
    guard let catalog = ShortcutDestinationCatalog.load() else { return [] }
    let query = string.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !query.isEmpty else { return catalog.spaces }
    return catalog.spaces.filter { $0.name.localizedStandardContains(query) }
  }

  func suggestedEntities() async throws -> [ShortcutDestinationSpace] {
    ShortcutDestinationCatalog.load()?.spaces ?? []
  }
}

@available(iOS 16.0, watchOS 9.0, *)
struct ShortcutDestinationWalletQuery: EntityStringQuery {
  // Store the dependency wrappers directly on the query so Shortcuts can supply the
  // current intent. Their types are only available on iOS 17 and later.
  private let walletSpaceDependency: (any Sendable)?
  private let notificationSpaceDependency: (any Sendable)?

  init() {
    if #available(iOS 17.0, watchOS 10.0, *) {
      walletSpaceDependency = IntentParameterDependency<CaptureWalletTransactionIntent>(\.$destinationSpace)
      notificationSpaceDependency = IntentParameterDependency<CaptureTransactionNotificationIntent>(\.$destinationSpace)
    } else {
      walletSpaceDependency = nil
      notificationSpaceDependency = nil
    }
  }

  @available(iOS 17.0, watchOS 10.0, *)
  private var selectedSpaceId: String? {
    let wallet = walletSpaceDependency as? IntentParameterDependency<CaptureWalletTransactionIntent>
    let notification = notificationSpaceDependency as? IntentParameterDependency<CaptureTransactionNotificationIntent>
    return wallet?.wrappedValue?.destinationSpace.id ?? notification?.wrappedValue?.destinationSpace.id
  }

  private var availableWallets: [ShortcutDestinationWallet] {
    guard let catalog = ShortcutDestinationCatalog.load() else { return [] }
    if #available(iOS 17.0, watchOS 10.0, *) {
      return catalog.wallets(for: selectedSpaceId)
    }
    return catalog.wallets
  }

  func entities(for identifiers: [String]) async throws -> [ShortcutDestinationWallet] {
    // Resolving a saved ID can happen outside the editor, without a Space dependency.
    let wallets = ShortcutDestinationCatalog.load()?.wallets ?? []
    return identifiers.map { id in
      wallets.first { $0.id == id }
        ?? ShortcutDestinationWallet(id: id, name: "Unavailable Wallet", spaceId: "", currency: "")
    }
  }

  func entities(matching string: String) async throws -> [ShortcutDestinationWallet] {
    let wallets = availableWallets
    let query = string.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !query.isEmpty else { return wallets }
    return wallets.filter {
      $0.name.localizedStandardContains(query) ||
        $0.currency.localizedStandardContains(query)
    }
  }

  func suggestedEntities() async throws -> [ShortcutDestinationWallet] {
    availableWallets
  }
}

struct ShortcutCaptureDestination {
  let householdId: String?
  let isPortfolio: Bool
  let accountId: String?

  var scopeKey: String {
    householdId ?? "personal"
  }

  func apply(to body: inout [String: Any]) {
    if let householdId {
      body["householdId"] = householdId
      body["isPortfolio"] = isPortfolio
    }
    if let accountId {
      body["accountId"] = accountId
    }
  }
}

@available(iOS 16.0, watchOS 9.0, *)
func resolveShortcutCaptureDestination(
  selectedSpace: ShortcutDestinationSpace?,
  selectedWallet: ShortcutDestinationWallet?,
  fallback: ShortcutCaptureDestination?,
  catalog: @autoclosure () -> ShortcutDestinationCatalog?
) throws -> ShortcutCaptureDestination {
  let destination: ShortcutCaptureDestination
  if let selectedSpace {
    // A Space of another account must not turn into this account's Personal.
    guard let catalog = catalog(), !catalog.otherAccountSpaceIds.contains(selectedSpace.id) else {
      throw SiriShortcutIntentError.invalidDestination
    }
    // A Space the user left or a wallet that was archived or deleted is no longer
    // in the catalog. Its ID is still sent: the server then saves the payment to
    // Personal or without a wallet. Only a wallet of another Space is refused.
    let space = catalog.spaces.first(where: { $0.id == selectedSpace.id }) ?? selectedSpace
    if let selectedWallet {
      let walletSpaceId = catalog.wallets.first(where: { $0.id == selectedWallet.id })?.spaceId
        ?? selectedWallet.spaceId
      guard walletSpaceId == space.id || walletSpaceId.isEmpty else {
        throw SiriShortcutIntentError.invalidDestination
      }
    }
    destination = ShortcutCaptureDestination(
      householdId: space.id == "personal" ? nil : space.id,
      isPortfolio: space.isPortfolio,
      accountId: selectedWallet?.id
    )
  } else {
    guard selectedWallet == nil else { throw SiriShortcutIntentError.invalidDestination }
    guard let fallback else { throw SiriShortcutIntentError.notConfigured }
    destination = fallback
  }

  // The save endpoint accepts RFC 4122 versions 1–5. An invalid household ID
  // is interpreted there as Personal, so reject it before queueing the payment.
  for id in [destination.householdId, destination.accountId].compactMap({ $0 }) {
    guard let bytes = UUID(uuidString: id)?.uuid,
          (1...5).contains(bytes.6 >> 4), bytes.8 >> 6 == 2 else {
      throw SiriShortcutIntentError.invalidDestination
    }
  }
  return destination
}

@available(iOS 17.0, watchOS 10.0, *)
private func performNotificationTransactionCapture(
  notificationTitle: String?,
  notificationSubtitle: String?,
  notificationMessage: String?,
  sourceAppName: String?,
  destinationSpace: ShortcutDestinationSpace?,
  destinationWallet: ShortcutDestinationWallet?
) async throws -> String {
  guard let notification = NotificationShortcutCapturePayload.makeNotification(
    title: notificationTitle,
    subtitle: notificationSubtitle,
    message: notificationMessage,
    sourceAppName: sourceAppName
  ) else {
    throw SiriShortcutIntentError.invalidInput
  }
  guard let context = SiriShortcutAuthContext.load() else {
    throw SiriShortcutIntentError.notConfigured
  }
  let destination = try resolveShortcutCaptureDestination(
    selectedSpace: destinationSpace,
    selectedWallet: destinationWallet,
    fallback: await loadWalletCaptureDestination(expectedUserId: context.userId),
    catalog: ShortcutDestinationCatalog.load(for: context.userId)
  )

  let idempotencyKey = NotificationShortcutCapturePayload.makeIdempotencyKey(
    userId: context.userId,
    scopeKey: destination.scopeKey,
    title: notificationTitle,
    subtitle: notificationSubtitle,
    message: notificationMessage,
    sourceAppName: sourceAppName
  )
  if !reserveWalletIdempotencySlot(idempotencyKey: idempotencyKey) {
    return WalletCaptureAcknowledgement.duplicate.notificationDialog
  }

  var body: [String: Any] = [
    "captureSource": "ios_notification_shortcut",
    "idempotencyKey": idempotencyKey,
    "clientCreatedAt": ISO8601DateFormatter().string(from: Date()),
    "notification": notification,
  ]
  destination.apply(to: &body)

  var shouldKeepIdempotencySlot = false
  defer {
    if !shouldKeepIdempotencySlot {
      clearWalletIdempotencySlot(idempotencyKey: idempotencyKey)
    }
  }

  do {
    let result = try await NotificationShortcutCaptureDispatcher.submit(
      enqueue: {
        enqueuePendingWalletCapture(body: body, idempotencyKey: idempotencyKey,
          userId: context.userId, merchantName: sourceAppName ?? "Notification",
          amount: 0, endpoint: "classify-notification-capture")
      },
      send: {
        try await submitWalletCaptureRequestBody(body, context: context,
          endpoint: "classify-notification-capture")
      },
      finish: {
        _ = mergePendingWalletCaptureSyncResults(completedIdempotencyKeys: [idempotencyKey],
          updatedRecordsByIdempotencyKey: [:])
      }
    )
    shouldKeepIdempotencySlot = true
    if result == .saved || result == .duplicate {
      await WalletCaptureSessionBridge.shared.notifySiriSave(userId: context.userId)
    }
    return result.notificationDialog
  } catch let error where (error as? SiriShortcutIntentError)?.canQueueCapture ?? true {
    shouldKeepIdempotencySlot = true
    return String(localized: "captureNotificationOffline")
  }
}

@available(iOS 17.0, watchOS 10.0, *)
struct CaptureTransactionNotificationIntent: AppIntent {
  static var title: LocalizedStringResource = "Capture Transaction Notification"
  static var description = IntentDescription(
    "Analyze a banking or payment notification and save a completed transaction in Moneko. Requires the iOS 27 Notification automation trigger."
  )

  @available(*, deprecated, message: "Use supportedModes when available.")
  static var openAppWhenRun: Bool { false }

  @Parameter(
    title: "Destination Space",
    description: "The Moneko space where captured transactions should be saved."
  )
  var destinationSpace: ShortcutDestinationSpace?

  @Parameter(
    title: "Destination Wallet",
    description: "Choose a wallet after selecting its Moneko space."
  )
  var destinationWallet: ShortcutDestinationWallet?

  @Parameter(title: "Notification Title")
  var notificationTitle: String?

  @Parameter(title: "Notification Subtitle")
  var notificationSubtitle: String?

  @Parameter(title: "Notification Message")
  var notificationMessage: String?

  @Parameter(
    title: "Source App Name",
    description: "The bank, card, or payment app selected by the Notification automation."
  )
  var sourceAppName: String?

  func perform() async throws -> some IntentResult & ProvidesDialog {
    do {
      let message = try await performNotificationTransactionCapture(
        notificationTitle: notificationTitle,
        notificationSubtitle: notificationSubtitle,
        notificationMessage: notificationMessage,
        sourceAppName: sourceAppName,
        destinationSpace: destinationSpace,
        destinationWallet: destinationWallet
      )
      return .result(dialog: IntentDialog(stringLiteral: message))
    } catch {
      return .result(
        dialog: IntentDialog(
          stringLiteral: captureFailureDialog(
            for: error, otherwise: String(localized: "captureNotificationFailed"))
        )
      )
    }
  }
}


/// The account a JSON value in the App Group names, if any.
func appGroupValueOwner(_ value: Any?) -> String? {
  guard let data = (value as? String)?.data(using: .utf8),
        let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
  return json["userId"] as? String
}

/// Removes what a deleted account left in the App Group. Values that name
/// another account, or none, stay.
func eraseAppGroupAccountData(userId: String, defaults: UserDefaults) {
  guard !userId.isEmpty else { return }
  for (key, value) in defaults.dictionaryRepresentation()
  where key.hasPrefix("widget_snapshot_") && appGroupValueOwner(value) == userId {
    defaults.removeObject(forKey: key)
  }
  let catalogKey = SiriShortcutKeys.shortcutDestinationCatalog
  if appGroupValueOwner(defaults.object(forKey: catalogKey)) == userId {
    defaults.removeObject(forKey: catalogKey)
  }
  if defaults.string(forKey: SiriShortcutKeys.shortcutDestinationCatalogUserId) == userId {
    defaults.removeObject(forKey: SiriShortcutKeys.shortcutDestinationSpaces)
    defaults.removeObject(forKey: SiriShortcutKeys.shortcutDestinationWallets)
    defaults.removeObject(forKey: SiriShortcutKeys.shortcutDestinationCatalogUserId)
  }
  if defaults.string(forKey: SiriShortcutKeys.walletConfigUserId) == userId {
    for key in [
      SiriShortcutKeys.walletCaptureEnabled,
      SiriShortcutKeys.walletDefaultScopeId,
      SiriShortcutKeys.walletDefaultScopeName,
      SiriShortcutKeys.walletDefaultIsPortfolio,
      SiriShortcutKeys.walletDefaultAccountId,
      SiriShortcutKeys.walletDefaultAccountName,
      SiriShortcutKeys.walletConfigUserId,
    ] {
      defaults.removeObject(forKey: key)
    }
  }
}

private enum SiriShortcutKeys {
  static let appGroupId = "group.moneko.mobile"
  static let supabaseUrl = "siri_supabase_url"
  static let supabaseAnonKey = "siri_supabase_anon_key"
  static let authContextVersion = "siri_auth_context_version"
  static let authContextGeneration = "siri_auth_context_generation"

  static let keychainService = "com.moneko.mobile.siri-shortcut-auth"
  // Shared keychain access group — must match the keychain-access-groups entitlement.
  // $(AppIdentifierPrefix) expands to the Team ID at build time; at runtime use the literal value.
  static let keychainAccessGroup = "GW28HYRJ9H.group.moneko.mobile"
  static let accessTokenAccount = "access_token"
  static let refreshTokenAccount = "refresh_token"
  static let userIdAccount = "user_id"
  static let expiresAtAccount = "expires_at"

  static let idempotencyHash = "siri_last_request_hash"
  static let idempotencyTimestamp = "siri_last_request_at"

  static let walletCaptureEnabled = "wallet_capture_enabled"
  static let walletDefaultScopeId = "wallet_default_scope_id"
  static let walletDefaultScopeName = "wallet_default_scope_name"
  static let walletDefaultIsPortfolio = "wallet_default_is_portfolio"
  static let walletDefaultAccountId = "wallet_default_account_id"
  static let walletDefaultAccountName = "wallet_default_account_name"
  static let walletConfigUserId = "wallet_config_user_id"
  static let walletRecentRequests = "wallet_recent_requests"
  static let walletDebugEntries = "wallet_capture_debug_entries"
  static let walletPendingCaptures = "wallet_pending_captures"
  static let shortcutDestinationCatalog = "shortcut_destination_catalog_v1"
  static let shortcutDestinationCatalogUserId = "shortcut_destination_catalog_user_id"
  static let shortcutDestinationSpaces = "config_households"
  static let shortcutDestinationWallets = "config_wallets"
  static let transactionDefaults = "siri_transaction_defaults"
}

private func makeDiagnosticsTimestamp() -> String {
  let formatter = ISO8601DateFormatter()
  formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
  return formatter.string(from: Date())
}

private func sanitizeDiagnosticsValue(_ value: Any) -> Any {
  switch value {
  case let string as String:
    return string
  case let number as NSNumber:
    return number
  case let bool as Bool:
    return bool
  case let dictionary as [String: Any]:
    return dictionary.mapValues(sanitizeDiagnosticsValue)
  case let array as [Any]:
    return array.map(sanitizeDiagnosticsValue)
  default:
    return String(describing: value)
  }
}

private func truncateDiagnosticsBody(_ value: String, limit: Int = 500) -> String {
  guard value.count > limit else {
    return value
  }
  return "\(value.prefix(limit))…"
}

private func diagnosticsStatusDescription(_ status: OSStatus) -> String {
  if let message = SecCopyErrorMessageString(status, nil) as String? {
    return message
  }
  return "OSStatus(\(status))"
}

private enum SiriShortcutDiagnostics {
  static let maxEntries = 80

  static func record(
    source: String,
    action: String,
    message: String,
    details: [String: Any] = [:]
  ) {

    guard let defaults = UserDefaults(suiteName: SiriShortcutKeys.appGroupId) else {
      return
    }

    let sanitizedDetails = details.mapValues(sanitizeDiagnosticsValue)
    var entry: [String: Any] = [
      "timestamp": makeDiagnosticsTimestamp(),
      "source": source,
      "action": action,
      "message": message,
    ]
    if !sanitizedDetails.isEmpty {
      entry["details"] = sanitizedDetails
    }

    var entries = (defaults.array(forKey: SiriShortcutKeys.walletDebugEntries) as? [[String: Any]]) ?? []
    entries.append(entry)
    if entries.count > maxEntries {
      entries = Array(entries.suffix(maxEntries))
    }
    defaults.set(entries, forKey: SiriShortcutKeys.walletDebugEntries)
  }

  static func clear() {
    guard let defaults = UserDefaults(suiteName: SiriShortcutKeys.appGroupId) else {
      return
    }
    defaults.removeObject(forKey: SiriShortcutKeys.walletDebugEntries)
  }

  static func entries() -> [[String: Any]] {
    guard let defaults = UserDefaults(suiteName: SiriShortcutKeys.appGroupId) else {
      return []
    }
    return (defaults.array(forKey: SiriShortcutKeys.walletDebugEntries) as? [[String: Any]]) ?? []
  }

  static func snapshot() -> [String: Any] {
    let defaults = UserDefaults(suiteName: SiriShortcutKeys.appGroupId)
    let context = SiriShortcutAuthContext.load(logFailure: false)

    let hasSupabaseUrl = ((defaults?.string(forKey: SiriShortcutKeys.supabaseUrl) ?? "").isEmpty == false)
    let hasSupabaseAnon = ((defaults?.string(forKey: SiriShortcutKeys.supabaseAnonKey) ?? "").isEmpty == false)
    let hasAccessToken = ((SharedKeychainStore.shared.read(account: SiriShortcutKeys.accessTokenAccount, logFailure: false) ?? "").isEmpty == false)
    let userId = SharedKeychainStore.shared.read(account: SiriShortcutKeys.userIdAccount, logFailure: false)
    let hasUserId = ((userId ?? "").isEmpty == false)
    let hasCurrentAuthContext = defaults?.integer(forKey: SiriShortcutKeys.authContextVersion) == 2

    return [
      "hasSupabaseConfig": hasSupabaseUrl && hasSupabaseAnon,
      "hasCredentials": hasAccessToken && hasUserId && hasCurrentAuthContext,
      "isReady": hasSupabaseUrl && hasSupabaseAnon && hasAccessToken && hasUserId && hasCurrentAuthContext,
      "walletCaptureEnabled": defaults?.bool(forKey: SiriShortcutKeys.walletCaptureEnabled) ?? false,
      "walletScopeId": defaults?.string(forKey: SiriShortcutKeys.walletDefaultScopeId) ?? "personal",
      "walletScopeName": defaults?.string(forKey: SiriShortcutKeys.walletDefaultScopeName) ?? "Personal",
      "walletIsPortfolio": defaults?.bool(forKey: SiriShortcutKeys.walletDefaultIsPortfolio) ?? false,
      "walletAccountId": defaults?.string(forKey: SiriShortcutKeys.walletDefaultAccountId) ?? "",
      "walletAccountName": defaults?.string(forKey: SiriShortcutKeys.walletDefaultAccountName) ?? "",
      "pendingWalletCaptures": pendingWalletCaptures(loadPendingWalletCaptureRecords(), of: userId).count,
      "expiresAt": context?.expiresAt ?? 0,
      "isAccessTokenExpired": context?.isAccessTokenExpired ?? false,
    ]
  }

  static func report() -> [String: Any] {
    [
      "snapshot": snapshot(),
      "entries": entries(),
    ]
  }
}

private struct SiriShortcutStoredSpace {
  let id: String
  let name: String
  let isPortfolio: Bool

  var isPersonal: Bool {
    id == "personal"
  }
}

private func loadStoredSpaces() -> [SiriShortcutStoredSpace] {
  var spaces = [
    SiriShortcutStoredSpace(id: "personal", name: "Personal", isPortfolio: false)
  ]

  guard let defaults = UserDefaults(suiteName: SiriShortcutKeys.appGroupId),
        let json = defaults.string(forKey: "config_households"),
        let data = json.data(using: .utf8),
        let list = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]] else {
    return spaces
  }

  for item in list {
    let id = (item["id"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
    let name = (item["name"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
    guard !id.isEmpty, !name.isEmpty else {
      continue
    }

    let storedSpace = SiriShortcutStoredSpace(
      id: id,
      name: name,
      isPortfolio: item["isPortfolio"] as? Bool ?? false
    )

    if storedSpace.isPersonal {
      spaces[0] = storedSpace
      continue
    }

    spaces.append(storedSpace)
  }

  return spaces
}

private func normalizeScopeLookupValue(
  _ rawValue: String,
  stripTrailingKeywords: Bool = false
) -> String {
  let folded = rawValue.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: .current)
  let sanitized = String(
    folded.unicodeScalars.map { scalar in
      CharacterSet.alphanumerics.contains(scalar) ? Character(scalar) : " "
    }
  )

  var normalized = sanitized
    .components(separatedBy: .whitespacesAndNewlines)
    .filter { !$0.isEmpty }
    .joined(separator: " ")

  if stripTrailingKeywords {
    for suffix in [" space", " account"] {
      if normalized.hasSuffix(suffix) {
        normalized.removeLast(suffix.count)
        normalized = normalized.trimmingCharacters(in: .whitespacesAndNewlines)
      }
    }
  }

  return normalized
}

@available(iOS 16.0, watchOS 9.0, *)
private func detectSiriInputLanguage(for text: String) -> String {
  let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
  guard !trimmed.isEmpty else {
    return fallbackSiriLanguageCode()
  }

  let recognizer = NLLanguageRecognizer()
  recognizer.processString(trimmed)

  if let dominantLanguage = recognizer.dominantLanguage,
     dominantLanguage != .undetermined {
    return dominantLanguage.rawValue
  }

  return fallbackSiriLanguageCode()
}

private func fallbackSiriLanguageCode() -> String {
  if let preferredLanguage = Locale.preferredLanguages.first {
    let normalizedPreferredLanguage = preferredLanguage
      .split(whereSeparator: { $0 == "-" || $0 == "_" })
      .first
    if let normalizedPreferredLanguage {
      let languageCode = String(normalizedPreferredLanguage).lowercased()
      if languageCode.count == 2 {
        return languageCode
      }
    }
  }

  let localeLanguage = Locale.current.identifier
    .split(whereSeparator: { $0 == "-" || $0 == "_" })
    .first
  if let localeLanguage {
    let languageCode = String(localeLanguage).lowercased()
    if languageCode.count == 2 {
      return languageCode
    }
  }

  return "en"
}

enum WalletCaptureOnlineDispatcher {
  static func submit(
    context: SiriShortcutAuthContext,
    refresh: (Bool) async throws -> SiriShortcutAuthContext,
    save: (SiriShortcutAuthContext) async throws -> WalletCaptureAcknowledgement
  ) async throws -> WalletCaptureAcknowledgement {
    try await withSession(context: context, refresh: refresh, operation: save)
  }

  static func withSession<Value>(
    context: SiriShortcutAuthContext,
    refresh: (Bool) async throws -> SiriShortcutAuthContext,
    operation: (SiriShortcutAuthContext) async throws -> Value
  ) async throws -> Value {
    func validate(_ candidate: SiriShortcutAuthContext) throws -> SiriShortcutAuthContext {
      guard candidate.userId == context.userId,
            !candidate.accessToken.isEmpty,
            !candidate.isAccessTokenExpired else {
        throw SiriShortcutIntentError.missingSession
      }
      return candidate
    }

    let current = context.isAccessTokenExpired ? try await validate(refresh(false)) : context
    do {
      return try await operation(current)
    } catch SiriShortcutIntentError.missingSession {
      // The server can reject a token before its locally recorded expiry.
      let refreshed = try await validate(refresh(true))
      return try await operation(refreshed)
    }
  }
}

@MainActor
private final class WalletCaptureSessionBridge {
  static let shared = WalletCaptureSessionBridge()
  var channel: FlutterMethodChannel?

  func notifySiriSave(userId: String) {
    channel?.invokeMethod("siriTransactionsSaved", arguments: ["userId": userId])
  }

  func currentContext(
    for context: SiriShortcutAuthContext,
    forceRefresh: Bool
  ) async throws -> SiriShortcutAuthContext {
    SiriShortcutDiagnostics.record(
      source: "shortcut",
      action: "wallet-session-request-start",
      message: "Requesting a current access token from Flutter's auth owner.",
      details: ["forceRefresh": forceRefresh, "expiresAt": context.expiresAt]
    )
    return try await withCheckedThrowingContinuation { continuation in
      let request = WalletCaptureSessionRequest(
        context: context,
        forceRefresh: forceRefresh,
        invoke: { arguments, reply in
          guard let channel = self.channel else { return false }
          channel.invokeMethod("getCurrentSessionForWalletCapture", arguments: arguments, result: reply)
          return true
        },
        completion: { continuation.resume(with: $0) }
      )
      request.start()
    }
  }
}

/// All completion and timeout paths run on the platform thread. A cold engine
/// may not have registered Dart's handler yet; retry only that startup condition.
@MainActor
final class WalletCaptureSessionRequest {
  let context: SiriShortcutAuthContext
  let forceRefresh: Bool
  let invoke: ([String: Any], @escaping FlutterResult) -> Bool
  let timeout: TimeInterval
  var completion: ((Result<SiriShortcutAuthContext, Error>) -> Void)?

  init(
    context: SiriShortcutAuthContext,
    forceRefresh: Bool,
    invoke: @escaping ([String: Any], @escaping FlutterResult) -> Bool,
    timeout: TimeInterval = 12,
    completion: @escaping (Result<SiriShortcutAuthContext, Error>) -> Void
  ) {
    self.context = context
    self.forceRefresh = forceRefresh
    self.invoke = invoke
    self.timeout = timeout
    self.completion = completion
  }

  func start() {
    DispatchQueue.main.asyncAfter(deadline: .now() + timeout) {
      self.finish(.failure(SiriShortcutIntentError.networkFailure))
    }
    attempt()
  }

  func attempt() {
    guard completion != nil else { return }
    let invoked = invoke(["userId": context.userId, "forceRefresh": forceRefresh]) { result in
      guard self.completion != nil else { return }
      if let value = result as? NSObject, value == FlutterMethodNotImplemented {
        self.retryAfterStartup()
      } else if let error = result as? FlutterError {
        self.finish(.failure(error.code == "capture_session_unavailable"
          ? SiriShortcutIntentError.missingSession : SiriShortcutIntentError.networkFailure))
      } else if let payload = result as? [String: Any],
                let token = payload["accessToken"] as? String,
                let userId = payload["userId"] as? String,
                let expiresAt = payload["expiresAt"] as? Int {
        // Until the app is opened after an update, the stored address and key are the old build's.
        func currentValue(_ name: String) -> String? {
          (payload[name] as? String).flatMap { $0.isEmpty ? nil : $0 }
        }
        let current = SiriShortcutAuthContext(
          supabaseUrl: currentValue("supabaseUrl") ?? self.context.supabaseUrl,
          supabaseAnonKey: currentValue("supabaseAnonKey") ?? self.context.supabaseAnonKey,
          accessToken: token,
          userId: userId,
          expiresAt: expiresAt
        )
        guard userId == self.context.userId, !token.isEmpty, !current.isAccessTokenExpired else {
          self.finish(.failure(SiriShortcutIntentError.missingSession))
          return
        }
        self.finish(.success(current))
      } else {
        self.finish(.failure(SiriShortcutIntentError.missingSession))
      }
    }
    if !invoked { retryAfterStartup() }
  }

  func retryAfterStartup() {
    guard completion != nil else { return }
    DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { self.attempt() }
  }

  func finish(_ result: Result<SiriShortcutAuthContext, Error>) {
    guard let completion else { return }
    self.completion = nil
    let succeeded: Bool
    switch result {
    case .success: succeeded = true
    case .failure: succeeded = false
    }
    SiriShortcutDiagnostics.record(
      source: "shortcut",
      action: succeeded ? "wallet-session-request-ready" : "wallet-session-request-failed",
      message: succeeded ? "Flutter supplied a current access token." : "A current session was unavailable; capture can be queued."
    )
    completion(result)
  }
}

struct SiriShortcutAuthContext {
  let supabaseUrl: String
  let supabaseAnonKey: String
  let accessToken: String
  let userId: String
  let expiresAt: Int
  var isAccessTokenExpired: Bool {
    guard expiresAt > 0 else { return false }
    let now = Int(Date().timeIntervalSince1970)
    return now >= max(0, expiresAt - 30)
  }

  static func load(logFailure: Bool = true) -> SiriShortcutAuthContext? {
    guard let defaults = UserDefaults(suiteName: SiriShortcutKeys.appGroupId) else {
      if logFailure {
        SiriShortcutDiagnostics.record(
          source: "native",
          action: "auth-load-missing-defaults",
          message: "Unable to open shared app group defaults."
        )
      }
      return nil
    }

    let supabaseUrl = (defaults.string(forKey: SiriShortcutKeys.supabaseUrl) ?? "")
      .trimmingCharacters(in: .whitespacesAndNewlines)
    let supabaseAnonKey = (defaults.string(forKey: SiriShortcutKeys.supabaseAnonKey) ?? "")
      .trimmingCharacters(in: .whitespacesAndNewlines)

    let accessToken = (SharedKeychainStore.shared.read(account: SiriShortcutKeys.accessTokenAccount, logFailure: logFailure) ?? "")
      .trimmingCharacters(in: .whitespacesAndNewlines)
    let userId = (SharedKeychainStore.shared.read(account: SiriShortcutKeys.userIdAccount, logFailure: logFailure) ?? "")
      .trimmingCharacters(in: .whitespacesAndNewlines)
    let expiresAtValue = (SharedKeychainStore.shared.read(account: SiriShortcutKeys.expiresAtAccount, logFailure: false) ?? "")
      .trimmingCharacters(in: .whitespacesAndNewlines)
    let expiresAt = Int(expiresAtValue) ?? 0

    guard defaults.integer(forKey: SiriShortcutKeys.authContextVersion) == 2,
          !supabaseUrl.isEmpty,
          !supabaseAnonKey.isEmpty,
          !accessToken.isEmpty,
          !userId.isEmpty else {
      if logFailure {
        SiriShortcutDiagnostics.record(
          source: "native",
          action: "auth-load-incomplete",
          message: "Shared Siri auth context is incomplete.",
          details: [
            "hasSupabaseUrl": !supabaseUrl.isEmpty,
            "hasSupabaseAnonKey": !supabaseAnonKey.isEmpty,
            "hasAccessToken": !accessToken.isEmpty,
            "hasUserId": !userId.isEmpty,
            "expiresAt": expiresAt,
          ]
        )
      }
      return nil
    }

    return SiriShortcutAuthContext(
      supabaseUrl: supabaseUrl,
      supabaseAnonKey: supabaseAnonKey,
      accessToken: accessToken,
      userId: userId,
      expiresAt: expiresAt
    )
  }

  func persist() {
    guard let defaults = UserDefaults(suiteName: SiriShortcutKeys.appGroupId) else {
      SiriShortcutDiagnostics.record(
        source: "native",
        action: "auth-persist-missing-defaults",
        message: "Unable to persist shared auth context because app group defaults are unavailable."
      )
      return
    }
    defaults.set(supabaseUrl, forKey: SiriShortcutKeys.supabaseUrl)
    defaults.set(supabaseAnonKey, forKey: SiriShortcutKeys.supabaseAnonKey)

    SharedKeychainStore.shared.write(value: accessToken, account: SiriShortcutKeys.accessTokenAccount)
    SharedKeychainStore.shared.delete(account: SiriShortcutKeys.refreshTokenAccount)
    SharedKeychainStore.shared.write(value: userId, account: SiriShortcutKeys.userIdAccount)
    SharedKeychainStore.shared.write(value: String(expiresAt), account: SiriShortcutKeys.expiresAtAccount)

    SiriShortcutDiagnostics.record(
      source: "native",
      action: "auth-persisted",
      message: "Persisted refreshed Siri shortcut credentials.",
      details: [
        "userId": userId,
        "expiresAt": expiresAt,
      ]
    )
  }
}

private final class SharedKeychainStore {
  static let shared = SharedKeychainStore()

  private func baseQuery(account: String) -> [String: Any] {
    [
      kSecClass as String: kSecClassGenericPassword,
      kSecAttrService as String: SiriShortcutKeys.keychainService,
      kSecAttrAccount as String: account,
      kSecAttrAccessGroup as String: SiriShortcutKeys.keychainAccessGroup,
    ]
  }

  func read(account: String, logFailure: Bool = true) -> String? {
    var query = baseQuery(account: account)
    query[kSecReturnData as String] = true
    query[kSecMatchLimit as String] = kSecMatchLimitOne

    var item: CFTypeRef?
    let status = SecItemCopyMatching(query as CFDictionary, &item)
    if status == errSecItemNotFound {
      return nil
    }
    guard status == errSecSuccess,
          let data = item as? Data,
          let value = String(data: data, encoding: .utf8) else {
      if logFailure {
        SiriShortcutDiagnostics.record(
          source: "native",
          action: "keychain-read-failed",
          message: "Failed to read shared keychain item.",
          details: [
            "account": account,
            "status": Int(status),
            "statusMessage": diagnosticsStatusDescription(status),
          ]
        )
      }
      return nil
    }
    return value
  }

  func write(value: String?, account: String) {
    let normalized = value?.trimmingCharacters(in: .whitespacesAndNewlines)
    if normalized == nil || normalized?.isEmpty == true {
      delete(account: account)
      return
    }

    let query = baseQuery(account: account)
    let data = Data((normalized ?? "").utf8)

    let updateStatus = SecItemUpdate(query as CFDictionary, [kSecValueData as String: data] as CFDictionary)
    if updateStatus == errSecSuccess {
      SiriShortcutDiagnostics.record(
        source: "native",
        action: "keychain-write-updated",
        message: "Updated shared keychain item.",
        details: [
          "account": account,
          "length": data.count,
        ]
      )
      return
    }

    var addQuery = query
    addQuery[kSecValueData as String] = data
    addQuery[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
    let addStatus = SecItemAdd(addQuery as CFDictionary, nil)
    if addStatus == errSecSuccess {
      SiriShortcutDiagnostics.record(
        source: "native",
        action: "keychain-write-added",
        message: "Added shared keychain item.",
        details: [
          "account": account,
          "length": data.count,
        ]
      )
      return
    }

    SiriShortcutDiagnostics.record(
      source: "native",
      action: "keychain-write-failed",
      message: "Unable to store shared keychain item.",
      details: [
        "account": account,
        "updateStatus": Int(updateStatus),
        "updateMessage": diagnosticsStatusDescription(updateStatus),
        "addStatus": Int(addStatus),
        "addMessage": diagnosticsStatusDescription(addStatus),
      ]
    )
  }

  func delete(account: String) {
    let query = baseQuery(account: account)
    let status = SecItemDelete(query as CFDictionary)
    if status == errSecSuccess || status == errSecItemNotFound {
      return
    }
    SiriShortcutDiagnostics.record(
      source: "native",
      action: "keychain-delete-failed",
      message: "Unable to delete shared keychain item.",
      details: [
        "account": account,
        "status": Int(status),
        "statusMessage": diagnosticsStatusDescription(status),
      ]
    )
  }

  func clearAll() {
    delete(account: SiriShortcutKeys.accessTokenAccount)
    delete(account: SiriShortcutKeys.refreshTokenAccount)
    delete(account: SiriShortcutKeys.userIdAccount)
    delete(account: SiriShortcutKeys.expiresAtAccount)
  }
}

/// Runs the app's Edge Functions close to the database (`function_region.dart` in the app).
/// Supabase doesn't move a call that names its region when that region fails, so after a sign
/// of trouble calls name none for ten minutes. A failed call is not sent again here: a waiting
/// capture is, with the same key.
@available(iOS 16.0, watchOS 9.0, *)
enum FunctionRegion {
  static let pausedUntilKey = "moneko_function_region_paused_until"

  static func send(
    _ request: URLRequest, session: URLSession = .shared, now: Date = Date()
  ) async throws -> (Data, URLResponse) {
    guard now.timeIntervalSince1970 >= UserDefaults.standard.double(forKey: pausedUntilKey) else {
      return try await session.data(for: request)
    }
    var request = request
    request.setValue("us-east-1", forHTTPHeaderField: "x-region")
    do {
      let (data, response) = try await session.data(for: request)
      // Without this header Supabase answered in place of the function. A rejected
      // sign-in (401) and too many calls (429) say nothing about the region.
      if let http = response as? HTTPURLResponse, http.statusCode >= 400,
         ![401, 429].contains(http.statusCode),
         http.value(forHTTPHeaderField: "x-deno-execution-id") == nil {
        pause(from: now)
      }
      return (data, response)
    } catch let error as URLError where error.code == .timedOut {
      pause(from: now)
      throw error
    }
  }

  private static func pause(from now: Date) {
    UserDefaults.standard.set(now.addingTimeInterval(600).timeIntervalSince1970, forKey: pausedUntilKey)
  }
}

enum WalletCaptureRetryPolicy {
  static func isRetryable(statusCode: Int, responseBody: Data? = nil) -> Bool {
    if statusCode == 409,
       let responseBody,
       let payload = try? JSONSerialization.jsonObject(with: responseBody) as? [String: Any],
       payload["code"] as? String == "REQUEST_IN_PROGRESS" {
      return true
    }
    return [408, 425, 429].contains(statusCode) || (500...599).contains(statusCode)
  }

  static func isConfirmedSuccess(responseBody: Data) -> Bool {
    guard let payload = try? JSONSerialization.jsonObject(with: responseBody) as? [String: Any],
          payload["success"] as? Bool == true else { return false }
    return payload["ignored"] as? Bool == true || payload["duplicate"] as? Bool == true ||
      (payload["data"] as? [String: Any])?["id"] is String
  }
}

enum SiriShortcutIntentError: LocalizedError {
  case notConfigured
  case missingSession
  case spaceUnavailable
  case savedNotAccessible
  case invalidInput
  case invalidCurrency
  case invalidDestination
  case duplicateRequest
  case noExpenseDetected
  case networkFailure
  case retryableFailure(statusCode: Int)
  case offlineSaveFailed
  case saveFailed
  case requestFailed
  case backendError(message: String, code: String?)

  var canQueueCapture: Bool {
    switch self {
    case .networkFailure, .missingSession, .retryableFailure:
      return true
    default:
      return false
    }
  }

  var errorDescription: String? {
    switch self {
    case .notConfigured:
      return "Open Moneko and sign in, then try again."
    case .missingSession:
      return "Open Moneko to refresh your session, then try again."
    case .spaceUnavailable:
      return "You don't have access to that Moneko Space."
    case .savedNotAccessible:
      return "Already saved in the Space before you left, so you can't see it here anymore."
    case .invalidInput:
      return "I could not understand that expense. Try saying amount and description."
    case .invalidDestination:
      return "Choose a Moneko Space and a wallet from that Space, or leave both shortcut fields blank to use your Apple Pay Integration settings."
    case .invalidCurrency:
      return "Currency must be a 3-letter code like USD."
    case .duplicateRequest:
      return "That sounds like a duplicate request. I skipped it to prevent double logging."
    case .noExpenseDetected:
      return "I could not detect an expense from that."
    case .networkFailure:
      return "I could not reach Moneko. Please try again."
    case .retryableFailure:
      return "Moneko is temporarily unavailable. Please try again."
    case .offlineSaveFailed:
      return "Moneko could not save this transaction offline. Please open the app and try again."
    case .saveFailed:
      return "I analyzed the expense, but failed to save it. Please try again."
    case .requestFailed:
      return "I could not complete that request in Moneko. Please try again."
    case .backendError(_, "AI_PROCESSING_OFF"?):
      return String(localized: "aiProcessingOff")
    case let .backendError(message, _):
      return message
    }
  }
}

/// What an automation says when it captured nothing. The payment is over, so it
/// tells what to do in Moneko instead of asking to "try again", and never shows
/// a server or system error. Why it failed is in the capture diagnostics.
func captureFailureDialog(for error: Error, otherwise fallback: String) -> String {
  switch error as? SiriShortcutIntentError {
  case .notConfigured, .backendError(_, "WALLET_CAPTURE_DISABLED"?):
    return String(localized: "captureNotSetUp")
  case .backendError(_, "SUBSCRIPTION_REQUIRED"?):
    return String(localized: "capturePlusRequired")
  case .invalidDestination, .spaceUnavailable:
    return String(localized: "captureDestinationInvalid")
  case .invalidCurrency:
    return String(localized: "captureCurrencyInvalid")
  case .savedNotAccessible:
    return String(localized: "captureSavedNotAccessible")
  case .backendError(_, "AI_PROCESSING_OFF"?):
    return String(localized: "aiProcessingOff")
  default:
    return fallback
  }
}

@available(iOS 16.0, watchOS 9.0, *)
struct LogExpenseWithSiriIntent: AppIntent {
  static var title: LocalizedStringResource = "Log Expense"
  static var description = IntentDescription("Log an expense in Moneko using your voice.")

  @available(*, deprecated, message: "Use supportedModes when available.")
  static var openAppWhenRun: Bool { false }

  @Parameter(title: "Expense", description: "siriLogExpenseDescription", requestValueDialog: "siriLogExpensePrompt")
  var expenseText: String

  @Parameter(title: "Currency")
  var currencyCode: String?

  @Parameter(title: "Scope")
  var scopeName: String?

  func perform() async throws -> some IntentResult & ProvidesDialog {
    let message = try await performSiriTransactionLogging(
      text: expenseText,
      currencyCode: currencyCode,
      scopeName: scopeName,
      typeHint: "expense",
      clarify: { try await $expenseText.requestValue(IntentDialog(stringLiteral: $0)) }
    )
    return .result(dialog: IntentDialog(stringLiteral: message))
  }

}

@available(iOS 16.0, watchOS 9.0, *)
struct MonekoAppShortcutsProvider: AppShortcutsProvider {
  static var appShortcuts: [AppShortcut] {
    AppShortcut(
      intent: LogExpenseWithSiriIntent(),
      phrases: [
        "Log expense with \(.applicationName)",
        "Log transaction with \(.applicationName)",
        "Add expense in \(.applicationName)",
        "Track spending with \(.applicationName)"
      ],
      shortTitle: "Log Expense",
      systemImageName: "mic.fill"
    )
    AppShortcut(
      intent: LogIncomeWithSiriIntent(),
      phrases: [
        "Log income with \(.applicationName)",
        "Add income in \(.applicationName)"
      ],
      shortTitle: "Log Income",
      systemImageName: "arrow.down.circle.fill"
    )
    AppShortcut(
      intent: SetBudgetWithSiriIntent(),
      phrases: [
        "Set budget with \(.applicationName)",
        "Create budget in \(.applicationName)"
      ],
      shortTitle: "Set Budget",
      systemImageName: "target"
    )
    AppShortcut(
      intent: CheckBudgetWithSiriIntent(),
      phrases: [
        "Check budget with \(.applicationName)",
        "Budget status in \(.applicationName)"
      ],
      shortTitle: "Check Budget",
      systemImageName: "chart.bar.xaxis"
    )
    AppShortcut(
      intent: CheckSpendingWithSiriIntent(),
      phrases: [
        "Check spending with \(.applicationName)",
        "What did I spend with \(.applicationName)"
      ],
      shortTitle: "Check Spending",
      systemImageName: "list.bullet.clipboard"
    )
    AppShortcut(
      intent: AnalyzeSpendingWithSiriIntent(),
      phrases: [
        "Analyze spending with \(.applicationName)",
        "Analyze my spending in \(.applicationName)"
      ],
      shortTitle: "Analyze Spending",
      systemImageName: "sparkles"
    )
    AppShortcut(
      intent: CaptureWalletTransactionIntent(),
      phrases: [
        "Capture wallet transaction in \(.applicationName)",
        "Run wallet transaction capture with \(.applicationName)"
      ],
      shortTitle: "capture_wallet_transaction_title",
      systemImageName: "wallet.pass.fill"
    )
  }

  static var shortcutTileColor: ShortcutTileColor {
    .teal
  }
}

/// Apple accepts refresh requests without reporting indexing completion.
struct ShortcutCatalogRefreshState {
  private var lastCatalog: String?
  private var requestedRecovery = false

  mutating func refresh(catalog: String, recover: Bool = false, update: () -> Void) {
    if catalog != lastCatalog {
      lastCatalog = catalog
      requestedRecovery = false
    } else {
      guard recover, !requestedRecovery else { return }
      requestedRecovery = true
    }
    update()
  }

  mutating func reset() { lastCatalog = nil }
}

@main
@objc class AppDelegate: FlutterAppDelegate {
  private var destinationCatalogRefresh = ShortcutCatalogRefreshState()
  private(set) var flutterEngine: FlutterEngine?
  private var aiAnalysisBackgroundBridge: AiAnalysisBackgroundBridge?
  private var pendingCommitmentTransactions: [UInt64: StoreKit.Transaction] = [:]
  override func userNotificationCenter(
    _ center: UNUserNotificationCenter,
    didReceive response: UNNotificationResponse,
    withCompletionHandler completionHandler: @escaping () -> Void
  ) {
    if let raw = response.notification.request.content.userInfo["monekoAiAnalysisURL"] as? String,
      let url = URL(string: raw), url.scheme == "moneko", url.host == "ai-analysis" {
      AppLinks.shared.handleLink(url: url)
      completionHandler()
      return
    }
    super.userNotificationCenter(center, didReceive: response, withCompletionHandler: completionHandler)
  }
  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    // Keep custom timing without automatically instrumenting financial URLs.
    Performance.sharedInstance().isInstrumentationEnabled = false
    // Flutter 3.35 plugins observe UIApplication.didFinishLaunchingNotification.
    // Register before this callback returns; scene connection happens too late
    // for Firebase Messaging to install its APNs registration handlers.
    let engine = FlutterEngine(name: "moneko_flutter_engine")
    guard engine.run() else { return false }
    flutterEngine = engine
    GeneratedPluginRegistrant.register(with: engine)
    setupFlutterChannels(binaryMessenger: engine.binaryMessenger)
    // iOS mutes haptics while the mic session records unless opted in; the
    // hold-to-record start/cancel nudges depend on them.
    try? AVAudioSession.sharedInstance().setAllowHapticsAndSystemSoundsDuringRecording(true)
    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }

  func setupFlutterChannels(binaryMessenger: FlutterBinaryMessenger) {
    aiAnalysisBackgroundBridge = AiAnalysisBackgroundBridge(messenger: binaryMessenger)
    FlutterMethodChannel(name: "moneko/expense_haptics", binaryMessenger: binaryMessenger)
      .setMethodCallHandler { call, result in
        let feedback: UINotificationFeedbackGenerator.FeedbackType
        switch call.method {
        case "success": feedback = .success
        case "warning": feedback = .warning
        default:
          result(FlutterMethodNotImplemented)
          return
        }
        if UIApplication.shared.applicationState == .active {
          UINotificationFeedbackGenerator().notificationOccurred(feedback)
        }
        result(nil)
      }
    let roundedFontChannel = FlutterMethodChannel(
      name: "moneko/rounded_font", binaryMessenger: binaryMessenger
    )
    roundedFontChannel.setMethodCallHandler { call, result in
      guard call.method == "loadRoundedFonts" else {
        result(FlutterMethodNotImplemented)
        return
      }
      result(RoundedSystemFont.payload().mapValues { face in
        var encoded = face
        encoded["data"] = FlutterStandardTypedData(bytes: face["data"] as! Data)
        return encoded
      })
    }
    setupSiriShortcutAuthChannel(binaryMessenger: binaryMessenger)
    setupAppStoreCommitmentChannel(binaryMessenger: binaryMessenger)
  }

  private func setupAppStoreCommitmentChannel(binaryMessenger: FlutterBinaryMessenger) {
    let channel = FlutterMethodChannel(
      name: AppStoreCommitmentChannel.name,
      binaryMessenger: binaryMessenger
    )
    channel.setMethodCallHandler { call, result in
      guard #available(iOS 26.4, *) else {
        result(nil)
        return
      }
      guard let arguments = call.arguments as? [String: Any] else {
        result(FlutterError(code: "invalid_args", message: "Missing arguments", details: nil))
        return
      }

      if call.method == "finish" {
        guard let rawTransactionId = arguments["transactionId"] as? String,
              let transactionId = UInt64(rawTransactionId),
              let transaction = self.pendingCommitmentTransactions[transactionId] else {
          result(FlutterError(code: "transaction_not_found", message: "Pending transaction not found", details: nil))
          return
        }
        Task {
          await transaction.finish()
          await MainActor.run {
            self.pendingCommitmentTransactions.removeValue(forKey: transactionId)
            result(nil)
          }
        }
        return
      }

      guard let productId = arguments["productId"] as? String,
            !productId.isEmpty else {
        result(FlutterError(code: "invalid_args", message: "Missing product ID", details: nil))
        return
      }

      Task {
        do {
          guard let product = try await Product.products(for: [productId]).first else {
            await MainActor.run { result(nil) }
            return
          }
          guard let subscription = product.subscription else {
            await MainActor.run { result(nil) }
            return
          }
          guard let terms = subscription.pricingTerms.first(where: { terms in
            terms.billingPlanType == .monthly
          }) else {
            await MainActor.run { result(nil) }
            return
          }

          switch call.method {
          case "getTerms":
            let totalCommitmentPriceValue = NSDecimalNumber(
              decimal: terms.commitmentInfo.price
            ).doubleValue
            let payload: [String: Any] = [
              "monthlyPrice": terms.billingDisplayPrice,
              "totalCommitmentPrice": terms.commitmentInfo.price.formatted(product.priceFormatStyle),
              "totalCommitmentPriceValue": totalCommitmentPriceValue,
            ]
            await MainActor.run { result(payload) }
          case "purchase":
            var options: Set<Product.PurchaseOption> = [.billingPlanType(.monthly)]
            if let rawToken = arguments["appAccountToken"] as? String,
               let token = UUID(uuidString: rawToken) {
              options.insert(.appAccountToken(token))
            }
            let purchaseResult = try await product.purchase(options: options)
            let status: String
            switch purchaseResult {
            case .success(let verification):
              switch verification {
              case .verified(let transaction):
                status = "success"
                let payload: [String: Any] = [
                  "status": status,
                  "transactionId": String(transaction.id),
                  "signedTransaction": verification.jwsRepresentation,
                ]
                await MainActor.run {
                  self.pendingCommitmentTransactions[transaction.id] = transaction
                  result(payload)
                }
                return
              case .unverified:
                throw NSError(
                  domain: "MonekoStoreKit",
                  code: 1,
                  userInfo: [NSLocalizedDescriptionKey: "The App Store transaction could not be verified."]
                )
              }
            case .pending:
              status = "pending"
            case .userCancelled:
              status = "cancelled"
            @unknown default:
              status = "failed"
            }
            await MainActor.run { result(["status": status]) }
          default:
            await MainActor.run { result(FlutterMethodNotImplemented) }
          }
        } catch {
          await MainActor.run {
            result(FlutterError(
              code: "storekit_commitment_error",
              message: error.localizedDescription,
              details: nil
            ))
          }
        }
      }
    }
  }

  private func setupSiriShortcutAuthChannel(binaryMessenger: FlutterBinaryMessenger) {
    let channel = FlutterMethodChannel(name: SiriShortcutChannel.name, binaryMessenger: binaryMessenger)
    WalletCaptureSessionBridge.shared.channel = channel
    channel.setMethodCallHandler { call, result in
      switch call.method {
      case SiriShortcutChannel.syncAuthContext:
        self.handleSyncAuthContext(call: call, result: result)
      case SiriShortcutChannel.syncTransactionDefaults:
        guard #available(iOS 16.0, *),
              let args = call.arguments as? [String: Any],
              let userId = args["userId"] as? String,
              let defaults = UserDefaults(suiteName: SiriShortcutKeys.appGroupId),
              let snapshot = SiriTransactionDefaults.resolve(args, expectedUserId: userId,
                previous: SiriTransactionDefaults.load(expectedUserId: userId, defaults: defaults)) else {
          result(FlutterError(code: "invalid_args", message: "Invalid Siri transaction defaults", details: nil))
          return
        }
        defaults.set(snapshot.payload, forKey: SiriShortcutKeys.transactionDefaults)
        result(nil)
      case SiriShortcutChannel.getStatus:
        self.handleGetStatus(result: result)
      case SiriShortcutChannel.clearAuthContext:
        self.handleClearAuthContext(result: result)
      case "clearLegacyNativeSession":
        self.destinationCatalogRefresh.reset()
        let defaults = UserDefaults(suiteName: SiriShortcutKeys.appGroupId)
        defaults?.removeObject(forKey: SiriShortcutKeys.authContextVersion)
        defaults?.set(UUID().uuidString, forKey: SiriShortcutKeys.authContextGeneration)
        SharedKeychainStore.shared.delete(account: SiriShortcutKeys.accessTokenAccount)
        SharedKeychainStore.shared.delete(account: SiriShortcutKeys.refreshTokenAccount)
        SharedKeychainStore.shared.delete(account: SiriShortcutKeys.expiresAtAccount)
        result(nil)
      case SiriShortcutChannel.getWalletCaptureDebugReport:
        self.handleGetWalletCaptureDebugReport(result: result)
      case SiriShortcutChannel.clearWalletCaptureDebugReport:
        self.handleClearWalletCaptureDebugReport(result: result)
      case SiriShortcutChannel.appendWalletCaptureDebugEntry:
        self.handleAppendWalletCaptureDebugEntry(call: call, result: result)
      case SiriShortcutChannel.syncPendingWalletCaptures:
        self.handleSyncPendingWalletCaptures(result: result)
      case "eraseAccountData":
        if let userId = call.arguments as? String,
           let defaults = UserDefaults(suiteName: SiriShortcutKeys.appGroupId) {
          eraseAppGroupAccountData(userId: userId, defaults: defaults)
          erasePendingWalletCaptures(userId: userId)
        }
        result(nil)
      case "refreshDestinationCatalog":
        if #available(iOS 16.0, *) {
          guard let args = call.arguments as? [String: Any],
                let owner = args["userId"] as? String,
                SiriShortcutAuthContext.load(logFailure: false)?.userId == owner,
                let catalog = UserDefaults(suiteName: SiriShortcutKeys.appGroupId)?
                  .string(forKey: SiriShortcutKeys.shortcutDestinationCatalog) else {
            result(false)
            return
          }
          self.destinationCatalogRefresh.refresh(catalog: catalog, recover: args["recover"] as? Bool == true) {
            MonekoAppShortcutsProvider.updateAppShortcutParameters()
          }
        }
        result(true)
      case "setWalletCaptureConfig":
        self.handleSetWalletCaptureConfig(call: call, result: result)
      case "getWalletCaptureConfig":
        self.handleGetWalletCaptureConfig(result: result)
      default:
        result(FlutterMethodNotImplemented)
      }
    }
  }

  private func handleSyncAuthContext(call: FlutterMethodCall, result: @escaping FlutterResult) {
    guard let args = call.arguments as? [String: Any],
          let defaults = UserDefaults(suiteName: SiriShortcutKeys.appGroupId) else {
      SiriShortcutDiagnostics.record(
        source: "flutter",
        action: "sync-auth-invalid-args",
        message: "Flutter tried to sync Siri auth context with invalid arguments."
      )
      result(FlutterError(code: "invalid_args", message: "Invalid sync args", details: nil))
      return
    }

    let supabaseUrl = (args["supabaseUrl"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
    let supabaseAnonKey = (args["supabaseAnonKey"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
    if !supabaseUrl.isEmpty {
      defaults.set(supabaseUrl, forKey: SiriShortcutKeys.supabaseUrl)
    }
    if !supabaseAnonKey.isEmpty {
      defaults.set(supabaseAnonKey, forKey: SiriShortcutKeys.supabaseAnonKey)
    }
    let previousUserId = SharedKeychainStore.shared.read(
      account: SiriShortcutKeys.userIdAccount,
      logFailure: false
    ) ?? ""
    let nextUserId = (args["userId"] as? String ?? "")
      .trimmingCharacters(in: .whitespacesAndNewlines)
    if previousUserId != nextUserId {
      defaults.removeObject(forKey: SiriShortcutKeys.authContextVersion)
      defaults.set(UUID().uuidString, forKey: SiriShortcutKeys.authContextGeneration)
      destinationCatalogRefresh.reset()
    }
    if !previousUserId.isEmpty && previousUserId != nextUserId {
      if defaults.dictionary(forKey: SiriShortcutKeys.transactionDefaults)?["userId"] as? String != nextUserId {
        defaults.removeObject(forKey: SiriShortcutKeys.transactionDefaults)
      }
    }
    SharedKeychainStore.shared.write(
      value: args["accessToken"] as? String,
      account: SiriShortcutKeys.accessTokenAccount
    )
    SharedKeychainStore.shared.delete(account: SiriShortcutKeys.refreshTokenAccount)
    SharedKeychainStore.shared.write(
      value: args["userId"] as? String,
      account: SiriShortcutKeys.userIdAccount
    )

    if let expiresAt = args["expiresAt"] as? Int {
      SharedKeychainStore.shared.write(
        value: String(expiresAt),
        account: SiriShortcutKeys.expiresAtAccount
      )
    } else {
      SharedKeychainStore.shared.delete(account: SiriShortcutKeys.expiresAtAccount)
    }

    defaults.set(2, forKey: SiriShortcutKeys.authContextVersion)
    SiriShortcutDiagnostics.record(
      source: "flutter",
      action: "sync-auth-complete",
      message: "Flutter synced Siri shortcut auth context.",
      details: [
        "userId": (args["userId"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines),
        "expiresAt": args["expiresAt"] as? Int ?? 0,
        "snapshot": SiriShortcutDiagnostics.snapshot(),
      ]
    )

    result(nil)
  }

  private func handleGetStatus(result: @escaping FlutterResult) {
    result(SiriShortcutDiagnostics.snapshot())
  }

  private func handleClearAuthContext(result: @escaping FlutterResult) {
    destinationCatalogRefresh.reset()
    let defaults = UserDefaults(suiteName: SiriShortcutKeys.appGroupId)
    defaults?.removeObject(forKey: SiriShortcutKeys.supabaseUrl)
    defaults?.removeObject(forKey: SiriShortcutKeys.supabaseAnonKey)
    defaults?.removeObject(forKey: SiriShortcutKeys.authContextVersion)
    defaults?.set(UUID().uuidString, forKey: SiriShortcutKeys.authContextGeneration)
    defaults?.removeObject(forKey: SiriShortcutKeys.transactionDefaults)
    SharedKeychainStore.shared.clearAll()
    SiriShortcutDiagnostics.record(
      source: "flutter",
      action: "clear-auth-context",
      message: "Flutter cleared shared Siri shortcut auth context."
    )
    result(nil)
  }

  private func handleGetWalletCaptureDebugReport(result: @escaping FlutterResult) {
    result(SiriShortcutDiagnostics.report())
  }

  private func handleClearWalletCaptureDebugReport(result: @escaping FlutterResult) {
    SiriShortcutDiagnostics.clear()
    SiriShortcutDiagnostics.record(
      source: "flutter",
      action: "debug-log-cleared",
      message: "Wallet capture debug log was cleared from Flutter."
    )
    result(nil)
  }

  private func handleAppendWalletCaptureDebugEntry(call: FlutterMethodCall, result: @escaping FlutterResult) {
    guard let args = call.arguments as? [String: Any] else {
      result(FlutterError(code: "invalid_args", message: "Invalid wallet debug entry args", details: nil))
      return
    }

    let source = (args["source"] as? String ?? "flutter").trimmingCharacters(in: .whitespacesAndNewlines)
    let action = (args["action"] as? String ?? "unknown").trimmingCharacters(in: .whitespacesAndNewlines)
    let message = (args["message"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
    let details = args["details"] as? [String: Any] ?? [:]

    SiriShortcutDiagnostics.record(
      source: source.isEmpty ? "flutter" : source,
      action: action.isEmpty ? "unknown" : action,
      message: message,
      details: details
    )
    result(nil)
  }

  private func handleSyncPendingWalletCaptures(result: @escaping FlutterResult) {
    guard #available(iOS 16.0, *) else {
      result([
        "attempted": 0,
        "synced": 0,
        "remaining": 0,
      ])
      return
    }

    Task {
      let syncResult = await syncPendingWalletCaptures()
      DispatchQueue.main.async {
        result(syncResult)
      }
    }
  }

  private func handleSetWalletCaptureConfig(call: FlutterMethodCall, result: @escaping FlutterResult) {
    guard let args = call.arguments as? [String: Any],
          let defaults = UserDefaults(suiteName: SiriShortcutKeys.appGroupId) else {
      result(FlutterError(code: "invalid_args", message: "Invalid wallet config args", details: nil))
      return
    }

    if let enabled = args["enabled"] as? Bool {
      defaults.set(enabled, forKey: SiriShortcutKeys.walletCaptureEnabled)
    }
    if let scopeId = args["scopeId"] as? String {
      defaults.set(scopeId, forKey: SiriShortcutKeys.walletDefaultScopeId)
    }
    if let scopeName = args["scopeName"] as? String {
      defaults.set(scopeName, forKey: SiriShortcutKeys.walletDefaultScopeName)
    }
    if let isPortfolio = args["isPortfolio"] as? Bool {
      defaults.set(isPortfolio, forKey: SiriShortcutKeys.walletDefaultIsPortfolio)
    }
    if let accountId = args["accountId"] as? String {
      if accountId.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
        defaults.removeObject(forKey: SiriShortcutKeys.walletDefaultAccountId)
      } else {
        defaults.set(accountId, forKey: SiriShortcutKeys.walletDefaultAccountId)
      }
    }
    if let accountName = args["accountName"] as? String {
      if accountName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
        defaults.removeObject(forKey: SiriShortcutKeys.walletDefaultAccountName)
      } else {
        defaults.set(accountName, forKey: SiriShortcutKeys.walletDefaultAccountName)
      }
    }
    if let userId = args["userId"] as? String {
      let normalizedUserId = userId.trimmingCharacters(in: .whitespacesAndNewlines)
      if normalizedUserId.isEmpty {
        defaults.removeObject(forKey: SiriShortcutKeys.walletConfigUserId)
      } else {
        defaults.set(normalizedUserId, forKey: SiriShortcutKeys.walletConfigUserId)
      }
    }

    SiriShortcutDiagnostics.record(
      source: "flutter",
      action: "wallet-config-updated",
      message: "Flutter updated wallet capture configuration.",
      details: [
        "enabled": defaults.bool(forKey: SiriShortcutKeys.walletCaptureEnabled),
        "scopeId": defaults.string(forKey: SiriShortcutKeys.walletDefaultScopeId) ?? "personal",
        "scopeName": defaults.string(forKey: SiriShortcutKeys.walletDefaultScopeName) ?? "Personal",
        "isPortfolio": defaults.bool(forKey: SiriShortcutKeys.walletDefaultIsPortfolio),
        "accountId": defaults.string(forKey: SiriShortcutKeys.walletDefaultAccountId) ?? "",
        "accountName": defaults.string(forKey: SiriShortcutKeys.walletDefaultAccountName) ?? "",
        "ownerUserId": defaults.string(forKey: SiriShortcutKeys.walletConfigUserId) ?? "",
      ]
    )

    result(nil)
  }

  private func handleGetWalletCaptureConfig(result: @escaping FlutterResult) {
    let disabledConfig: [String: Any] = [
      "enabled": false,
      "scopeId": "personal",
      "scopeName": "Personal",
      "isPortfolio": false,
      "accountId": "",
      "accountName": "",
    ]

    guard let defaults = UserDefaults(suiteName: SiriShortcutKeys.appGroupId) else {
      result(disabledConfig)
      return
    }

    guard let userId = SiriShortcutAuthContext.load(logFailure: false)?.userId,
          walletCaptureConfigOwnerMatches(defaults: defaults, expectedUserId: userId) else {
      result(disabledConfig)
      return
    }

    let config: [String: Any] = [
      "enabled": defaults.bool(forKey: SiriShortcutKeys.walletCaptureEnabled),
      "scopeId": defaults.string(forKey: SiriShortcutKeys.walletDefaultScopeId) ?? "personal",
      "scopeName": defaults.string(forKey: SiriShortcutKeys.walletDefaultScopeName) ?? "Personal",
      "isPortfolio": defaults.bool(forKey: SiriShortcutKeys.walletDefaultIsPortfolio),
      "accountId": defaults.string(forKey: SiriShortcutKeys.walletDefaultAccountId) ?? "",
      "accountName": defaults.string(forKey: SiriShortcutKeys.walletDefaultAccountName) ?? "",
    ]
    result(config)
  }
}
