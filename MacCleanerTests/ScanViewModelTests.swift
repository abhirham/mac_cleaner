import XCTest
@testable import MacCleaner

@MainActor
final class ScanViewModelTests: XCTestCase {
    private let referenceDate = Date(timeIntervalSince1970: 1_700_000_000)
    private let homeDirectory = URL(filePath: "/Users/example", directoryHint: .isDirectory)

    func testScanPublishesLiveProgressPermissionErrorsAndFinalResult() async throws {
        let gate = ScanCompletionGate()
        let permissionIssue = PermissionIssue(
            url: homeDirectory.appending(path: "Library/Mail", directoryHint: .isDirectory),
            message: "Operation not permitted"
        )
        let skippedPath = SkippedPath(
            url: homeDirectory.appending(path: "Library/Caches/Google/Chrome", directoryHint: .isDirectory),
            reason: "Chrome cache skipped because Chrome is running."
        )
        let finalItem = scanItem(
            displayName: "Stale User Caches",
            path: homeDirectory.appending(path: "Library/Caches", directoryHint: .isDirectory),
            byteSize: 10,
            allocatedSize: 16,
            action: .permanentDelete,
            includedPaths: [
                CleanupPath(url: homeDirectory.appending(path: "Library/Caches/example.cache"), byteSize: 10, allocatedSize: 16)
            ]
        )
        let finalResult = ScanResult(
            scannedAt: referenceDate,
            items: [finalItem],
            skippedPaths: [skippedPath],
            permissionErrors: [permissionIssue],
            scannedPathCount: 42
        )
        let scanner = ScanRunner { _, _, _, _, progress in
            await progress?(ScanProgress(
                scannedPathCount: 7,
                currentPath: permissionIssue.url,
                skippedPaths: [skippedPath],
                permissionErrors: [permissionIssue]
            ))
            await gate.wait()
            return finalResult
        }
        let viewModel = makeViewModel(scanner: scanner)

        let task = try XCTUnwrap(viewModel.scan())
        let didPublishProgress = await eventually { viewModel.scanResult.scannedPathCount == 7 }
        XCTAssertTrue(didPublishProgress)
        XCTAssertEqual(viewModel.runState, .scanning)
        XCTAssertEqual(viewModel.scanResult.permissionErrors, [permissionIssue])
        XCTAssertEqual(viewModel.scanResult.skippedPaths, [skippedPath])
        XCTAssertTrue(viewModel.statusText.localizedCaseInsensitiveContains("permission issue"))

        await gate.release()
        await task.value

        XCTAssertEqual(viewModel.runState, .scanCompleted)
        XCTAssertEqual(viewModel.progress, 1)
        XCTAssertEqual(viewModel.scanResult, finalResult)
        XCTAssertEqual(viewModel.selectedItemID, finalItem.id)
        XCTAssertEqual(viewModel.statusText, "Scan completed with 1 permission issue")
    }

    func testCancelPreventsLateScannerResultFromReplacingCancelledState() async throws {
        let gate = ScanCompletionGate()
        let testReferenceDate = referenceDate
        let lateItem = scanItem(
            displayName: "Late Cache",
            path: homeDirectory.appending(path: "Library/Caches/Late", directoryHint: .isDirectory),
            byteSize: 40,
            allocatedSize: 64,
            action: .permanentDelete
        )
        let scanner = ScanRunner { _, _, _, _, progress in
            await progress?(ScanProgress(scannedPathCount: 3, currentPath: lateItem.path, items: [lateItem]))
            await gate.wait()
            return ScanResult(scannedAt: testReferenceDate, items: [lateItem], scannedPathCount: 10)
        }
        let viewModel = makeViewModel(scanner: scanner)

        let task = try XCTUnwrap(viewModel.scan())
        let didPublishProgress = await eventually { viewModel.scanResult.scannedPathCount == 3 }
        XCTAssertTrue(didPublishProgress)

        viewModel.cancel()
        XCTAssertEqual(viewModel.runState, .cancelled)
        XCTAssertNil(viewModel.progress)
        XCTAssertEqual(viewModel.statusText, "Cancelled")

        await gate.release()
        await task.value

        XCTAssertEqual(viewModel.runState, .cancelled)
        XCTAssertTrue(viewModel.scanResult.items.isEmpty)
        XCTAssertNil(viewModel.selectedItemID)
        XCTAssertFalse(viewModel.canClean)
    }

