import XCTest
@testable import MacCleaner

final class CleanupPlanningTests: XCTestCase {
    func testPlannerSeparatesSelectedItemsIntoActionGroupsAndUsesIncludedPathsAsTargets() {
        let cacheRoot = URL(filePath: "/Users/example/Library/Caches")
        let cacheFile = cacheRoot.appending(path: "com.example/cache.db")
        let logFile = cacheRoot.appending(path: "com.example/trace.log")
        let downloadRoot = URL(filePath: "/Users/example/Downloads")
        let installer = downloadRoot.appending(path: "Example.dmg")
        let brewCache = URL(filePath: "/Users/example/Library/Caches/Homebrew/download.tar.gz")
        let snapshotInfo = URL(filePath: "/")

        let permanent = item(
            displayName: "Stale Cache",
            path: cacheRoot,
            byteSize: 30,
            allocatedSize: 48,
            action: .permanentDelete,
            includedPaths: [
                CleanupPath(url: cacheFile, byteSize: 10, allocatedSize: 16),
                CleanupPath(url: logFile, byteSize: 20, allocatedSize: 32)
            ]
        )
        let trash = item(
            displayName: "Old Installer",
            path: downloadRoot,
            byteSize: 40,
            allocatedSize: 64,
            category: .unusedReview,
            risk: .review,
            action: .moveToTrash,
            includedPaths: [
                CleanupPath(url: installer, byteSize: 40, allocatedSize: 64)
            ]
        )
        let tool = item(
            displayName: "Homebrew Download Caches",
            path: brewCache.deletingLastPathComponent(),
            byteSize: 50,
            allocatedSize: 80,
            action: .toolCommand(ToolCommand(executablePath: "/opt/homebrew/bin/brew", arguments: ["cleanup"], displayName: "Homebrew Cleanup")),
            includedPaths: [
                CleanupPath(url: brewCache, byteSize: 50, allocatedSize: 80)
            ]
        )
        let info = item(
            displayName: "Time Machine Local Snapshots",
            path: snapshotInfo,
            byteSize: 0,
            allocatedSize: 0,
            category: .unusedReview,
            risk: .informational,
            action: .informational
        )
        let unselected = item(
            displayName: "Unselected Review",
            path: URL(filePath: "/Users/example/Downloads/Keep.zip"),
            byteSize: 100,
            allocatedSize: 128,
            isSelected: false,
            category: .unusedReview,
            risk: .review,
            action: .moveToTrash
        )

        let plan = CleanupPlanner.makePlan(from: [permanent, trash, tool, info, unselected])

        XCTAssertEqual(plan.group(for: .permanentDelete).targets.map(\.url), [cacheFile, logFile])
        XCTAssertFalse(plan.group(for: .permanentDelete).targets.map(\.url).contains(cacheRoot))
        XCTAssertEqual(plan.group(for: .moveToTrash).targets.map(\.url), [installer])
        XCTAssertFalse(plan.group(for: .moveToTrash).targets.map(\.url).contains(downloadRoot))
        XCTAssertEqual(plan.group(for: .toolCommand).targets.map(\.url), [brewCache.deletingLastPathComponent()])
        XCTAssertEqual(plan.group(for: .informational).targets.map(\.url), [snapshotInfo])
        XCTAssertTrue(plan.skippedItems.isEmpty)

        let summary = plan.confirmationSummary
        XCTAssertEqual(summary.permanentDelete.itemCount, 1)
        XCTAssertEqual(summary.permanentDelete.targetCount, 2)
        XCTAssertEqual(summary.permanentDelete.allocatedSize, 48)
        XCTAssertEqual(summary.moveToTrash.allocatedSize, 64)
        XCTAssertEqual(summary.toolCommand.allocatedSize, 80)
        XCTAssertEqual(summary.informational.allocatedSize, 0)
        XCTAssertEqual(summary.selectedItemCount, 4)
        XCTAssertEqual(summary.targetCount, 5)
        XCTAssertEqual(summary.reclaimableBytes, 192)
    }

