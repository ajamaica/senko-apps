import Foundation
import XCTest

@testable import Senko

@MainActor
final class ProviderModelRefreshLifecycleTests: XCTestCase {
  private enum Failure: Error { case offline }
  @MainActor private final class Harness {
    let lifecycle = ProviderModelRefreshLifecycle(managedInstanceID: "managed")
    var instances: [ProviderInstance] { didSet { lifecycle.reconcileInstances(instances) } }
    var custom = Set<String>()
    var calls: [ProviderInstance] = []
    var completions: [Int: CheckedContinuation<ProviderModelLoader.FetchResult, Error>] = [:]
    var applied: [(String, [LLMModel], String)] = []
    var messages: [(ProviderModelRefreshLifecycle.LogLevel, String)] = []
    var onFetch: (() -> Void)?
    init(_ instances: [ProviderInstance]) { self.instances = instances }
    func run(_ instance: ProviderInstance, reason: ProviderModelRefreshLifecycle.Reason = .manual)
      async throws -> ProviderModelLoader.FetchResult?
    {
      try await lifecycle.refresh(
        instance, reason: reason,
        currentInstance: { self.instances.first { $0.id == instance.id } },
        hasCustomModels: { self.custom.contains(instance.id) },
        fetch: { input in
          let index = self.calls.count
          self.calls.append(input)
          return try await withCheckedThrowingContinuation { continuation in
            self.completions[index] = continuation
            self.onFetch?()
          }
        },
        apply: { self.applied.append((instance.id, $0, $1)) },
        log: { self.messages.append(($0, $1)) })
    }
    func finish(_ index: Int, id: String = "reply") {
      completions.removeValue(forKey: index)!.resume(
        returning: .init(
          models: [LLMModel(id: id, displayName: id, provider: "Test")], source: "fixture",
          warnings: ["fallback warning"]))
    }
    func fail(_ index: Int) {
      completions.removeValue(forKey: index)!.resume(throwing: Failure.offline)
    }
  }
  private func instance(_ id: String = "p", type: ProviderType = .openAI) -> ProviderInstance {
    ProviderInstance(
      id: id, label: id, providerType: type, credentialType: .apiKey,
      createdAt: Date(timeIntervalSince1970: 10), customBaseURL: "https://old.test")
  }
  private func launch(
    _ harness: Harness, _ input: ProviderInstance,
    reason: ProviderModelRefreshLifecycle.Reason = .manual
  ) async -> Task<ProviderModelLoader.FetchResult?, Error> {
    let started = expectation(description: "fetch started")
    harness.onFetch = { started.fulfill() }
    let task = Task { try await harness.run(input, reason: reason) }
    await fulfillment(of: [started], timeout: 2)
    harness.onFetch = nil
    return task
  }

  func testRemovedProviderCannotPublishAndReaddingSameValueCannotReviveRequest() async throws {
    let input = instance()
    let h = Harness([instance()])
    let task = await launch(h, input)
    h.instances = []
    h.instances = [input]
    h.finish(0)
    let result = try await task.value
    XCTAssertNil(result)
    XCTAssertTrue(h.applied.isEmpty)
  }

  func testEndpointChangesAwayAndBackInvalidateOldRequest() async throws {
    let input = instance()
    let h = Harness([instance()])
    let task = await launch(h, input)
    h.instances[0].customBaseURL = "https://new.test"
    h.instances[0].customBaseURL = input.customBaseURL
    h.finish(0)
    let result = try await task.value
    XCTAssertNil(result)
    XCTAssertTrue(h.applied.isEmpty)
  }

  func testUserEditsAndDisplayOnlyProviderChangesSurviveValidRefresh() async throws {
    let input = instance()
    let h = Harness([instance()])
    let task = await launch(h, input)
    h.instances[0].label = "Renamed"
    h.instances[0].imageEndpointResolved = .imagesGenerations
    h.instances[0].imageEndpointMode = .chatCompletions
    h.instances[0].azureMode = true  // Model loader currently does not consume this setting.
    h.custom.insert(input.id)
    h.finish(0)
    let result = try await task.value
    XCTAssertNotNil(result)
    XCTAssertEqual(h.applied.count, 1)
    XCTAssertEqual(h.applied.first?.2, "refreshModels(manual)")
    XCTAssertEqual(h.messages.filter { $0.0 == .warning }.count, 1)
  }

  func testTrimEquivalentTransportSettingsDoNotDiscardReply() async throws {
    var input = instance()
    input.customUserAgent = "Agent"
    let h = Harness([input])
    let task = await launch(h, input)
    h.instances[0].customBaseURL = " \nhttps://old.test\t"
    h.instances[0].customUserAgent = " Agent \n"
    h.finish(0)
    let result = try await task.value
    XCTAssertNotNil(result)
    XCTAssertEqual(h.applied.count, 1)
  }

