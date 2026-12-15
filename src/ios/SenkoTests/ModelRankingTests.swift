import Foundation
import XCTest

@testable import Senko

final class ModelRankingTests: XCTestCase {
  private func release(_ day: Int, cost: Double? = nil, context: Int? = nil)
    -> ModelsDevAPI.ReleaseEntry
  {
    .init(
      date: Date(timeIntervalSince1970: Double(day) * 86400), day: day, outputCost: cost,
      context: context)
  }
  private func resolver(
    full: [String: ModelsDevAPI.ReleaseEntry] = [:], tail: [String: ModelsDevAPI.ReleaseEntry] = [:]
  ) -> ModelReleaseIndex {
    ModelReleaseIndex(index: .init(byFullId: full, byTail: tail))
  }
  private func entry(_ id: String, name: String? = nil, context: Int? = nil, uuid: String? = nil)
    -> ModelEntry
  {
    ModelEntry(
      uuid: uuid ?? id, providerInstanceId: "p",
      model: LLMModel(id: id, displayName: name ?? id, provider: "Test", contextWindow: context))
  }

  func testFullNamespacedMatchWinsOverBareAndFamilyMatches() {
    let value = resolver(
      full: ["vendor/family-model": release(30)],
      tail: ["family-model": release(20), "family": release(10)])
    XCTAssertEqual(
      value.rank(modelId: "vendor/family-model", displayName: "Shown", contextWindow: nil)
        .releaseDay, 30)
    XCTAssertEqual(
      value.rank(modelId: "other/family-model", displayName: "Shown", contextWindow: nil)
        .releaseDay, 20)
    XCTAssertEqual(
      value.rank(modelId: "other/family-child", displayName: "Shown", contextWindow: nil)
        .releaseDay, 10)
  }

  func testDecorationsRegionsAndVendorDotsPreserveVersionNumbers() {
    let value = resolver(tail: [
      "gpt-5.6": release(1), "model": release(2), "123.model": release(3),
    ])
    for id in [
      " \nUS.vendor/gpt-5.6:free@default\t", "eu.vendor/gpt-5.6@default:free",
      "global.vendor.gpt-5.6", "apac.vendor/gpt-5.6",
    ] {
      XCTAssertEqual(value.rank(modelId: id, displayName: "", contextWindow: nil).releaseDay, 1, id)
    }
    XCTAssertEqual(
      value.rank(modelId: "équipe.model", displayName: "", contextWindow: nil).releaseDay, 2)
    XCTAssertEqual(
      value.rank(modelId: "123.model", displayName: "", contextWindow: nil).releaseDay, 3)
    XCTAssertNil(value.rank(modelId: ".model", displayName: "", contextWindow: nil).releaseDay)
  }

  func testSnapshotDateRemovalPrecedesSuccessivelyShorterFamilies() {
    let value = resolver(tail: [
      "family-model-20260101": release(4), "family-model": release(3), "family": release(2),
    ])
    XCTAssertEqual(
      value.rank(modelId: "family-model-20260101", displayName: "", contextWindow: nil).releaseDay,
      4)
    XCTAssertEqual(
      value.rank(modelId: "family-model-20260201", displayName: "", contextWindow: nil).releaseDay,
      3)
    XCTAssertEqual(
      value.rank(modelId: "family-model-extra-20260201", displayName: "", contextWindow: nil)
        .releaseDay, 3)
    XCTAssertEqual(
      value.rank(modelId: "family--unknown---extra", displayName: "", contextWindow: nil)
        .releaseDay, 2)
  }

  func testUnknownModelsNeverBorrowNearbyFamilyRelease() {
    let value = resolver(tail: ["claude-opus-5": release(100), "model-2": release(200)])
    for id in ["us.anthropic.claude-opus-4-5-20251101-v1:0", "model-3", "", "///"] {
      let rank = value.rank(modelId: id, displayName: "Local", contextWindow: 42)
      XCTAssertNil(rank.releaseDay, id)
      XCTAssertEqual(rank.outputCostPerMTok, 0)
      XCTAssertEqual(rank.contextWindow, 42)
      XCTAssertEqual(rank.displayName, "Local")
    }
  }

