import AppKit
import Foundation

enum CleanerSidebarSelection: Hashable, Sendable {
    case scope(CleanerScanScope)
    case filter(CleanerItemFilter)
    case utility(CleanerUtility)
    case settings
}

enum CleanerScanScope: String, CaseIterable, Identifiable, Sendable {
    case system = "Caches & Logs"
    case user = "Home Folder"
    case applications = "Apps & Dev"
    case largeFiles = "Large Files"

    var id: String { rawValue }

    var systemImage: String {
        switch self {
        case .system:
            "folder.badge.gearshape"
        case .user:
            "person"
        case .applications:
            "app"
        case .largeFiles:
            "doc"
        }
    }
}

enum CleanerItemFilter: String, CaseIterable, Identifiable, Sendable {
    case allItems = "All Items"
    case safeToClean = "Safe to Clean"
    case reviewItems = "Review Items"

    var id: String { rawValue }

    var systemImage: String {
        switch self {
        case .allItems:
            "tray.full"
        case .safeToClean:
            "checkmark.shield"
        case .reviewItems:
            "exclamationmark.circle"
        }
    }
}

enum CleanerUtility: String, CaseIterable, Identifiable, Sendable {
    case duplicatesFinder = "Duplicates Finder"
    case uninstaller = "Uninstaller"
    case storageAnalyzer = "Storage Analyzer"

    var id: String { rawValue }

    var systemImage: String {
        switch self {
        case .duplicatesFinder:
            "doc.on.doc"
        case .uninstaller:
            "trash"
        case .storageAnalyzer:
            "chart.bar.doc.horizontal"
        }
    }

    static var visibleCases: [CleanerUtility] {
        [.storageAnalyzer]
    }
}

enum CleanerRunState: Equatable, Sendable {
    case idle
    case scanning
    case scanCompleted
    case cleaning
    case cleanCompleted
    case cancelled
}

struct ScanRunner: Sendable {
    typealias ProgressHandler = AsyncFileScanner.ProgressHandler
    typealias Operation = @Sendable (
        _ roots: [URL],
        _ rules: [CleanupRule],
        _ referenceDate: Date,
        _ activeApplicationBundleIDs: Set<String>,
        _ progress: ProgressHandler?
    ) async -> ScanResult

    private var operation: Operation

    init(operation: @escaping Operation) {
        self.operation = operation
    }

    func scan(
        roots: [URL],
        rules: [CleanupRule],
        referenceDate: Date,
        activeApplicationBundleIDs: Set<String>,
        progress: ProgressHandler? = nil
    ) async -> ScanResult {
        await operation(roots, rules, referenceDate, activeApplicationBundleIDs, progress)
    }

    static let live = ScanRunner { roots, rules, referenceDate, activeApplicationBundleIDs, progress in
        await AsyncFileScanner.scan(
            roots: roots,
            rules: rules,
            referenceDate: referenceDate,
            activeApplicationBundleIDs: activeApplicationBundleIDs,
            progress: progress
        )
    }
}

@MainActor
final class ScanViewModel: ObservableObject {
    typealias RuleProvider = (Date) -> [CleanupRule]
    typealias ScanRootsProvider = ([CleanupRule]) -> [URL]
    typealias ActiveApplicationBundleIDsProvider = () -> Set<String>
    typealias DateProvider = () -> Date

    @Published private(set) var scanResult: ScanResult
    @Published private(set) var cleanResult: CleanResult?
    @Published private(set) var runState: CleanerRunState = .idle
    @Published var selectedItemID: ScanItem.ID?
    @Published var sidebarSelection: CleanerSidebarSelection = .filter(.allItems)
    @Published var statusText = "Ready to scan"
    @Published var progress: Double?
    @Published var isConfirmationPresented = false

