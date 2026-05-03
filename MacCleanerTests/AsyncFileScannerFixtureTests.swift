import XCTest
@testable import MacCleaner

final class AsyncFileScannerFixtureTests: XCTestCase {
    private let day: TimeInterval = 24 * 60 * 60
    private let referenceDate = Date(timeIntervalSince1970: 1_700_000_000)

    func testScannerGroupsNestedMatchesUsesAllocatedSizesAndDoesNotFollowSymlinks() async throws {
        let fixture = try ScannerFixture(testCase: self)
        let cacheRoot = try fixture.directory("Library/Caches/com.example")
        let staleRootFile = try fixture.file(
            "Library/Caches/com.example/Root.CACHE",
            byteCount: 17,
            modifiedAt: referenceDate.addingTimeInterval(-10 * day)
        )
        let staleNestedFile = try fixture.file(
            "Library/Caches/com.example/Nested/trace.tmp",
            byteCount: 31,
            modifiedAt: referenceDate.addingTimeInterval(-9 * day)
        )
        let recentFile = try fixture.file(
            "Library/Caches/com.example/recent.tmp",
            byteCount: 43,
            modifiedAt: referenceDate.addingTimeInterval(-2 * day)
        )
        let externalFile = try fixture.file(
            "OutsideScan/should-not-be-counted.tmp",
            under: .root,
            byteCount: 59,
            modifiedAt: referenceDate.addingTimeInterval(-20 * day)
        )
        try fixture.symlink(
            "Library/Caches/com.example/LinkedOutsideScan",
            pointingTo: externalFile.deletingLastPathComponent()
        )

        let rule = CleanupRule(
            displayName: "Stale Test Cache",
            pathRoots: [cacheRoot],
            matcher: .fileExtensions(["cache", "tmp"]),
            category: .junk,
            risk: .safe,
            defaultSelection: true,
            minimumAge: 7 * day,
            cleanupAction: .permanentDelete,
            reason: "Regenerated fixture cache data older than one week."
        )

        let result = await AsyncFileScanner.scan(
            roots: [cacheRoot],
            rules: [rule],
            referenceDate: referenceDate,
            activeApplicationBundleIDs: []
        )

        XCTAssertTrue(result.permissionErrors.isEmpty)
        XCTAssertEqual(result.items.count, 1)

        let item = try XCTUnwrap(result.items.first)
        let expectedAllocatedSize = try fixture.allocatedSize(of: staleRootFile) + fixture.allocatedSize(of: staleNestedFile)
        XCTAssertEqual(item.displayName, "Stale Test Cache")
        XCTAssertEqual(item.byteSize, 48)
        XCTAssertEqual(item.allocatedSize, expectedAllocatedSize)
        XCTAssertEqual(result.totalReclaimable, item.allocatedSize)
        XCTAssertEqual(result.selectedReclaimable, item.allocatedSize)
        XCTAssertEqual(item.category, .junk)
        XCTAssertEqual(item.risk, .safe)
        XCTAssertTrue(item.isSelected)
        XCTAssertEqual(item.cleanupAction, .permanentDelete)

        let includedPaths = fixture.includedPathStrings(for: item)
        XCTAssertEqual(includedPaths, [
            staleRootFile.standardizedFileURL.path,
            staleNestedFile.standardizedFileURL.path
        ])
        XCTAssertFalse(includedPaths.contains(recentFile.standardizedFileURL.path))
        XCTAssertFalse(includedPaths.contains(externalFile.standardizedFileURL.path))
        XCTAssertGreaterThanOrEqual(result.scannedPathCount, 4)
    }