    func testPlannerSkipsSelectedNonInformationalRowsWithoutConcreteTargets() {
        let emptyCache = item(
            displayName: "Empty Cache",
            path: URL(filePath: "/Users/example/Library/Caches/empty"),
            byteSize: 0,
            allocatedSize: 0,
            action: .permanentDelete
        )
        let info = item(
            displayName: "Time Machine Local Snapshots",
            path: URL(filePath: "/"),
            byteSize: 0,
            allocatedSize: 0,
            category: .unusedReview,
            risk: .informational,
            action: .informational
        )

        let plan = CleanupPlanner.makePlan(from: [emptyCache, info])

        XCTAssertTrue(plan.group(for: .permanentDelete).targets.isEmpty)
        XCTAssertEqual(plan.skippedItems.count, 1)
        XCTAssertEqual(plan.skippedItems.first?.itemID, emptyCache.id)
        XCTAssertEqual(plan.group(for: .informational).targets.count, 1)
    }

    func testMockExecutorReturnsRemovedTrashedSkippedAndFailedResultsWithoutDeleting() async {
        let permanentPath = URL(filePath: "/tmp/mac-cleaner/cache.db")
        let trashPath = URL(filePath: "/tmp/mac-cleaner/installer.dmg")
        let toolPath = URL(filePath: "/tmp/mac-cleaner/homebrew.tar.gz")
        let failedPath = URL(filePath: "/tmp/mac-cleaner/failed.cache")
        let infoPath = URL(filePath: "/")

        let permanent = item(displayName: "Cache", path: permanentPath, byteSize: 10, allocatedSize: 16, action: .permanentDelete)
        let trash = item(displayName: "Installer", path: trashPath, byteSize: 20, allocatedSize: 32, category: .unusedReview, risk: .review, action: .moveToTrash)
        let tool = item(
            displayName: "Homebrew",
            path: toolPath,
            byteSize: 30,
            allocatedSize: 64,
            action: .toolCommand(ToolCommand(executablePath: "/opt/homebrew/bin/brew", arguments: ["cleanup"], displayName: "Homebrew Cleanup"))
        )
        let failed = item(displayName: "Failed Cache", path: failedPath, byteSize: 40, allocatedSize: 128, action: .permanentDelete)
        let info = item(displayName: "Info", path: infoPath, byteSize: 0, allocatedSize: 0, category: .unusedReview, risk: .informational, action: .informational)
        let skippedByPlanner = item(displayName: "Empty", path: URL(filePath: "/tmp/mac-cleaner/empty"), byteSize: 0, allocatedSize: 0, action: .permanentDelete)

        let plan = CleanupPlanner.makePlan(from: [permanent, trash, tool, failed, info, skippedByPlanner])
        let executor = MockCleanupExecutor(outcomesByURL: [
            toolPath: .skipped("Tool command disabled in mock execution."),
            failedPath: .failed("Mock failure.")
        ])

        let result = await executor.execute(plan)

        XCTAssertEqual(result.removedCount, 1)
        XCTAssertEqual(result.trashedCount, 1)
        XCTAssertEqual(result.skippedCount, 3)
        XCTAssertEqual(result.failedCount, 1)
        XCTAssertEqual(result.reclaimedBytes, 48)
        XCTAssertTrue(result.itemResults.contains { $0.path == toolPath && $0.status == .skipped && $0.message == "Tool command disabled in mock execution." })
        XCTAssertTrue(result.itemResults.contains { $0.path == failedPath && $0.status == .failed && $0.message == "Mock failure." })
        XCTAssertTrue(result.itemResults.contains { $0.path == infoPath && $0.status == .skipped && $0.message == "Informational items are not cleaned." })
    }