    private let scanner: ScanRunner
    private let ruleProvider: RuleProvider
    private let scanRootsProvider: ScanRootsProvider
    private let activeApplicationBundleIDsProvider: ActiveApplicationBundleIDsProvider
    private let dateProvider: DateProvider
    private let homeDirectory: URL
    private let cleanupExecutor: CleanupExecutorRunner
    private var workTask: Task<Void, Never>?
    private var activeScanID: UUID?
    private var cleanupPlanCacheKey: [ScanItem.ID] = []
    private var cleanupPlanCache = CleanupPlanner.makePlan(from: [])
    private var cleanupPreflightCacheKey: [ScanItem.ID] = []
    private var cleanupPreflightCache: CleanupPreflight?
    private var preScanSnapshot: ScanStateSnapshot?

    init(
        scanResult: ScanResult = .empty,
        scanner: ScanRunner = .live,
        ruleProvider: @escaping RuleProvider = { ScanRuleCatalog.defaultRules(referenceDate: $0) },
        scanRootsProvider: @escaping ScanRootsProvider = { _ in [] },
        activeApplicationBundleIDsProvider: @escaping ActiveApplicationBundleIDsProvider = {
            Set(NSWorkspace.shared.runningApplications.compactMap(\.bundleIdentifier))
        },
        dateProvider: @escaping DateProvider = { Date() },
        homeDirectory: URL = FileManager.default.homeDirectoryForCurrentUser,
        cleanupExecutor: CleanupExecutorRunner = FileCleanupExecutor.appDefault().runner
    ) {
        self.scanResult = scanResult
        self.scanner = scanner
        self.ruleProvider = ruleProvider
        self.scanRootsProvider = scanRootsProvider
        self.activeApplicationBundleIDsProvider = activeApplicationBundleIDsProvider
        self.dateProvider = dateProvider
        self.homeDirectory = homeDirectory.standardizedFileURL
        self.cleanupExecutor = cleanupExecutor
        self.selectedItemID = scanResult.items.first?.id
        if !scanResult.items.isEmpty {
            self.runState = .scanCompleted
            self.progress = 1
            self.statusText = "Scan completed"
        }
    }

    deinit {
        workTask?.cancel()
    }

    var items: [ScanItem] {
        scanResult.items
    }

    var visibleItems: [ScanItem] {
        switch sidebarSelection {
        case .filter(let filter):
            items(for: filter)
        case .scope(let scope):
            items(for: scope)
        case .utility, .settings:
            scanResult.items
        }
    }

    var selectedItem: ScanItem? {
        guard let selectedItemID else {
            return nil
        }

        return scanResult.items.first { $0.id == selectedItemID }
    }

    var selectedItems: [ScanItem] {
        scanResult.items.filter(\.isSelected)
    }

    var selectedReclaimable: Int64 {
        scanResult.selectedReclaimable
    }

    var displayedItems: [ScanItem] {
        switch sidebarSelection {
        case .filter(.allItems):
            scanResult.items
        case .filter, .scope:
            visibleItems
        case .utility, .settings:
            scanResult.items
        }
    }

    var displayedSelectedItems: [ScanItem] {
        displayedItems.filter(\.isSelected)
    }

    var displayedReclaimable: Int64 {
        displayedItems.reclaimableByteSize
    }

    var displayedSelectedReclaimable: Int64 {
        displayedSelectedItems.reclaimableByteSize
    }

    var isShowingScopedCleanerItems: Bool {
        switch sidebarSelection {
        case .filter(.allItems):
            false
        case .filter, .scope:
            true
        case .utility, .settings:
            false
        }
    }

    var scopeGuidance: String? {
        guard sidebarSelection == .scope(.largeFiles), !isScanning else {
            return nil
        }

        if scanResult.items.isEmpty {
            return "Large Files runs its own focused scan of Downloads, Desktop, Documents, and Movies."
        }

        if visibleItems.isEmpty {
            return "No large-file scan results yet. Select Large Files and press Scan to run that focused scan."
        }

        return nil
    }

    var isScanning: Bool {
        runState == .scanning
    }

    var isCleaning: Bool {
        runState == .cleaning
    }

    var canClean: Bool {
        !isScanning
            && !isCleaning
            && runState != .cancelled
            && cleanupSelectionItems.reclaimableByteSize > 0
            && cleanupExecutor.canExecute(cleanupPlan)
    }