    func testScannerPublishesProgressItemsBeforeCompletion() async throws {
        let fixture = try ScannerFixture(testCase: self)
        let cacheRoot = try fixture.directory(".npm/_cacache")
        let staleCacheFile = try fixture.file(
            ".npm/_cacache/content-v2/sha512/aa/cache.bin",
            byteCount: 11,
            modifiedAt: referenceDate.addingTimeInterval(-30 * day)
        )
        let rules = ScanRuleCatalog.defaultRules(
            homeDirectory: fixture.homeDirectory,
            temporaryDirectory: fixture.temporaryDirectory,
            referenceDate: referenceDate
        )
        let recorder = ScanProgressRecorder()

        let result = await AsyncFileScanner.scan(
            roots: [cacheRoot],
            rules: rules,
            referenceDate: referenceDate,
            activeApplicationBundleIDs: [],
            progress: { progress in
                await recorder.record(progress)
            }
        )
        let snapshots = await recorder.snapshots

        XCTAssertTrue(fixture.containsItem(in: result, including: staleCacheFile))
        XCTAssertTrue(snapshots.contains { snapshot in
            snapshot.items.contains { item in
                item.includedPaths.contains { $0.url.standardizedFileURL == staleCacheFile.standardizedFileURL }
            }
        })
    }

    func testFastClaimedSafeRootsStillApplyAgeThresholds() async throws {
        let fixture = try ScannerFixture(testCase: self)
        let oldGradleFile = try fixture.file(
            ".gradle/caches/modules-2/files-2.1/example/old.bin",
            byteCount: 17,
            modifiedAt: referenceDate.addingTimeInterval(-30 * day)
        )
        let recentGradleFile = try fixture.file(
            ".gradle/caches/modules-2/files-2.1/example/recent.bin",
            byteCount: 19,
            modifiedAt: referenceDate.addingTimeInterval(-2 * day)
        )
        let rules = ScanRuleCatalog.defaultRules(
            homeDirectory: fixture.homeDirectory,
            temporaryDirectory: fixture.temporaryDirectory,
            referenceDate: referenceDate
        )

        let result = await AsyncFileScanner.scan(
            roots: [fixture.homeDirectory.appending(path: ".gradle/caches", directoryHint: .isDirectory)],
            rules: rules,
            referenceDate: referenceDate,
            activeApplicationBundleIDs: []
        )

        XCTAssertTrue(fixture.containsItem(in: result, including: oldGradleFile))
        XCTAssertFalse(fixture.containsItem(in: result, including: recentGradleFile))
    }

    func testDefaultCatalogScansOldDownloadsAsUnselectedReviewItems() async throws {
        let fixture = try ScannerFixture(testCase: self)
        let oldInstaller = try fixture.file(
            "Downloads/Example Installer.DMG",
            byteCount: 23,
            modifiedAt: referenceDate.addingTimeInterval(-45 * day)
        )
        let recentArchive = try fixture.file(
            "Downloads/Recent Archive.ZIP",
            byteCount: 29,
            modifiedAt: referenceDate.addingTimeInterval(-3 * day)
        )
        let rules = ScanRuleCatalog.defaultRules(
            homeDirectory: fixture.homeDirectory,
            temporaryDirectory: fixture.temporaryDirectory,
            referenceDate: referenceDate
        )

        let result = await AsyncFileScanner.scan(
            roots: [fixture.homeDirectory.appending(path: "Downloads", directoryHint: .isDirectory)],
            rules: rules,
            referenceDate: referenceDate,
            activeApplicationBundleIDs: []
        )

        let item = try XCTUnwrap(fixture.item(in: result, including: oldInstaller))
        XCTAssertEqual(item.category, .unusedReview)
        XCTAssertEqual(item.risk, .review)
        XCTAssertFalse(item.isSelected)
        XCTAssertEqual(item.cleanupAction, .moveToTrash)
        XCTAssertFalse(fixture.containsItem(in: result, including: recentArchive))
    }

    func testDefaultCatalogShowsTrashAsSyntheticWithoutTraversingIt() async throws {
        let fixture = try ScannerFixture(testCase: self)
        let trashedDocument = try fixture.file(
            ".Trash/Important.pdf",
            byteCount: 41,
            modifiedAt: referenceDate.addingTimeInterval(-45 * day)
        )
        let rules = ScanRuleCatalog.defaultRules(
            homeDirectory: fixture.homeDirectory,
            temporaryDirectory: fixture.temporaryDirectory,
            referenceDate: referenceDate
        )
        let trashRoot = fixture.homeDirectory.appending(path: ".Trash", directoryHint: .isDirectory)

        let result = await AsyncFileScanner.scan(
            roots: [trashRoot],
            rules: rules,
            referenceDate: referenceDate,
            activeApplicationBundleIDs: []
        )

        let trashItem = try XCTUnwrap(result.items.first { $0.displayName == "Trash" })
        XCTAssertEqual(trashItem.path.standardizedFileURL, trashRoot.standardizedFileURL)
        XCTAssertEqual(trashItem.allocatedSize, 0)
        XCTAssertTrue(trashItem.includedPaths.isEmpty)
        XCTAssertFalse(trashItem.isSelected)
        XCTAssertFalse(fixture.containsItem(in: result, including: trashedDocument))
        XCTAssertEqual(result.scannedPathCount, 0)
    }