    func testCancelRestoresPreviousCompletedScanInsteadOfLeavingPartialRowsCleanable() async throws {
        let gate = ScanCompletionGate()
        let previousItem = scanItem(
            displayName: "Previous Cache",
            path: homeDirectory.appending(path: "Library/Caches/Previous", directoryHint: .isDirectory),
            byteSize: 80,
            allocatedSize: 96,
            action: .permanentDelete,
            includedPaths: [
                CleanupPath(
                    url: homeDirectory.appending(path: "Library/Caches/Previous/cache.db"),
                    byteSize: 80,
                    allocatedSize: 96
                )
            ]
        )
        let partialItem = scanItem(
            displayName: "Partial Cache",
            path: homeDirectory.appending(path: "Library/Caches/Partial", directoryHint: .isDirectory),
            byteSize: 40,
            allocatedSize: 64,
            action: .permanentDelete,
            includedPaths: [
                CleanupPath(
                    url: homeDirectory.appending(path: "Library/Caches/Partial/cache.db"),
                    byteSize: 40,
                    allocatedSize: 64
                )
            ]
        )
        let testReferenceDate = referenceDate
        let scanner = ScanRunner { _, _, _, _, progress in
            await progress?(ScanProgress(scannedPathCount: 5, currentPath: partialItem.path, items: [partialItem]))
            await gate.wait()
            return ScanResult(scannedAt: testReferenceDate, items: [partialItem], scannedPathCount: 20)
        }
        let viewModel = ScanViewModel(
            scanResult: ScanResult(scannedAt: referenceDate, items: [previousItem], scannedPathCount: 12),
            scanner: scanner,
            dateProvider: { self.referenceDate },
            homeDirectory: homeDirectory,
            cleanupExecutor: MockCleanupExecutor().runner
        )

        XCTAssertEqual(viewModel.runState, .scanCompleted)
        XCTAssertTrue(viewModel.canClean)

        let task = try XCTUnwrap(viewModel.scan())
        let didPublishPartial = await eventually {
            viewModel.scanResult.items.map(\.id) == [partialItem.id]
        }
        XCTAssertTrue(didPublishPartial)

        viewModel.cancel()

        await gate.release()
        await task.value

        XCTAssertEqual(viewModel.runState, .scanCompleted)
        XCTAssertEqual(viewModel.statusText, "Cancelled - restored previous scan")
        XCTAssertEqual(viewModel.scanResult.items.map(\.id), [previousItem.id])
        XCTAssertEqual(viewModel.selectedItemID, previousItem.id)
        XCTAssertTrue(viewModel.canClean)
    }

    func testSelectionTotalsFiltersAndInformationalRowsUseRealScanItems() throws {
        let safeItem = scanItem(
            displayName: "Stale User Caches",
            path: homeDirectory.appending(path: "Library/Caches", directoryHint: .isDirectory),
            byteSize: 100,
            allocatedSize: 128,
            isSelected: true,
            action: .permanentDelete
        )
        let reviewItem = scanItem(
            displayName: "Downloads Installers and Archives",
            path: homeDirectory.appending(path: "Downloads", directoryHint: .isDirectory),
            byteSize: 200,
            allocatedSize: 256,
            isSelected: false,
            category: .unusedReview,
            risk: .review,
            action: .moveToTrash
        )
        let infoItem = scanItem(
            displayName: "Time Machine Local Snapshots",
            path: URL(filePath: "/", directoryHint: .isDirectory),
            byteSize: 0,
            allocatedSize: 0,
            isSelected: false,
            category: .unusedReview,
            risk: .informational,
            action: .informational
        )
        let testReferenceDate = referenceDate
        let viewModel = ScanViewModel(
            scanResult: ScanResult(scannedAt: testReferenceDate, items: [safeItem, reviewItem, infoItem], scannedPathCount: 12),
            scanner: ScanRunner { _, _, _, _, _ in .empty },
            dateProvider: { testReferenceDate },
            homeDirectory: homeDirectory,
            cleanupExecutor: MockCleanupExecutor().runner
        )

        XCTAssertEqual(viewModel.selectedReclaimable, 128)
        XCTAssertEqual(viewModel.totalReclaimable(for: .safeToClean), 128)
        XCTAssertEqual(viewModel.totalReclaimable(for: .reviewItems), 256)

        viewModel.setSelection(for: reviewItem.id, isSelected: true)
        XCTAssertEqual(viewModel.selectedReclaimable, 384)
        XCTAssertTrue(viewModel.canClean)

        viewModel.setSelection(for: infoItem.id, isSelected: true)
        XCTAssertFalse(try XCTUnwrap(viewModel.scanResult.items.first { $0.id == infoItem.id }).isSelected)

        viewModel.selectSidebar(.filter(.reviewItems))
        XCTAssertEqual(viewModel.visibleItems.map(\.id), [reviewItem.id, infoItem.id])
    }