    var hasScanStarted: Bool {
        runState != .idle
            || scanResult.scannedPathCount > 0
            || !scanResult.items.isEmpty
            || !scanResult.skippedPaths.isEmpty
            || !scanResult.permissionErrors.isEmpty
    }

    var cleanupPlan: CleanupPlan {
        let currentlySelectedItems = cleanupSelectionItems
        let cacheKey = currentlySelectedItems.map(\.id)
        guard cacheKey != cleanupPlanCacheKey else {
            return cleanupPlanCache
        }

        cleanupPlanCache = CleanupPlanner.makePlan(from: currentlySelectedItems)
        cleanupPlanCacheKey = cacheKey
        cleanupPreflightCache = nil
        cleanupPreflightCacheKey = []
        return cleanupPlanCache
    }

    var cleanupPreflight: CleanupPreflight {
        let plan = cleanupPlan
        let cacheKey = cleanupPlanCacheKey
        if let cleanupPreflightCache, cleanupPreflightCacheKey == cacheKey {
            return cleanupPreflightCache
        }

        let preflight = cleanupExecutor.preflight(plan)
        cleanupPreflightCache = preflight
        cleanupPreflightCacheKey = cacheKey
        return preflight
    }

    var confirmationSummary: CleanupConfirmationSummary {
        cleanupPreflight.executableSummary
    }

    var resultSummary: String? {
        guard let cleanResult else {
            return nil
        }

        return "\(cleanResult.removedCount) removed, \(cleanResult.trashedCount) moved to Trash, \(cleanResult.skippedCount) skipped, \(cleanResult.failedCount) failed"
    }

    func selectSidebar(_ selection: CleanerSidebarSelection) {
        sidebarSelection = selection
        ensureSelectedItemIsVisible()
    }

    @discardableResult
    func scan() -> Task<Void, Never>? {
        guard !isScanning else {
            return workTask
        }

        workTask?.cancel()
        let scanID = UUID()
        let referenceDate = dateProvider()
        let rules = rulesForCurrentScan(ruleProvider(referenceDate))
        let roots = scanRootsProvider(rules)
        let activeApplicationBundleIDs = activeApplicationBundleIDsProvider()
        let scanner = scanner

        preScanSnapshot = snapshotForCancellationRestore()
        activeScanID = scanID
        cleanResult = nil
        progress = nil
        runState = .scanning
        statusText = "Preparing scan index"
        scanResult = ScanResult(scannedAt: referenceDate)
        selectedItemID = nil
        invalidateCleanupCaches()

        let sink = ScanProgressSink(viewModel: self, scanID: scanID, scannedAt: referenceDate)
        workTask = Task {
            let result = await scanner.scan(
                roots: roots,
                rules: rules,
                referenceDate: referenceDate,
                activeApplicationBundleIDs: activeApplicationBundleIDs,
                progress: { progress in
                    await sink.apply(progress)
                }
            )

            sink.finish(result)
        }

        return workTask
    }

    func cancel() {
        let wasScanning = isScanning
        workTask?.cancel()
        workTask = nil
        activeScanID = nil
        progress = nil
        if wasScanning, let snapshot = preScanSnapshot {
            scanResult = snapshot.scanResult
            selectedItemID = snapshot.selectedItemID
            progress = snapshot.progress
            runState = snapshot.runState
            statusText = "Cancelled - restored previous scan"
        } else {
            runState = .cancelled
            statusText = "Cancelled"
            if wasScanning {
                scanResult = ScanResult(scannedAt: dateProvider())
                selectedItemID = nil
            }
        }
        preScanSnapshot = nil
        invalidateCleanupCaches()
    }

    func presentConfirmation() {
        guard canClean else {
            return
        }

        isConfirmationPresented = true
    }