  func testNewerRequestWinsWhenCompletionsArriveInReverseOrder() async throws {
    let input = instance()
    let h = Harness([instance()])
    let old = await launch(h, input)
    let newer = await launch(h, input)
    h.finish(1, id: "new")
    _ = try await newer.value
    h.finish(0, id: "old")
    let stale = try await old.value
    XCTAssertNil(stale)
    XCTAssertEqual(h.applied.flatMap { $0.1.map(\.id) }, ["new"])
  }

  func testOldRequestCompletionDoesNotClearNewerOwnership() async throws {
    let input = instance()
    let h = Harness([instance()])
    let old = await launch(h, input)
    let newer = await launch(h, input)
    h.finish(0, id: "old")
    _ = try await old.value
    h.finish(1, id: "new")
    _ = try await newer.value
    XCTAssertEqual(h.applied.flatMap { $0.1.map(\.id) }, ["new"])
  }

  func testNewerFailureDoesNotAllowOlderResponseToOverwriteCatalog() async throws {
    let input = instance()
    let h = Harness([instance()])
    let old = await launch(h, input)
    let newer = await launch(h, input)
    h.fail(1)
    do {
      _ = try await newer.value
      XCTFail("Expected fetch failure")
    } catch Failure.offline {}
    h.finish(0)
    let stale = try await old.value
    XCTAssertNil(stale)
    XCTAssertTrue(h.applied.isEmpty)
    let retry = await launch(h, input)
    h.finish(2)
    _ = try await retry.value
    XCTAssertEqual(h.applied.count, 1)
  }

  func testStaleFailureAndCancellationDoNotPublishOrReportCurrentFailure() async throws {
    let input = instance()
    let h = Harness([instance()])
    let old = await launch(h, input)
    let newer = await launch(h, input)
    h.fail(0)
    let stale = try await old.value
    XCTAssertNil(stale)
    newer.cancel()
    h.finish(1)
    let cancelled = try await newer.value
    XCTAssertNil(cancelled)
    XCTAssertTrue(h.applied.isEmpty)
    XCTAssertTrue(h.messages.filter { $0.0 == .error }.isEmpty)
  }

  func testIndependentProvidersAndDailyWarningPolicy() async throws {
    let a = instance("a")
    let b = instance("b")
    let h = Harness([instance("a"), instance("b")])
    let first = await launch(h, a)
    let second = await launch(h, b, reason: .daily)
    h.instances.removeAll { $0.id == "a" }
    h.finish(0)
    _ = try await first.value
    h.finish(1)
    _ = try await second.value
    XCTAssertEqual(h.applied.map { $0.0 }, ["b"])
    XCTAssertEqual(h.applied.first?.2, "autoRefreshModels(daily)")
    XCTAssertTrue(h.messages.filter { $0.0 == .warning }.isEmpty)
  }

  func testManagedManualAndDailyCustomSkipBeforeFetching() async throws {
    let managed = instance("managed")
    let input = instance()
    let h = Harness([instance("managed"), instance()])
    h.custom.insert(input.id)
    let manual = try await h.run(managed)
    let daily = try await h.run(input, reason: .daily)
    XCTAssertNil(manual)
    XCTAssertNil(daily)
    XCTAssertTrue(h.calls.isEmpty)
    // Managed daily refresh retains the historical daily policy.
    let task = await launch(h, managed, reason: .daily)
    h.finish(0)
    _ = try await task.value
    XCTAssertEqual(h.applied.count, 1)
  }

  func testStaleScheduledInputSkipsAndCurrentRequestStillRuns() async throws {
    let input = instance()
    let h = Harness([instance()])
    h.instances[0].customBaseURL = "https://new.test"
    let stale = try await h.run(input)
    XCTAssertNil(stale)
    XCTAssertTrue(h.calls.isEmpty)
    let task = await launch(h, h.instances[0])
    h.finish(0)
    _ = try await task.value
    XCTAssertEqual(h.applied.count, 1)
  }

  func testFetchConfigurationChangesRejectPendingResponses() async throws {
    let input = instance()
    var suffix = input
    suffix.appendV1Suffix = false
    var agent = input
    agent.customUserAgent = "new agent"
    let mode = ProviderInstance(
      id: input.id, label: input.label, providerType: input.providerType,
      credentialType: .oauth, createdAt: input.createdAt, customBaseURL: input.customBaseURL)
    let reincarnated = ProviderInstance(
      id: input.id, label: input.label,
      providerType: input.providerType, credentialType: input.credentialType,
      createdAt: input.createdAt.addingTimeInterval(1), customBaseURL: input.customBaseURL)
    for changed in [suffix, agent, mode, instance(type: .gemini), reincarnated] {
      let h = Harness([input])
      let task = await launch(h, input)
      h.instances = [changed]
      h.finish(0)
      let result = try await task.value
      XCTAssertNil(result)
      XCTAssertTrue(h.applied.isEmpty)

    }
  }