    func testFileExecutorPermanentlyDeletesOnlyFixtureSafeRegeneratedJunk() async throws {
        let fixture = try ScannerFixture(testCase: self)
        let referenceDate = Date()
        let cacheFile = try fixture.file(
            "Library/Caches/com.example/stale.cache",
            byteCount: 13,
            modifiedAt: referenceDate
        )
        let unsafeTrashFile = try fixture.file(
            ".Trash/user-document.txt",
            byteCount: 17,
            modifiedAt: referenceDate
        )
        let safeItem = item(
            displayName: "Stale User Caches",
            path: cacheFile.deletingLastPathComponent(),
            byteSize: 13,
            allocatedSize: 13,
            action: .permanentDelete,
            includedPaths: [CleanupPath(url: cacheFile, byteSize: 13, allocatedSize: 13)]
        )
        let unsafeItem = item(
            displayName: "Trash",
            path: unsafeTrashFile.deletingLastPathComponent(),
            byteSize: 17,
            allocatedSize: 17,
            category: .junk,
            risk: .high,
            action: .permanentDelete,
            includedPaths: [CleanupPath(url: unsafeTrashFile, byteSize: 17, allocatedSize: 17)]
        )
        let executor = FileCleanupExecutor(
            mode: .commit,
            safetyPolicy: .fixtureOnly(allowedRoots: [fixture.root])
        )

        let result = await executor.execute(CleanupPlanner.makePlan(from: [safeItem, unsafeItem]))

        XCTAssertEqual(result.removedCount, 1)
        XCTAssertEqual(result.skippedCount, 1)
        XCTAssertFalse(FileManager.default.fileExists(atPath: cacheFile.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: unsafeTrashFile.path))
        XCTAssertTrue(result.logEntries.contains { $0.action == "permanent-delete" && !$0.isDryRun })
        XCTAssertTrue(result.itemResults.contains { $0.path == unsafeTrashFile && $0.status == .skipped && ($0.message ?? "").contains("selected safe junk") })
    }

    func testFileExecutorMovesReviewItemsToFixtureTrash() async throws {
        let fixture = try ScannerFixture(testCase: self)
        let referenceDate = Date()
        let installer = try fixture.file(
            "Downloads/Example.dmg",
            byteCount: 23,
            modifiedAt: referenceDate
        )
        let fixtureTrash = fixture.root.appending(path: "FixtureTrash", directoryHint: .isDirectory)
        let reviewItem = item(
            displayName: "Downloads Installers and Archives",
            path: installer.deletingLastPathComponent(),
            byteSize: 23,
            allocatedSize: 23,
            category: .unusedReview,
            risk: .review,
            action: .moveToTrash,
            includedPaths: [CleanupPath(url: installer, byteSize: 23, allocatedSize: 23)]
        )
        let executor = FileCleanupExecutor(
            mode: .commit,
            safetyPolicy: .fixtureOnly(allowedRoots: [fixture.root]),
            fileSystem: .fixtureTrash(at: fixtureTrash)
        )

        let result = await executor.execute(CleanupPlanner.makePlan(from: [reviewItem]))

        XCTAssertEqual(result.trashedCount, 1)
        XCTAssertFalse(FileManager.default.fileExists(atPath: installer.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: fixtureTrash.appending(path: installer.lastPathComponent).path))
        XCTAssertTrue(result.logEntries.contains { $0.action == "move-to-trash" && !$0.isDryRun })
    }