    func runCleanup() {
        let plan = cleanupPlan
        let preflight = cleanupExecutor.preflight(plan)
        isConfirmationPresented = false
        activeScanID = nil
        workTask?.cancel()
        progress = 0
        statusText = "Validating cleanup plan"
        runState = .cleaning

        let cleanupExecutor = cleanupExecutor
        workTask = Task { [weak self] in
            let checkpoints = Self.cleanupCheckpoints(for: preflight)

            for checkpoint in checkpoints {
                try? await Task.sleep(for: .milliseconds(240))
                guard !Task.isCancelled else {
                    return
                }

                await MainActor.run { [weak self] in
                    self?.progress = checkpoint.0
                    self?.statusText = checkpoint.1
                }
            }

            guard !Task.isCancelled else {
                return
            }

            let result = await cleanupExecutor.execute(plan)
            await MainActor.run { [weak self] in
                guard let self, self.runState == .cleaning else {
                    return
                }

                cleanResult = result
                applyCleanResult(result)
                statusText = "Cleanup completed"
                runState = .cleanCompleted
                progress = 1
                workTask = nil
            }
        }
    }

    private nonisolated static func cleanupCheckpoints(for preflight: CleanupPreflight) -> [(Double, String)] {
        var messages = ["Validating selected cleanup targets"]
        let summary = preflight.executableSummary

        if summary.permanentDelete.targetCount > 0 {
            messages.append("Deleting regenerated junk")
        }

        if summary.moveToTrash.targetCount > 0 {
            messages.append("Moving review items to Trash")
        }

        if summary.toolCommand.targetCount > 0 {
            messages.append("Running supported tool cleanup")
        }

        if preflight.nonExecutableTargetCount > 0 {
            messages.append("Recording skipped cleanup targets")
        }

        messages.append("Cleanup completed")

        return messages.enumerated().map { index, message in
            let progress = Double(index + 1) / Double(messages.count)
            return (progress, message)
        }
    }

    func setSelection(for itemID: ScanItem.ID, isSelected: Bool) {
        guard let index = scanResult.items.firstIndex(where: { $0.id == itemID }) else {
            return
        }

        guard scanResult.items[index].cleanupAction != .informational else {
            return
        }

        scanResult.items[index].isSelected = isSelected
        cleanResult = nil
        invalidateCleanupCaches()
    }

    func selectDetails(for itemID: ScanItem.ID) {
        selectedItemID = itemID
    }

    func items(in category: CleanupCategory) -> [ScanItem] {
        visibleItems.filter { $0.category == category }
    }

    func totalReclaimable(in category: CleanupCategory) -> Int64 {
        items(in: category).reclaimableByteSize
    }

    func totalReclaimable(for scope: CleanerScanScope) -> Int64 {
        items(for: scope).reclaimableByteSize
    }

    func totalReclaimable(for filter: CleanerItemFilter) -> Int64 {
        items(for: filter).reclaimableByteSize
    }

    fileprivate func apply(progress: ScanProgress, scanID: UUID, scannedAt: Date) {
        guard activeScanID == scanID, isScanning else {
            return
        }

        let progressItems = progress.items.isEmpty ? scanResult.items : progress.items
        scanResult = ScanResult(
            scannedAt: scannedAt,
            items: progressItems,
            skippedPaths: progress.skippedPaths,
            permissionErrors: progress.permissionErrors,
            scannedPathCount: progress.scannedPathCount
        )
        invalidateCleanupCaches()
        ensureSelectedItemIsVisible()

        let issueSuffix = progress.permissionErrors.isEmpty ? "" : " with \(progress.permissionErrors.count) permission \(progress.permissionErrors.count == 1 ? "issue" : "issues")"
        if progress.scannedPathCount == 0, progress.currentPath == nil {
            statusText = "Preparing scan index\(issueSuffix)"
        } else if let currentPath = progress.currentPath {
            statusText = "Scanning \(scanStatusDescription(for: currentPath))\(issueSuffix)"
        } else {
            statusText = "Scanning folders\(issueSuffix)"
        }
    }