    func testCleanPlanUsesVisibleSelectionWhenScopeOrFilterIsActive() throws {
        let safeItem = scanItem(
            displayName: "Stale User Caches",
            path: homeDirectory.appending(path: "Library/Caches", directoryHint: .isDirectory),
            byteSize: 100,
            allocatedSize: 128,
            isSelected: true,
            action: .permanentDelete
        )
        let largeItem = scanItem(
            displayName: "Large Old Files",
            path: homeDirectory.appending(path: "Movies/Large.mov"),
            byteSize: 2_000_000_000,
            allocatedSize: 2_000_000_000,
            isSelected: false,
            category: .unusedReview,
            risk: .review,
            action: .moveToTrash
        )
        let viewModel = ScanViewModel(
            scanResult: ScanResult(scannedAt: referenceDate, items: [safeItem, largeItem], scannedPathCount: 2),
            scanner: ScanRunner { _, _, _, _, _ in .empty },
            dateProvider: { self.referenceDate },
            homeDirectory: homeDirectory,
            cleanupExecutor: MockCleanupExecutor().runner
        )

        XCTAssertTrue(viewModel.canClean)

        viewModel.selectSidebar(.scope(.largeFiles))
        XCTAssertEqual(viewModel.displayedItems.map(\.id), [largeItem.id])
        XCTAssertEqual(viewModel.displayedSelectedReclaimable, 0)
        XCTAssertFalse(viewModel.canClean)

        viewModel.setSelection(for: largeItem.id, isSelected: true)
        XCTAssertTrue(viewModel.canClean)
        XCTAssertEqual(viewModel.confirmationSummary.moveToTrash.targetCount, 1)
        XCTAssertEqual(viewModel.confirmationSummary.permanentDelete.targetCount, 0)
    }

    func testCleanupRemovesSuccessfulRowsFromCurrentScanState() async throws {
        let cacheFile = homeDirectory.appending(path: "Library/Caches/example.cache")
        let safeItem = scanItem(
            displayName: "Stale User Caches",
            path: cacheFile.deletingLastPathComponent(),
            byteSize: 20,
            allocatedSize: 32,
            isSelected: true,
            action: .permanentDelete,
            includedPaths: [
                CleanupPath(url: cacheFile, byteSize: 20, allocatedSize: 32)
            ]
        )
        let viewModel = ScanViewModel(
            scanResult: ScanResult(scannedAt: referenceDate, items: [safeItem], scannedPathCount: 8),
            scanner: ScanRunner { _, _, _, _, _ in .empty },
            dateProvider: { self.referenceDate },
            homeDirectory: homeDirectory,
            cleanupExecutor: MockCleanupExecutor().runner
        )

        XCTAssertTrue(viewModel.canClean)

        viewModel.runCleanup()
        let didComplete = await eventually(timeout: .seconds(2)) {
            viewModel.runState == .cleanCompleted
        }

        XCTAssertTrue(didComplete)
        XCTAssertEqual(viewModel.cleanResult?.removedCount, 1)
        XCTAssertTrue(viewModel.scanResult.items.isEmpty)
        XCTAssertEqual(viewModel.selectedReclaimable, 0)
        XCTAssertFalse(viewModel.canClean)
    }

    func testCanCleanUsesExecutorPreflightAndBlocksDisabledToolCommands() throws {
        let toolItem = scanItem(
            displayName: "Homebrew Download Caches",
            path: homeDirectory.appending(path: "Library/Caches/Homebrew", directoryHint: .isDirectory),
            byteSize: 100,
            allocatedSize: 128,
            action: .toolCommand(ToolCommand(
                executablePath: "/opt/homebrew/bin/brew",
                arguments: ["cleanup"],
                displayName: "Homebrew Cleanup"
            ))
        )
        let viewModel = ScanViewModel(
            scanResult: ScanResult(scannedAt: referenceDate, items: [toolItem], scannedPathCount: 3),
            scanner: ScanRunner { _, _, _, _, _ in .empty },
            dateProvider: { self.referenceDate },
            homeDirectory: homeDirectory,
            cleanupExecutor: FileCleanupExecutor(
                mode: .commit,
                safetyPolicy: .fixtureOnly(allowedRoots: [homeDirectory])
            ).runner
        )

        XCTAssertFalse(viewModel.canClean)
        XCTAssertEqual(viewModel.confirmationSummary.toolCommand.targetCount, 0)
        XCTAssertEqual(viewModel.cleanupPreflight.nonExecutableTargetCount, 1)
        XCTAssertTrue(viewModel.cleanupPreflight.blockedTargets.first?.reason.contains("disabled") == true)
    }