    func testDefaultCatalogSkipsActiveChromeCacheButIncludesItWhenClosed() async throws {
        let fixture = try ScannerFixture(testCase: self)
        let chromeCacheFile = try fixture.file(
            "Library/Caches/Google/Chrome/Default/Cache/Cache_Data/f_000001",
            byteCount: 37,
            modifiedAt: referenceDate.addingTimeInterval(-14 * day)
        )
        let rules = ScanRuleCatalog.defaultRules(
            homeDirectory: fixture.homeDirectory,
            temporaryDirectory: fixture.temporaryDirectory,
            referenceDate: referenceDate
        )
        let scanRoot = fixture.homeDirectory.appending(path: "Library/Caches", directoryHint: .isDirectory)

        let closedResult = await AsyncFileScanner.scan(
            roots: [scanRoot],
            rules: rules,
            referenceDate: referenceDate,
            activeApplicationBundleIDs: []
        )

        let closedItem = try XCTUnwrap(fixture.item(in: closedResult, including: chromeCacheFile))
        XCTAssertEqual(closedItem.category, .junk)
        XCTAssertEqual(closedItem.cleanupAction, .permanentDelete)
        XCTAssertTrue(closedItem.isSelected)

        let activeResult = await AsyncFileScanner.scan(
            roots: [scanRoot],
            rules: rules,
            referenceDate: referenceDate,
            activeApplicationBundleIDs: ["com.google.Chrome"]
        )

        XCTAssertFalse(fixture.containsItem(in: activeResult, including: chromeCacheFile))
        XCTAssertTrue(activeResult.skippedPaths.contains { skippedPath in
            skippedPath.url.standardizedFileURL.path.contains("/Google/Chrome")
                && (
                    skippedPath.reason.localizedCaseInsensitiveContains("running")
                        || skippedPath.reason.localizedCaseInsensitiveContains("active")
                )
        })
    }

    func testDefaultCatalogPrunesApplicationSupportFoldersThatCannotContainCleanupTargets() async throws {
        let fixture = try ScannerFixture(testCase: self)
        let requiredSupportFile = try fixture.file(
            "Library/Application Support/Required App Data/Nested/config.db",
            byteCount: 41,
            modifiedAt: referenceDate.addingTimeInterval(-120 * day)
        )
        let appleSupportFile = try fixture.file(
            "Library/Application Support/com.apple.TCC/required.db",
            byteCount: 43,
            modifiedAt: referenceDate.addingTimeInterval(-120 * day)
        )
        let rules = ScanRuleCatalog.defaultRules(
            homeDirectory: fixture.homeDirectory,
            temporaryDirectory: fixture.temporaryDirectory,
            referenceDate: referenceDate
        )

        let result = await AsyncFileScanner.scan(
            roots: [fixture.homeDirectory.appending(path: "Library/Application Support", directoryHint: .isDirectory)],
            rules: rules,
            referenceDate: referenceDate,
            activeApplicationBundleIDs: []
        )

        XCTAssertFalse(fixture.containsItem(in: result, including: requiredSupportFile))
        XCTAssertFalse(fixture.containsItem(in: result, including: appleSupportFile))
        XCTAssertEqual(result.scannedPathCount, 1)
    }