    fileprivate func finishScan(_ result: ScanResult, scanID: UUID) {
        guard activeScanID == scanID, isScanning else {
            return
        }

        activeScanID = nil
        workTask = nil
        scanResult = result
        selectedItemID = visibleItems.first?.id ?? scanResult.items.first?.id
        progress = 1
        runState = .scanCompleted
        statusText = scanCompletionStatus(for: result)
        preScanSnapshot = nil
        invalidateCleanupCaches()
    }

    private func scanCompletionStatus(for result: ScanResult) -> String {
        if !result.permissionErrors.isEmpty {
            return "Scan completed with \(result.permissionErrors.count) permission \(result.permissionErrors.count == 1 ? "issue" : "issues")"
        }

        if !result.skippedPaths.isEmpty {
            return "Scan completed with \(result.skippedPaths.count) skipped \(result.skippedPaths.count == 1 ? "path" : "paths")"
        }

        return "Scan completed"
    }

    private func rulesForCurrentScan(_ rules: [CleanupRule]) -> [CleanupRule] {
        if sidebarSelection == .scope(.largeFiles) {
            return rules.filter(isLargeOldFilesRule)
        }

        return rules.filter { !isLargeOldFilesRule($0) }
    }

    private func isLargeOldFilesRule(_ rule: CleanupRule) -> Bool {
        rule.displayName.localizedCaseInsensitiveContains("large old files")
    }

    private func scanStatusDescription(for url: URL) -> String {
        var displayURL = url.standardizedFileURL
        let lastComponent = displayURL.lastPathComponent

        if isOpaquePathComponent(lastComponent) {
            displayURL.deleteLastPathComponent()
        }

        let path = displayURL.path
        let homePath = homeDirectory.standardizedFileURL.path
        let displayPath: String
        if path == homePath {
            displayPath = "~"
        } else if path.hasPrefix(homePath + "/") {
            let relativePath = String(path.dropFirst(homePath.count + 1))
            displayPath = "~/" + abbreviated(relativePath)
        } else {
            displayPath = abbreviated(path)
        }

        return displayPath
    }

    private func abbreviated(_ path: String) -> String {
        let components = path.split(separator: "/", omittingEmptySubsequences: true).map(String.init)
        guard components.count > 4 else {
            return path
        }

        return ([components[0], "..."] + components.suffix(2)).joined(separator: "/")
    }

    private func isOpaquePathComponent(_ component: String) -> Bool {
        guard component.count >= 20 else {
            return false
        }

        let allowedCharacters = CharacterSet(charactersIn: "0123456789abcdefABCDEF-")
        return component.unicodeScalars.allSatisfy { allowedCharacters.contains($0) }
    }

    private func ensureSelectedItemIsVisible() {
        guard let selectedItemID, visibleItems.contains(where: { $0.id == selectedItemID }) else {
            selectedItemID = visibleItems.first?.id ?? scanResult.items.first?.id
            return
        }
    }

    private func items(for scope: CleanerScanScope) -> [ScanItem] {
        scanResult.items.filter { item in
            switch scope {
            case .system:
                isSystemMaintenanceItem(item)
            case .user:
                isPath(item.path, under: homeDirectory)
            case .applications:
                item.displayName.localizedCaseInsensitiveContains("application")
                    || item.displayName.localizedCaseInsensitiveContains("browser")
                    || item.displayName.localizedCaseInsensitiveContains("simulator")
                    || item.displayName.localizedCaseInsensitiveContains("xcode")
            case .largeFiles:
                item.displayName.localizedCaseInsensitiveContains("large old files")
                    || item.includedPaths.contains { max($0.byteSize, $0.allocatedSize) >= 1_000_000_000 }
            }
        }
    }

    private func items(for filter: CleanerItemFilter) -> [ScanItem] {
        switch filter {
        case .allItems:
            scanResult.items
        case .safeToClean:
            scanResult.items.filter { $0.risk == .safe && $0.category == .junk }
        case .reviewItems:
            scanResult.items.filter { $0.category == .unusedReview || $0.risk == .review || $0.risk == .high }
        }
    }

