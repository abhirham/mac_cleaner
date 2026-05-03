import XCTest
@testable import MacCleaner

final class CleanupModelsTests: XCTestCase {
    private let day: TimeInterval = 24 * 60 * 60

    func testAgeThresholdAndRootMatching() {
        let root = URL(filePath: "/Users/example/Library/Caches")
        let rule = CleanupRule(
            displayName: "Stale User Caches",
            pathRoots: [root],
            matcher: .pathContains(["com.example"]),
            category: .junk,
            risk: .safe,
            defaultSelection: true,
            minimumAge: 7 * day,
            cleanupAction: .permanentDelete,
            reason: "Regenerated cache data older than one week."
        )

        let referenceDate = Date(timeIntervalSince1970: 10 * day)
        let staleDate = referenceDate.addingTimeInterval(-8 * day)
        let exactThresholdDate = referenceDate.addingTimeInterval(-7 * day)
        let recentDate = referenceDate.addingTimeInterval(-6 * day)
        let cacheURL = root.appending(path: "com.example/cache.db")
        let rootPrefixSibling = URL(filePath: "/Users/example/Library/Caches-old/com.example/cache.db")

        XCTAssertTrue(rule.matches(cacheURL, modifiedAt: staleDate, referenceDate: referenceDate))
        XCTAssertTrue(rule.matches(cacheURL, modifiedAt: exactThresholdDate, referenceDate: referenceDate))
        XCTAssertFalse(rule.matches(URL(filePath: "/Users/example/Documents/cache.db"), modifiedAt: staleDate, referenceDate: referenceDate))
        XCTAssertFalse(rule.matches(rootPrefixSibling, modifiedAt: staleDate, referenceDate: referenceDate))
        XCTAssertFalse(rule.matches(cacheURL, modifiedAt: recentDate, referenceDate: referenceDate))
        XCTAssertFalse(rule.matches(cacheURL, modifiedAt: nil, referenceDate: referenceDate))
    }

    func testMatchersAreCaseInsensitiveForExtensionNamePathAndCompounds() {
        let installer = URL(filePath: "/Users/example/Downloads/Old Installer.DMG")
        let cacheLog = URL(filePath: "/Users/example/Library/Caches/COM.EXAMPLE/Trace.LOG")

        XCTAssertTrue(CleanupMatcher.fileExtensions(["dmg", "pkg"]).matches(installer))
        XCTAssertTrue(CleanupMatcher.nameContains(["installer"]).matches(installer))
        XCTAssertTrue(CleanupMatcher.pathContains(["downloads"]).matches(installer))

        let compound = CleanupMatcher.compound([
            .pathContains(["library/caches"]),
            .fileExtensions(["log"])
        ])

        XCTAssertTrue(compound.matches(cacheLog))
        XCTAssertFalse(compound.matches(installer))
    }

    func testRuleRootMatchingAllowsExactRootWithoutMatchingPrefixSiblings() {
        let root = URL(filePath: "/Users/example/Library/Logs")
        let rule = CleanupRule(
            displayName: "Logs",
            pathRoots: [root],
            matcher: .any,
            category: .junk,
            risk: .safe,
            defaultSelection: true,
            cleanupAction: .permanentDelete,
            reason: "Old logs are regenerated."
        )

        XCTAssertTrue(rule.matches(root, modifiedAt: nil))
        XCTAssertTrue(rule.matches(root.appending(path: "com.example/app.log"), modifiedAt: nil))
        XCTAssertFalse(rule.matches(URL(filePath: "/Users/example/Library/LogsArchive/app.log"), modifiedAt: nil))
    }

    func testCleanupActionSafetyFlags() {
        let command = ToolCommand(
            executablePath: "/opt/homebrew/bin/brew",
            arguments: ["cleanup", "--dry-run"],
            displayName: "Homebrew Cleanup"
        )

        XCTAssertTrue(CleanupAction.permanentDelete.isDestructive)
        XCTAssertFalse(CleanupAction.moveToTrash.isDestructive)
        XCTAssertFalse(CleanupAction.toolCommand(command).isDestructive)
        XCTAssertFalse(CleanupAction.informational.isDestructive)

        XCTAssertEqual(CleanupAction.permanentDelete.displayName, "Permanent Delete")
        XCTAssertEqual(CleanupAction.moveToTrash.displayName, "Move to Trash")
        XCTAssertEqual(CleanupAction.toolCommand(command).displayName, "Homebrew Cleanup")
        XCTAssertEqual(CleanupAction.informational.displayName, "Informational")
    }