    func testApplicationSupportPruningKeepsSpecificReviewRootsAndAbsentBundleIDFolders() async throws {
        let fixture = try ScannerFixture(testCase: self)
        let backupFile = try fixture.file(
            "Library/Application Support/MobileSync/Backup/Device-1/Manifest.db",
            byteCount: 47,
            modifiedAt: referenceDate.addingTimeInterval(-45 * day)
        )
        let mobileSyncSidecar = try fixture.file(
            "Library/Application Support/MobileSync/Metadata/required.db",
            byteCount: 53,
            modifiedAt: referenceDate.addingTimeInterval(-120 * day)
        )
        let leftoverFile = try fixture.file(
            "Library/Application Support/com.example.removed/state.db",
            byteCount: 59,
            modifiedAt: referenceDate.addingTimeInterval(-120 * day)
        )
        let rules = ScanRuleCatalog.defaultRules(
            homeDirectory: fixture.homeDirectory,
            temporaryDirectory: fixture.temporaryDirectory,
            referenceDate: referenceDate
        )

        let result = await AsyncFileScanner.scan(
            roots: [fixture.homeDirectory.appending(path: "Library/Application Support", directoryHint: .isDirectory)],
            rules: rules,
            referenceDate: referenceDate,
            activeApplicationBundleIDs: []
        )

        XCTAssertTrue(fixture.containsItem(in: result, including: backupFile))
        XCTAssertTrue(fixture.containsItem(in: result, including: leftoverFile))
        XCTAssertFalse(fixture.containsItem(in: result, including: mobileSyncSidecar))
    }

    func testDefaultCatalogPrunesAppleSystemCachesButKeepsTargetedAndThirdPartyCaches() async throws {
        let fixture = try ScannerFixture(testCase: self)
        let appleSystemCache = try fixture.file(
            "Library/Caches/com.apple.CloudKit/cache.db",
            byteCount: 61,
            modifiedAt: referenceDate.addingTimeInterval(-30 * day)
        )
        let safariCache = try fixture.file(
            "Library/Caches/com.apple.Safari/Cache.db",
            byteCount: 67,
            modifiedAt: referenceDate.addingTimeInterval(-30 * day)
        )
        let thirdPartyCache = try fixture.file(
            "Library/Caches/com.example.app/cache.db",
            byteCount: 71,
            modifiedAt: referenceDate.addingTimeInterval(-30 * day)
        )
        let rules = ScanRuleCatalog.defaultRules(
            homeDirectory: fixture.homeDirectory,
            temporaryDirectory: fixture.temporaryDirectory,
            referenceDate: referenceDate
        )

        let result = await AsyncFileScanner.scan(
            roots: [fixture.homeDirectory.appending(path: "Library/Caches", directoryHint: .isDirectory)],
            rules: rules,
            referenceDate: referenceDate,
            activeApplicationBundleIDs: []
        )

        XCTAssertFalse(fixture.containsItem(in: result, including: appleSystemCache))
        XCTAssertTrue(fixture.containsItem(in: result, including: safariCache))
        XCTAssertTrue(fixture.containsItem(in: result, including: thirdPartyCache))
    }

    func testSystemManagedTemporaryContainersAreNotFullDiskAccessIssues() {
        let serviceTemporaryItems = URL(filePath: "/private/var/folders/zr/example/T/com.apple.AMSUIPaymentViewService/TemporaryItems")
        let directTemporaryItems = URL(filePath: "/private/var/folders/zr/example/T/TemporaryItems")
        let deniedLibrary = URL(filePath: "/Users/example/Library/Mail")

        XCTAssertTrue(ScannerTraversalIssueClassifier.isSystemManagedTemporaryContainer(serviceTemporaryItems))
        XCTAssertTrue(ScannerTraversalIssueClassifier.isSystemManagedTemporaryContainer(directTemporaryItems))
        XCTAssertFalse(ScannerTraversalIssueClassifier.isSystemManagedTemporaryContainer(deniedLibrary))
        XCTAssertFalse(ScannerTraversalIssueClassifier.systemManagedTemporaryContainerReason.localizedCaseInsensitiveContains("Full Disk Access"))
    }
}

private actor ScanProgressRecorder {
    private(set) var snapshots: [ScanProgress] = []

    func record(_ progress: ScanProgress) {
        snapshots.append(progress)
    }
}