    private func isSystemMaintenanceItem(_ item: ScanItem) -> Bool {
        let path = item.path.standardizedFileURL.path.lowercased()
        return item.category == .junk
            && (
                path.contains("/library/caches")
                    || path.contains("/library/logs")
                    || path.hasPrefix("/private/tmp")
                    || path.hasPrefix("/var/tmp")
                    || path.contains("/.trash")
            )
    }

    private func isPath(_ url: URL, under root: URL) -> Bool {
        let path = url.standardizedFileURL.path
        let rootPath = root.standardizedFileURL.path
        return path == rootPath || path.hasPrefix(rootPath + "/")
    }

    private func applyCleanResult(_ result: CleanResult) {
        let successfulResults = result.itemResults.filter { $0.status == .removed || $0.status == .trashed }
        guard !successfulResults.isEmpty else {
            return
        }

        let successfulPaths = Set(successfulResults.map { $0.path.standardizedFileURL.path })
        let successfulCommandItemIDs = Set(successfulResults.map(\.itemID).filter { itemID in
            scanResult.items.contains { item in
                guard item.id == itemID else {
                    return false
                }

                if case .toolCommand = item.cleanupAction {
                    return true
                }

                return false
            }
        })

        scanResult.items = scanResult.items.compactMap { item in
            if successfulCommandItemIDs.contains(item.id) {
                return nil
            }

            if !item.includedPaths.isEmpty {
                let remainingPaths = item.includedPaths.filter { path in
                    !successfulPaths.contains(path.url.standardizedFileURL.path)
                }

                guard remainingPaths.count != item.includedPaths.count else {
                    return item
                }

                guard !remainingPaths.isEmpty else {
                    return nil
                }

                var updatedItem = item
                updatedItem.includedPaths = remainingPaths
                updatedItem.byteSize = remainingPaths.reduce(0) { $0 + $1.byteSize }
                updatedItem.allocatedSize = remainingPaths.reduce(0) { $0 + $1.allocatedSize }
                updatedItem.isSelected = false
                return updatedItem
            }

            if successfulPaths.contains(item.path.standardizedFileURL.path) {
                return nil
            }

            return item
        }

        if let selectedItemID, !scanResult.items.contains(where: { $0.id == selectedItemID }) {
            self.selectedItemID = visibleItems.first?.id ?? scanResult.items.first?.id
        }
        invalidateCleanupCaches()
    }

    private var cleanupSelectionItems: [ScanItem] {
        switch sidebarSelection {
        case .filter(.allItems):
            selectedItems
        case .filter, .scope:
            displayedSelectedItems
        case .utility, .settings:
            selectedItems
        }
    }

    private func snapshotForCancellationRestore() -> ScanStateSnapshot? {
        guard runState == .scanCompleted || runState == .cleanCompleted else {
            return nil
        }

        guard !scanResult.items.isEmpty || scanResult.scannedPathCount > 0 else {
            return nil
        }

        return ScanStateSnapshot(
            scanResult: scanResult,
            selectedItemID: selectedItemID,
            progress: progress,
            runState: runState
        )
    }

    private func invalidateCleanupCaches() {
        cleanupPlanCacheKey = []
        cleanupPlanCache = CleanupPlanner.makePlan(from: [])
        cleanupPreflightCacheKey = []
        cleanupPreflightCache = nil
    }
}

private struct ScanStateSnapshot {
    var scanResult: ScanResult
    var selectedItemID: ScanItem.ID?
    var progress: Double?
    var runState: CleanerRunState
}

@MainActor
private final class ScanProgressSink {
    weak var viewModel: ScanViewModel?
    let scanID: UUID
    let scannedAt: Date

    init(viewModel: ScanViewModel, scanID: UUID, scannedAt: Date) {
        self.viewModel = viewModel
        self.scanID = scanID
        self.scannedAt = scannedAt
    }

    func apply(_ progress: ScanProgress) {
        viewModel?.apply(progress: progress, scanID: scanID, scannedAt: scannedAt)
    }

    func finish(_ result: ScanResult) {
        viewModel?.finishScan(result, scanID: scanID)
    }
}
