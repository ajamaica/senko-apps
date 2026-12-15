import XCTest

@testable import Senko

@MainActor
final class BackupOrderPreservationTests: XCTestCase {
    func testRestoreRebuildsInstanceOrderFromTheBackup() {
        FrozenBackupOrderContracts.verify("testRestoreRebuildsInstanceOrderFromTheBackup", testCase: self)
    }

    func testLocalOnlyInstancesFollowTheBackupsOrder() {
        FrozenBackupOrderContracts.verify("testLocalOnlyInstancesFollowTheBackupsOrder", testCase: self)
    }

    func testRestoreRebuildsGroupOrderFromTheBackup() {
        FrozenBackupOrderContracts.verify("testRestoreRebuildsGroupOrderFromTheBackup", testCase: self)
    }

    func testEmptyBackupLeavesLocalOrderUntouched() {
        FrozenBackupOrderContracts.verify("testEmptyBackupLeavesLocalOrderUntouched", testCase: self)
    }

    func testRestoringOwnBackupIsOrderNeutral() {
        FrozenBackupOrderContracts.verify("testRestoringOwnBackupIsOrderNeutral", testCase: self)
    }

    func testFrozenBackupOrderContracts() {
        FrozenBackupOrderContracts.verify(nil, testCase: self)
    }
}
