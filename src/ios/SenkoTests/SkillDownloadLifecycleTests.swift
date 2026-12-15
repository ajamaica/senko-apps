import XCTest
@testable import Senko
@MainActor final class SkillDownloadLifecycleTests: XCTestCase {
 private func skill(_ id: String = "s") -> Skill {
  Skill(id: id, name: "Skill", description: "", version: "1", importSource: .file, isEnabled: true, installedAt: .distantPast, updatedAt: .distantPast, body: "body")
 }
 func testNewRequestRevokesPreviousWithoutAffectingOtherSkills() {
  let lifecycle = SkillDownloadLifecycle(), first = skill()
  let a = lifecycle.begin(first), other = lifecycle.begin(skill("other")), b = lifecycle.begin(first)
  XCTAssertFalse(lifecycle.isCurrent(a)); XCTAssertTrue(lifecycle.isCurrent(b)); XCTAssertTrue(lifecycle.isCurrent(other))
  lifecycle.finish(a); XCTAssertTrue(lifecycle.isCurrent(b))
 }
 func testDeletionAndRecreationCannotReviveRequest() {
  let lifecycle = SkillDownloadLifecycle(), value = skill(), request = lifecycle.begin(skill())
  lifecycle.reconcile([]); lifecycle.reconcile([value]); XCTAssertFalse(lifecycle.isCurrent(request))
 }
 func testSourceBodyAndVersionChangesRevokeButToggleAndUsageDoNot() {
  for change in 0..<5 {
   let lifecycle = SkillDownloadLifecycle(); var value = skill(); let request = lifecycle.begin(value)
   switch change {
   case 0: value.importSource = .url("https://github.com/o/r/tree/main")
   case 1: value.body = "changed"
   case 2: value.updatedAt = Date(timeIntervalSince1970: 1)
   case 3: value.isEnabled = false
   default: value.useCount = 42
   }
   lifecycle.reconcile([value]); XCTAssertEqual(lifecycle.isCurrent(request), change >= 3)
  }
 }
 func testFinishAndDatabaseCloseInvalidateOwnership() {
  let lifecycle = SkillDownloadLifecycle(), a = lifecycle.begin(skill()), b = lifecycle.begin(skill("b"))
  lifecycle.finish(a); XCTAssertFalse(lifecycle.isCurrent(a)); XCTAssertTrue(lifecycle.isCurrent(b))
  lifecycle.invalidateAll(); XCTAssertFalse(lifecycle.isCurrent(b))
 }
}