  func testExplicitContextIncludingZeroAndNegativeWinsOverCatalog() {
    let value = resolver(full: ["m": release(1, cost: 2.5, context: 100)])
    for explicit in [nil, 0, -1, 200] as [Int?] {
      let rank = value.rank(modelId: "m", displayName: "Shown", contextWindow: explicit)
      XCTAssertEqual(rank.contextWindow, explicit ?? 100)
      XCTAssertEqual(rank.outputCostPerMTok, 2.5)
    }
    XCTAssertEqual(
      ModelReleaseIndex(index: nil).rank(modelId: "m", displayName: "", contextWindow: nil)
        .contextWindow, 0)
  }

  func testSortPriorityAndBaseMetadataIgnoreUserDisplayOverrides() {
    let index = ModelsDevAPI.ReleaseIndex(
      byFullId: [
        "old": release(1, cost: 100), "new": release(2),
        "cost": release(1, cost: 200), "context": release(1, cost: 100, context: 1000),
      ], byTail: [:])
    var renamed = entry("old", name: "ZZZ")
    renamed.overrides = ModelOverrides(displayName: "AAA", contextWindow: 9000)
    let values = [entry("unknown"), renamed, entry("context"), entry("new"), entry("cost")]
    XCTAssertEqual(
      ModelReleaseIndex.sorted(values, loadIndex: { index }).map(\.baseModel.id),
      ["new", "cost", "context", "old", "unknown"])
  }

  func testEqualNamesUseIdAndIdenticalKeysKeepInputOrder() {
    let values = [
      entry("b", name: "Same", uuid: "b1"), entry("a", name: "same", uuid: "a1"),
      entry("a", name: "same", uuid: "a2"), entry("z", name: "Earlier"),
    ]
    XCTAssertEqual(
      ModelReleaseIndex.sorted(values, loadIndex: { nil }).map(\.uuid), ["z", "a1", "a2", "b1"])
  }

  func testEmptyAndSingletonListsSkipCatalogAndLongListsReadItOnce() {
    var reads = 0
    func load() -> ModelsDevAPI.ReleaseIndex? {
      reads += 1
      return nil
    }
    XCTAssertTrue(ModelReleaseIndex.sorted([], loadIndex: load).isEmpty)
    XCTAssertEqual(ModelReleaseIndex.sorted([entry("a")], loadIndex: load), [entry("a")])
    XCTAssertEqual(reads, 0)
    let values = (0..<256).map { entry(String(format: "%03d", ($0 * 97) % 256)) }
    XCTAssertEqual(
      ModelReleaseIndex.sorted(values, loadIndex: load).map(\.baseModel.id),
      values.map(\.baseModel.id).sorted())
    XCTAssertEqual(reads, 1)
  }

  func testRefreshChangesNextSortWithoutMixingTheCurrentSort() {
    let first = ModelsDevAPI.ReleaseIndex(
      byFullId: ["a": release(1), "b": release(2)], byTail: [:])
    let second = ModelsDevAPI.ReleaseIndex(
      byFullId: ["a": release(3), "b": release(2)], byTail: [:])
    var live = first
    var reads = 0
    let load = { () -> ModelsDevAPI.ReleaseIndex? in
      reads += 1
      let snapshot = live
      live = second
      return snapshot
    }
    let values = [entry("a"), entry("b")]
    XCTAssertEqual(
      ModelReleaseIndex.sorted(values, loadIndex: load).map(\.baseModel.id), ["b", "a"])
    XCTAssertEqual(
      ModelReleaseIndex.sorted(values, loadIndex: load).map(\.baseModel.id), ["a", "b"])
    XCTAssertEqual(reads, 2)
  }

  func testReleaseDateCompatibilityIncludesCalendarRollover() {
    XCTAssertEqual(ModelReleaseIndex.parseReleaseDate("1970-01")?.day, 0)
    XCTAssertEqual(ModelReleaseIndex.parseReleaseDate("1969-12-31")?.day, -1)
    XCTAssertEqual(
      ModelReleaseIndex.parseReleaseDate("2024-02-29")?.day,
      ModelReleaseIndex.parseReleaseDate("2024-03-01")!.day - 1)
    // Existing catalog parsing accepts Calendar's rollover; this batch does not change it.
    XCTAssertEqual(
      ModelReleaseIndex.parseReleaseDate("2025-02-31")?.day,
      ModelReleaseIndex.parseReleaseDate("2025-03-03")?.day)
    for date in ["unknown", "2026", "2026-00", "2026-13", "2026-02-32", "26-02-01"] {
      XCTAssertNil(ModelReleaseIndex.parseReleaseDate(date), date)
    }
  }
}