    func testFileExecutorDryRunLogsWithoutMutatingFixturePaths() async throws {
        let fixture = try ScannerFixture(testCase: self)
        let referenceDate = Date()
        let cacheFile = try fixture.file(
            "Library/Logs/old.log",
            byteCount: 19,
            modifiedAt: referenceDate
        )
        let reviewFile = try fixture.file(
            "Downloads/Archive.zip",
            byteCount: 29,
            modifiedAt: referenceDate
        )
        let fixtureTrash = fixture.root.appending(path: "FixtureTrash", directoryHint: .isDirectory)
        let cacheItem = item(
            displayName: "Old User Logs",
            path: cacheFile.deletingLastPathComponent(),
            byteSize: 19,
            allocatedSize: 19,
            action: .permanentDelete,
            includedPaths: [CleanupPath(url: cacheFile, byteSize: 19, allocatedSize: 19)]
        )
        let reviewItem = item(
            displayName: "Downloads Installers and Archives",
            path: reviewFile.deletingLastPathComponent(),
            byteSize: 29,
            allocatedSize: 29,
            category: .unusedReview,
            risk: .review,
            action: .moveToTrash,
            includedPaths: [CleanupPath(url: reviewFile, byteSize: 29, allocatedSize: 29)]
        )
        let executor = FileCleanupExecutor(
            mode: .dryRun,
            safetyPolicy: .fixtureOnly(allowedRoots: [fixture.root]),
            fileSystem: .fixtureTrash(at: fixtureTrash)
        )

        let result = await executor.execute(CleanupPlanner.makePlan(from: [cacheItem, reviewItem]))

        XCTAssertEqual(result.skippedCount, 2)
        XCTAssertTrue(FileManager.default.fileExists(atPath: cacheFile.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: reviewFile.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: fixtureTrash.path))
        XCTAssertEqual(result.logEntries.filter(\.isDryRun).count, 2)
        XCTAssertTrue(result.logEntries.contains { $0.action == "permanent-delete" && $0.message.contains("Dry run") })
        XCTAssertTrue(result.logEntries.contains { $0.action == "move-to-trash" && $0.message.contains("Dry run") })
    }

    func testDefaultUserPolicyAllowsOnlyMatchingActionRoots() throws {
        let fixture = try ScannerFixture(testCase: self)
        let policy = CleanupSafetyPolicy.defaultUserPolicy(
            homeDirectory: fixture.homeDirectory,
            temporaryDirectory: fixture.temporaryDirectory
        )
        let cacheFile = fixture.homeDirectory.appending(path: "Library/Caches/com.example/cache.db")
        let trashFile = fixture.homeDirectory.appending(path: ".Trash/user-document.txt")
        let downloadFile = fixture.homeDirectory.appending(path: "Downloads/Old Installer.dmg")
        let snapshotRoot = URL(filePath: "/")

        XCTAssertTrue(policy.allows(cacheFile, for: .permanentDelete))
        XCTAssertFalse(policy.allows(trashFile, for: .permanentDelete))
        XCTAssertTrue(policy.allows(downloadFile, for: .moveToTrash))
        XCTAssertFalse(policy.allows(snapshotRoot, for: .informational))
    }

    func testFileExecutorRunsSupportedToolCommandOnceWithAllowedRoot() async throws {
        let fixture = try ScannerFixture(testCase: self)
        let referenceDate = Date()
        let brewFile = try fixture.file(
            "Library/Caches/Homebrew/bottle.tar.gz",
            byteCount: 31,
            modifiedAt: referenceDate
        )
        let command = ToolCommand(
            executablePath: "/opt/homebrew/bin/brew",
            arguments: ["cleanup"],
            displayName: "Homebrew Cleanup"
        )
        let toolItem = item(
            displayName: "Homebrew Download Caches",
            path: brewFile.deletingLastPathComponent(),
            byteSize: 31,
            allocatedSize: 31,
            action: .toolCommand(command),
            includedPaths: [CleanupPath(url: brewFile, byteSize: 31, allocatedSize: 31)]
        )
        let recorder = CommandRecorder()
        let executor = FileCleanupExecutor(
            mode: .commit,
            safetyPolicy: .fixtureOnly(allowedRoots: [fixture.root]),
            toolCommandExecution: .enabled,
            commandRunner: CleanupCommandRunner { command in
                await recorder.record(command)
            }
        )

        let result = await executor.execute(CleanupPlanner.makePlan(from: [toolItem]))
        let recordedCommands = await recorder.commands

        XCTAssertEqual(result.removedCount, 1)
        XCTAssertEqual(recordedCommands, [command])
        XCTAssertTrue(FileManager.default.fileExists(atPath: brewFile.path))
        XCTAssertTrue(result.logEntries.contains { $0.action == "tool-command" && $0.message.contains("Homebrew Cleanup") })
    }

