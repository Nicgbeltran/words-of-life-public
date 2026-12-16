import CloudKit
import XCTest

/// SyncPriority: every CloudKit operation configuration made in the process
/// asks for non-discretionary network behaviour (0), so macOS doesn't hold
/// background sync back while the Mac is busy (2026-12-01).
final class SyncPriorityTests: XCTestCase {
    override class func setUp() {
        super.setUp()
        XCTAssertTrue(SyncPriority.install(), "CloudKit's discretionaryNetworkBehavior setter wasn't found")
    }

    private func behavior(_ configuration: CKOperation.Configuration) -> UInt? {
        (configuration.value(forKey: "discretionaryNetworkBehavior") as? NSNumber)?.uintValue
    }

    func testANewConfigurationIsNonDiscretionary() {
        XCTAssertEqual(SyncPriority.currentBehavior(), 0)
        XCTAssertEqual(behavior(CKOperation.Configuration()), 0)
    }

    func testAskingForDiscretionaryStillGivesNonDiscretionary() {
        let configuration = CKOperation.Configuration()
        for asked in [1, 2] {
            configuration.setValue(asked, forKey: "discretionaryNetworkBehavior")
            XCTAssertEqual(behavior(configuration), 0)
        }
    }

    func testAnOperationsResolvedConfigurationDropsTheDiscretionaryTag() {
        let configuration = CKOperation.Configuration()
        configuration.qualityOfService = .utility
        let operation = CKFetchRecordZoneChangesOperation()
        operation.configuration = configuration
        XCTAssertFalse(operation.configuration.debugDescription.contains("discretionary="),
                       operation.configuration.debugDescription)
    }

    func testInstallingTwiceIsHarmlessAndOtherClassesKeepTheirInit() {
        XCTAssertTrue(SyncPriority.install())
        XCTAssertEqual(behavior(CKOperation.Configuration()), 0)
        XCTAssertEqual(NSMutableArray().count, 0)
        XCTAssertFalse(NSObject().description.isEmpty)
    }
}