  func testAlreadyCancelledRequestDoesNotFetchOrSupersedeActiveRequest() async throws {
    let input = instance()
    let h = Harness([instance()])
    let active = await launch(h, input)
    let cancelled = Task {
      withUnsafeCurrentTask { $0?.cancel() }
      return try await h.run(input)
    }
    let result = try await cancelled.value
    XCTAssertNil(result)
    XCTAssertEqual(h.calls.count, 1)
    h.finish(0)
    _ = try await active.value
    XCTAssertEqual(h.applied.count, 1)
  }

  func testDailyClaimUsesCalendarDayAndStampsBeforeWork() throws {
    let suite = "senko-refresh-tests-\(UUID())"
    let prefs = try XCTUnwrap(UserDefaults(suiteName: suite))
    defer { prefs.removePersistentDomain(forName: suite) }
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(secondsFromGMT: 0)!
    let now = Date(timeIntervalSince1970: 86400 * 100 + 60)
    let input = instance()
    for previous: Any? in [
      nil, "wrong-type", now.addingTimeInterval(-86400), now.addingTimeInterval(86400),
    ] {
      prefs.removePersistentDomain(forName: suite)
      if let previous { prefs.set(previous, forKey: "lastModelsRefreshDate") }
      XCTAssertEqual(
        ProviderModelRefreshLifecycle.dailyInstances(
          [input], preferences: prefs, now: now, calendar: calendar, log: { _, _ in }
        ).map(\.id), [input.id])
      XCTAssertEqual(prefs.object(forKey: "lastModelsRefreshDate") as? Date, now)
      XCTAssertTrue(
        ProviderModelRefreshLifecycle.dailyInstances(
          [input], preferences: prefs, now: now, calendar: calendar, log: { _, _ in }
        ).isEmpty)
    }
    prefs.set(now.addingTimeInterval(30), forKey: "lastModelsRefreshDate")
    XCTAssertTrue(
      ProviderModelRefreshLifecycle.dailyInstances(
        [input], preferences: prefs, now: now, calendar: calendar, log: { _, _ in }
      ).isEmpty)
  }

  func testNoEnabledProvidersDoNotClaimDailyButMigrationClaimsEvenEmpty() throws {
    let suite = "senko-refresh-tests-\(UUID())"
    let prefs = try XCTUnwrap(UserDefaults(suiteName: suite))
    defer { prefs.removePersistentDomain(forName: suite) }
    var disabled = instance()
    disabled.isEnabled = false
    XCTAssertTrue(
      ProviderModelRefreshLifecycle.dailyInstances([disabled], preferences: prefs, log: { _, _ in })
        .isEmpty)
    XCTAssertNil(prefs.object(forKey: "lastModelsRefreshDate"))
    XCTAssertTrue(
      ProviderModelRefreshLifecycle.migrationInstances(
        [], preferences: prefs, isThirdParty: { _ in true }, log: { _, _ in }
      ).isEmpty)
    XCTAssertTrue(prefs.bool(forKey: "voiceModalityMigration.v1.done"))
    XCTAssertTrue(
      ProviderModelRefreshLifecycle.migrationInstances(
        [instance()], preferences: prefs, isThirdParty: { _ in true }, log: { _, _ in }
      ).isEmpty)
  }

  func testMigrationFiltersBeforeHostClassificationAndPreservesInstanceOrder() throws {
    let suite = "senko-refresh-tests-\(UUID())"
    let prefs = try XCTUnwrap(UserDefaults(suiteName: suite))
    defer { prefs.removePersistentDomain(forName: suite) }
    var disabled = instance("disabled")
    disabled.isEnabled = false
    var checked: [String] = []
    let input = [
      instance("a"), instance("gemini", type: .gemini), disabled,
      instance("official"), instance("responses", type: .openAIResponses),
    ]
    let result = ProviderModelRefreshLifecycle.migrationInstances(
      input, preferences: prefs,
      isThirdParty: {
        XCTAssertTrue(prefs.bool(forKey: "voiceModalityMigration.v1.done"))
        checked.append($0.id)
        return $0.id != "official"
      }, log: { _, _ in })
    XCTAssertEqual(checked, ["a", "official", "responses"])
    XCTAssertEqual(result.map(\.id), ["a", "responses"])
  }
}