    func testFileExecutorSkipsUnsupportedToolCommandInformationalAndOutsideAllowedRoots() async throws {
        let fixture = try ScannerFixture(testCase: self)
        let referenceDate = Date()
        let brewFile = try fixture.file(
            "Library/Caches/Homebrew/bottle.tar.gz",
            byteCount: 31,
            modifiedAt: referenceDate
        )
        let toolItem = item(
            displayName: "Homebrew Download Caches",
            path: brewFile.deletingLastPathComponent(),
            byteSize: 31,
            allocatedSize: 31,
            action: .toolCommand(ToolCommand(executablePath: "/usr/bin/rm", arguments: ["-rf", "/"], displayName: "Unsupported Cleanup")),
            includedPaths: [CleanupPath(url: brewFile, byteSize: 31, allocatedSize: 31)]
        )
        let infoItem = item(
            displayName: "Time Machine Local Snapshots",
            path: URL(filePath: "/"),
            byteSize: 0,
            allocatedSize: 0,
            category: .unusedReview,
            risk: .informational,
            action: .informational
        )
        let outsideFile = URL(filePath: "/Users/example/Library/Caches/outside.cache")
        let outsideItem = item(
            displayName: "Stale User Caches",
            path: outsideFile.deletingLastPathComponent(),
            byteSize: 11,
            allocatedSize: 11,
            action: .permanentDelete,
            includedPaths: [CleanupPath(url: outsideFile, byteSize: 11, allocatedSize: 11)]
        )
        let executor = FileCleanupExecutor(
            mode: .commit,
            safetyPolicy: .fixtureOnly(allowedRoots: [fixture.root]),
            toolCommandExecution: .enabled
        )

        let plan = CleanupPlanner.makePlan(from: [toolItem, infoItem, outsideItem])
        let result = await executor.execute(plan)

        XCTAssertFalse(executor.canExecute(CleanupPlanner.makePlan(from: [outsideItem])))
        XCTAssertEqual(result.skippedCount, 3)
        XCTAssertTrue(FileManager.default.fileExists(atPath: brewFile.path))
        XCTAssertTrue(result.itemResults.contains { $0.path == brewFile.deletingLastPathComponent() && $0.status == .skipped && ($0.message ?? "").contains("not supported") })
        XCTAssertTrue(result.itemResults.contains { $0.path == URL(filePath: "/") && $0.status == .skipped && ($0.message ?? "").contains("Informational") })
        XCTAssertTrue(result.itemResults.contains { $0.path == outsideFile && $0.status == .skipped && ($0.message ?? "").contains("allowed permanent-delete roots") })
    }