    func testCleanupRuleSafetyDefaultsForJunkAndReviewRows() {
        let junkRule = CleanupRule(
            displayName: "Stale Cache",
            pathRoots: [URL(filePath: "/Users/example/Library/Caches")],
            category: .junk,
            risk: .safe,
            defaultSelection: true,
            cleanupAction: .permanentDelete,
            reason: "Regenerated cache."
        )
        let reviewRule = CleanupRule(
            displayName: "Old Installer",
            pathRoots: [URL(filePath: "/Users/example/Downloads")],
            matcher: .fileExtensions(["dmg"]),
            category: .unusedReview,
            risk: .review,
            defaultSelection: false,
            cleanupAction: .moveToTrash,
            reason: "User-downloaded installer."
        )
        let snapshotRule = CleanupRule(
            displayName: "Time Machine Snapshots",
            pathRoots: [URL(filePath: "/")],
            category: .unusedReview,
            risk: .informational,
            defaultSelection: false,
            cleanupAction: .informational,
            reason: "macOS manages local snapshots."
        )

        XCTAssertEqual(junkRule.category, .junk)
        XCTAssertTrue(junkRule.defaultSelection)
        XCTAssertEqual(junkRule.cleanupAction, .permanentDelete)

        XCTAssertEqual(reviewRule.category, .unusedReview)
        XCTAssertFalse(reviewRule.defaultSelection)
        XCTAssertEqual(reviewRule.cleanupAction, .moveToTrash)
        XCTAssertFalse(reviewRule.cleanupAction.isDestructive)

        XCTAssertEqual(snapshotRule.risk, .informational)
        XCTAssertFalse(snapshotRule.defaultSelection)
        XCTAssertEqual(snapshotRule.cleanupAction, .informational)
    }

    func testScanResultTotalsUseAllocatedSizeAndSelection() {
        let selected = ScanItem(
            displayName: "Cache",
            path: URL(filePath: "/tmp/cache"),
            byteSize: 10,
            allocatedSize: 12,
            reason: "Regenerated cache.",
            category: .junk,
            isSelected: true,
            risk: .safe,
            cleanupAction: .permanentDelete
        )
        let review = ScanItem(
            displayName: "Installer",
            path: URL(filePath: "/tmp/app.dmg"),
            byteSize: 30,
            allocatedSize: 32,
            reason: "Old installer.",
            category: .unusedReview,
            isSelected: false,
            risk: .review,
            cleanupAction: .moveToTrash
        )

        let result = ScanResult(items: [selected, review])

        XCTAssertEqual(result.totalReclaimable, 44)
        XCTAssertEqual(result.selectedReclaimable, 12)
        XCTAssertEqual(result.items(in: .junk), [selected])
        XCTAssertEqual(result.totalReclaimable(in: .unusedReview), 32)
    }

    func testCleanResultSeparatesOutcomes() {
        let itemID = UUID()
        let result = CleanResult(
            startedAt: .now,
            itemResults: [
                CleanItemResult(itemID: itemID, displayName: "Cache", path: URL(filePath: "/tmp/cache"), status: .removed, reclaimedBytes: 20),
                CleanItemResult(itemID: itemID, displayName: "Installer", path: URL(filePath: "/tmp/app.dmg"), status: .trashed, reclaimedBytes: 40),
                CleanItemResult(itemID: itemID, displayName: "Recent", path: URL(filePath: "/tmp/recent"), status: .skipped, reclaimedBytes: 50),
                CleanItemResult(itemID: itemID, displayName: "Denied", path: URL(filePath: "/tmp/denied"), status: .failed, reclaimedBytes: 0)
            ]
        )

        XCTAssertEqual(result.removedCount, 1)
        XCTAssertEqual(result.trashedCount, 1)
        XCTAssertEqual(result.skippedCount, 1)
        XCTAssertEqual(result.failedCount, 1)
        XCTAssertEqual(result.reclaimedBytes, 60)
    }
}