    func testDefaultScanExcludesBroadLargeFilesUntilLargeFilesScopeIsSelected() async throws {
        let cacheRule = CleanupRule(
            displayName: "Stale User Caches",
            pathRoots: [homeDirectory.appending(path: "Library/Caches", directoryHint: .isDirectory)],
            category: .junk,
            risk: .safe,
            defaultSelection: true,
            cleanupAction: .permanentDelete,
            reason: "Test cache rule."
        )
        let largeFilesRule = CleanupRule(
            displayName: "Large Old Files",
            pathRoots: [homeDirectory.appending(path: "Movies", directoryHint: .isDirectory)],
            category: .unusedReview,
            risk: .review,
            defaultSelection: false,
            cleanupAction: .moveToTrash,
            reason: "Test large files rule."
        )
        let recorder = ScanRuleRecorder()
        let scanner = ScanRunner { roots, rules, _, _, _ in
            await recorder.record(roots: roots, rules: rules)
            return .empty
        }
        let viewModel = ScanViewModel(
            scanner: scanner,
            ruleProvider: { _ in [cacheRule, largeFilesRule] },
            scanRootsProvider: { _ in [] },
            dateProvider: { self.referenceDate },
            homeDirectory: homeDirectory,
            cleanupExecutor: MockCleanupExecutor().runner
        )

        await viewModel.scan()?.value
        var recordedRules = await recorder.recordedRules
        XCTAssertEqual(recordedRules.map(\.displayName), ["Stale User Caches"])

        viewModel.selectSidebar(.scope(.largeFiles))
        await viewModel.scan()?.value
        recordedRules = await recorder.recordedRules
        XCTAssertEqual(recordedRules.map(\.displayName), ["Large Old Files"])
    }

    private func makeViewModel(scanner: ScanRunner) -> ScanViewModel {
        let testReferenceDate = referenceDate
        return ScanViewModel(
            scanner: scanner,
            ruleProvider: { _ in [] },
            scanRootsProvider: { _ in [] },
            activeApplicationBundleIDsProvider: { [] },
            dateProvider: { testReferenceDate },
            homeDirectory: homeDirectory
        )
    }

    private func scanItem(
        id: UUID = UUID(),
        displayName: String,
        path: URL,
        byteSize: Int64,
        allocatedSize: Int64,
        isSelected: Bool = true,
        category: CleanupCategory = .junk,
        risk: CleanupRiskLevel = .safe,
        action: CleanupAction,
        includedPaths: [CleanupPath] = []
    ) -> ScanItem {
        ScanItem(
            id: id,
            displayName: displayName,
            path: path,
            byteSize: byteSize,
            allocatedSize: allocatedSize,
            reason: "Test scanner output.",
            category: category,
            isSelected: isSelected,
            risk: risk,
            cleanupAction: action,
            includedPaths: includedPaths
        )
    }

    private func eventually(
        timeout: Duration = .seconds(1),
        condition: @MainActor @escaping () -> Bool
    ) async -> Bool {
        let start = ContinuousClock.now
        while ContinuousClock.now - start < timeout {
            if condition() {
                return true
            }
            try? await Task.sleep(for: .milliseconds(10))
        }
        return condition()
    }
}

private actor ScanRuleRecorder {
    private(set) var recordedRoots: [URL] = []
    private(set) var recordedRules: [CleanupRule] = []

    func record(roots: [URL], rules: [CleanupRule]) {
        recordedRoots = roots
        recordedRules = rules
    }
}

private actor ScanCompletionGate {
    private var continuation: CheckedContinuation<Void, Never>?
    private var isReleased = false

    func wait() async {
        if isReleased {
            return
        }

        await withCheckedContinuation { continuation in
            self.continuation = continuation
        }
    }

    func release() {
        isReleased = true
        continuation?.resume()
        continuation = nil
    }
}