    func testFileExecutorPreflightBlocksDisabledToolCommandsAndShowsOnlyExecutableTotals() throws {
        let fixture = try ScannerFixture(testCase: self)
        let referenceDate = Date()
        let cacheFile = try fixture.file(
            "Library/Caches/com.example/stale.cache",
            byteCount: 13,
            modifiedAt: referenceDate
        )
        let brewFile = try fixture.file(
            "Library/Caches/Homebrew/bottle.tar.gz",
            byteCount: 31,
            modifiedAt: referenceDate
        )
        let cacheItem = item(
            displayName: "Stale User Caches",
            path: cacheFile.deletingLastPathComponent(),
            byteSize: 13,
            allocatedSize: 13,
            action: .permanentDelete,
            includedPaths: [CleanupPath(url: cacheFile, byteSize: 13, allocatedSize: 13)]
        )
        let toolItem = item(
            displayName: "Homebrew Download Caches",
            path: brewFile.deletingLastPathComponent(),
            byteSize: 31,
            allocatedSize: 31,
            action: .toolCommand(ToolCommand(
                executablePath: "/opt/homebrew/bin/brew",
                arguments: ["cleanup"],
                displayName: "Homebrew Cleanup"
            )),
            includedPaths: [CleanupPath(url: brewFile, byteSize: 31, allocatedSize: 31)]
        )
        let emptyItem = item(
            displayName: "Empty Cache",
            path: fixture.homeDirectory.appending(path: "Library/Caches/empty"),
            byteSize: 0,
            allocatedSize: 0,
            action: .permanentDelete
        )
        let plan = CleanupPlanner.makePlan(from: [cacheItem, toolItem, emptyItem])
        let executor = FileCleanupExecutor(
            mode: .commit,
            safetyPolicy: .fixtureOnly(allowedRoots: [fixture.root])
        )

        let preflight = executor.preflight(plan)

        XCTAssertTrue(executor.canExecute(plan))
        XCTAssertEqual(preflight.executableSummary.permanentDelete.targetCount, 1)
        XCTAssertEqual(preflight.executableSummary.permanentDelete.allocatedSize, 13)
        XCTAssertEqual(preflight.executableSummary.toolCommand.targetCount, 0)
        XCTAssertEqual(preflight.nonExecutableTargetCount, 2)
        XCTAssertEqual(preflight.nonExecutableAllocatedSize, 31)
        XCTAssertTrue(preflight.blockedTargets.contains { $0.target.url == brewFile.deletingLastPathComponent() && $0.reason.contains("disabled") })
        XCTAssertTrue(preflight.plannerSkippedItems.contains { $0.displayName == "Empty Cache" })
        XCTAssertFalse(executor.canExecute(CleanupPlanner.makePlan(from: [toolItem])))
    }

    func testFileExecutorReportsFailuresWithoutDeletingOnExecutorError() async throws {
        let fixture = try ScannerFixture(testCase: self)
        let cacheFile = try fixture.file(
            "Library/Caches/com.example/failing.cache",
            byteCount: 37,
            modifiedAt: Date()
        )
        let cacheItem = item(
            displayName: "Stale User Caches",
            path: cacheFile.deletingLastPathComponent(),
            byteSize: 37,
            allocatedSize: 37,
            action: .permanentDelete,
            includedPaths: [CleanupPath(url: cacheFile, byteSize: 37, allocatedSize: 37)]
        )
        let failingFileSystem = CleanupFileSystem(
            fileExists: { _ in true },
            isDirectory: { _ in false },
            isSymbolicLink: { _ in false },
            removeItem: { _ in throw FixtureCleanupError.failedRemove },
            trashItem: { url in url }
        )
        let executor = FileCleanupExecutor(
            mode: .commit,
            safetyPolicy: .fixtureOnly(allowedRoots: [fixture.root]),
            fileSystem: failingFileSystem
        )

        let result = await executor.execute(CleanupPlanner.makePlan(from: [cacheItem]))

        XCTAssertEqual(result.failedCount, 1)
        XCTAssertTrue(FileManager.default.fileExists(atPath: cacheFile.path))
        XCTAssertTrue(result.logEntries.contains { $0.action == "permanent-delete" && $0.message.contains("failedRemove") })
    }

    private func item(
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
            reason: "Test fixture item.",
            category: category,
            isSelected: isSelected,
            risk: risk,
            cleanupAction: action,
            includedPaths: includedPaths
        )
    }
}

private enum FixtureCleanupError: LocalizedError {
    case failedRemove

    var errorDescription: String? {
        "failedRemove"
    }
}

private actor CommandRecorder {
    private(set) var commands: [ToolCommand] = []

    func record(_ command: ToolCommand) -> CleanupCommandOutput {
        commands.append(command)
        return CleanupCommandOutput(
            terminationStatus: 0,
            standardOutput: "Removed cached downloads",
            standardError: ""
        )
    }
}
