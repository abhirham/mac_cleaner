import Foundation

enum CleanupPlanGroupKind: String, CaseIterable, Codable, Identifiable, Sendable {
    case permanentDelete = "Permanent Delete"
    case moveToTrash = "Move to Trash"
    case toolCommand = "Tool Command"
    case informational = "Informational"

    var id: String { rawValue }

    init(action: CleanupAction) {
        switch action {
        case .permanentDelete:
            self = .permanentDelete
        case .moveToTrash:
            self = .moveToTrash
        case .toolCommand:
            self = .toolCommand
        case .informational:
            self = .informational
        }
    }
}

enum CleanupPlanTargetSource: String, Codable, Sendable {
    case includedPath
    case itemPath
    case informational
}

struct CleanupPlanTarget: Identifiable, Hashable, Codable, Sendable {
    var id: UUID
    var itemID: UUID
    var displayName: String
    var url: URL
    var byteSize: Int64
    var allocatedSize: Int64
    var action: CleanupAction
    var category: CleanupCategory
    var risk: CleanupRiskLevel
    var source: CleanupPlanTargetSource

    init(
        id: UUID = UUID(),
        itemID: UUID,
        displayName: String,
        url: URL,
        byteSize: Int64,
        allocatedSize: Int64,
        action: CleanupAction,
        category: CleanupCategory = .junk,
        risk: CleanupRiskLevel = .safe,
        source: CleanupPlanTargetSource = .itemPath
    ) {
        self.id = id
        self.itemID = itemID
        self.displayName = displayName
        self.url = url
        self.byteSize = byteSize
        self.allocatedSize = allocatedSize
        self.action = action
        self.category = category
        self.risk = risk
        self.source = source
    }
}

struct CleanupPlanGroup: Identifiable, Hashable, Codable, Sendable {
    var kind: CleanupPlanGroupKind
    var targets: [CleanupPlanTarget]

    var id: CleanupPlanGroupKind { kind }

    var itemIDs: Set<UUID> {
        Set(targets.map(\.itemID))
    }

    var itemCount: Int {
        itemIDs.count
    }

    var targetCount: Int {
        targets.count
    }

    var byteSize: Int64 {
        targets.reduce(0) { $0 + $1.byteSize }
    }

    var allocatedSize: Int64 {
        targets.reduce(0) { $0 + $1.allocatedSize }
    }
}

struct CleanupPlanGroupSummary: Hashable, Codable, Sendable {
    var kind: CleanupPlanGroupKind
    var itemCount: Int
    var targetCount: Int
    var byteSize: Int64
    var allocatedSize: Int64

    static func empty(kind: CleanupPlanGroupKind) -> CleanupPlanGroupSummary {
        CleanupPlanGroupSummary(kind: kind, itemCount: 0, targetCount: 0, byteSize: 0, allocatedSize: 0)
    }
}

struct CleanupConfirmationSummary: Hashable, Codable, Sendable {
    var permanentDelete: CleanupPlanGroupSummary
    var moveToTrash: CleanupPlanGroupSummary
    var toolCommand: CleanupPlanGroupSummary
    var informational: CleanupPlanGroupSummary

    var selectedItemCount: Int {
        permanentDelete.itemCount + moveToTrash.itemCount + toolCommand.itemCount + informational.itemCount
    }

    var targetCount: Int {
        permanentDelete.targetCount + moveToTrash.targetCount + toolCommand.targetCount + informational.targetCount
    }

    var reclaimableBytes: Int64 {
        permanentDelete.allocatedSize + moveToTrash.allocatedSize + toolCommand.allocatedSize
    }
}

struct CleanupPlanSkippedItem: Identifiable, Hashable, Codable, Sendable {
    var id: UUID
    var itemID: UUID
    var displayName: String
    var path: URL
    var reason: String

    init(id: UUID = UUID(), itemID: UUID, displayName: String, path: URL, reason: String) {
        self.id = id
        self.itemID = itemID
        self.displayName = displayName
        self.path = path
        self.reason = reason
    }
}

struct CleanupPlan: Hashable, Codable, Sendable {
    var createdAt: Date
    var groups: [CleanupPlanGroup]
    var skippedItems: [CleanupPlanSkippedItem]

    init(createdAt: Date = .now, groups: [CleanupPlanGroup], skippedItems: [CleanupPlanSkippedItem] = []) {
        self.createdAt = createdAt
        self.groups = CleanupPlanGroupKind.allCases.map { kind in
            groups.first { $0.kind == kind } ?? CleanupPlanGroup(kind: kind, targets: [])
        }
        self.skippedItems = skippedItems
    }

    var targets: [CleanupPlanTarget] {
        groups.flatMap(\.targets)
    }

    var confirmationSummary: CleanupConfirmationSummary {
        CleanupConfirmationSummary(
            permanentDelete: summary(for: .permanentDelete),
            moveToTrash: summary(for: .moveToTrash),
            toolCommand: summary(for: .toolCommand),
            informational: summary(for: .informational)
        )
    }

    func group(for kind: CleanupPlanGroupKind) -> CleanupPlanGroup {
        groups.first { $0.kind == kind } ?? CleanupPlanGroup(kind: kind, targets: [])
    }

    private func summary(for kind: CleanupPlanGroupKind) -> CleanupPlanGroupSummary {
        guard let group = groups.first(where: { $0.kind == kind }) else {
            return .empty(kind: kind)
        }

        return CleanupPlanGroupSummary(
            kind: kind,
            itemCount: group.itemCount,
            targetCount: group.targetCount,
            byteSize: group.byteSize,
            allocatedSize: group.allocatedSize
        )
    }
}

struct CleanupPreflightBlockedTarget: Identifiable, Hashable, Codable, Sendable {
    var id: UUID
    var kind: CleanupPlanGroupKind
    var target: CleanupPlanTarget
    var reason: String

    init(
        id: UUID = UUID(),
        kind: CleanupPlanGroupKind,
        target: CleanupPlanTarget,
        reason: String
    ) {
        self.id = id
        self.kind = kind
        self.target = target
        self.reason = reason
    }
}

struct CleanupPreflight: Hashable, Codable, Sendable {
    var executablePlan: CleanupPlan
    var blockedTargets: [CleanupPreflightBlockedTarget]
    var plannerSkippedItems: [CleanupPlanSkippedItem]

    static func allowingAllTargets(in plan: CleanupPlan) -> CleanupPreflight {
        CleanupPreflight(
            executablePlan: plan,
            blockedTargets: [],
            plannerSkippedItems: plan.skippedItems
        )
    }

    var executableSummary: CleanupConfirmationSummary {
        executablePlan.confirmationSummary
    }

    var hasExecutableTargets: Bool {
        executableSummary.reclaimableBytes > 0
    }

    var nonExecutableItemCount: Int {
        Set(blockedTargets.map(\.target.itemID) + plannerSkippedItems.map(\.itemID)).count
    }

    var nonExecutableTargetCount: Int {
        blockedTargets.count + plannerSkippedItems.count
    }

    var nonExecutableAllocatedSize: Int64 {
        blockedTargets.reduce(0) { $0 + $1.target.allocatedSize }
    }
}

enum CleanupPlanner {
    static func makePlan(from items: [ScanItem], createdAt: Date = .now) -> CleanupPlan {
        var targetsByKind = Dictionary(uniqueKeysWithValues: CleanupPlanGroupKind.allCases.map { ($0, [CleanupPlanTarget]()) })
        var skippedItems: [CleanupPlanSkippedItem] = []

        for item in items where item.isSelected {
            let kind = CleanupPlanGroupKind(action: item.cleanupAction)
            let targets = targets(for: item)

            guard !targets.isEmpty else {
                skippedItems.append(CleanupPlanSkippedItem(
                    itemID: item.id,
                    displayName: item.displayName,
                    path: item.path,
                    reason: "No concrete cleanup targets were found for this selected item."
                ))
                continue
            }

            targetsByKind[kind, default: []].append(contentsOf: targets)
        }

        let groups = CleanupPlanGroupKind.allCases.map { kind in
            CleanupPlanGroup(kind: kind, targets: targetsByKind[kind, default: []])
        }
        return CleanupPlan(createdAt: createdAt, groups: groups, skippedItems: skippedItems)
    }

    private static func targets(for item: ScanItem) -> [CleanupPlanTarget] {
        let action = item.cleanupAction

        if case .toolCommand = action {
            guard item.allocatedSize > 0 || item.byteSize > 0 else {
                return []
            }

            return [
                CleanupPlanTarget(
                    itemID: item.id,
                    displayName: item.displayName,
                    url: item.path,
                    byteSize: item.byteSize,
                    allocatedSize: item.allocatedSize,
                    action: action,
                    category: item.category,
                    risk: item.risk,
                    source: .itemPath
                )
            ]
        }

        if !item.includedPaths.isEmpty {
            return item.includedPaths.map { path in
                CleanupPlanTarget(
                    itemID: item.id,
                    displayName: item.displayName,
                    url: path.url,
                    byteSize: path.byteSize,
                    allocatedSize: path.allocatedSize,
                    action: action,
                    category: item.category,
                    risk: item.risk,
                    source: .includedPath
                )
            }
        }

        if action == .informational {
            return [
                CleanupPlanTarget(
                    itemID: item.id,
                    displayName: item.displayName,
                    url: item.path,
                    byteSize: 0,
                    allocatedSize: 0,
                    action: action,
                    category: item.category,
                    risk: item.risk,
                    source: .informational
                )
            ]
        }

        guard item.allocatedSize > 0 || item.byteSize > 0 else {
            return []
        }

        return [
            CleanupPlanTarget(
                itemID: item.id,
                displayName: item.displayName,
                url: item.path,
                byteSize: item.byteSize,
                allocatedSize: item.allocatedSize,
                action: action,
                category: item.category,
                risk: item.risk,
                source: .itemPath
            )
        ]
    }
}

struct CleanupExecutorRunner: Sendable {
    private var executeOperation: @Sendable (CleanupPlan) async -> CleanResult
    private var canExecuteOperation: @Sendable (CleanupPlan) -> Bool
    private var preflightOperation: @Sendable (CleanupPlan) -> CleanupPreflight

    init(
        execute: @escaping @Sendable (CleanupPlan) async -> CleanResult,
        canExecute: @escaping @Sendable (CleanupPlan) -> Bool,
        preflight: (@Sendable (CleanupPlan) -> CleanupPreflight)? = nil
    ) {
        self.executeOperation = execute
        self.canExecuteOperation = canExecute
        self.preflightOperation = preflight ?? { plan in
            CleanupPreflight.allowingAllTargets(in: plan)
        }
    }

    func execute(_ plan: CleanupPlan) async -> CleanResult {
        await executeOperation(plan)
    }

    func canExecute(_ plan: CleanupPlan) -> Bool {
        canExecuteOperation(plan)
    }

    func preflight(_ plan: CleanupPlan) -> CleanupPreflight {
        preflightOperation(plan)
    }
}

enum MockCleanupOutcome: Hashable, Sendable {
    case succeeded
    case skipped(String)
    case failed(String)
}

struct MockCleanupExecutor: Sendable {
    var outcomesByURL: [URL: MockCleanupOutcome]
    var defaultOutcome: MockCleanupOutcome

    init(outcomesByURL: [URL: MockCleanupOutcome] = [:], defaultOutcome: MockCleanupOutcome = .succeeded) {
        self.outcomesByURL = outcomesByURL
        self.defaultOutcome = defaultOutcome
    }

    var runner: CleanupExecutorRunner {
        CleanupExecutorRunner(
            execute: { plan in
                await execute(plan)
            },
            canExecute: { plan in
                !plan.targets.isEmpty
            }
        )
    }

    func execute(_ plan: CleanupPlan, startedAt: Date = .now, finishedAt: Date = .now) async -> CleanResult {
        var itemResults: [CleanItemResult] = []

        for group in plan.groups {
            for target in group.targets {
                itemResults.append(result(for: target, in: group.kind))
            }
        }

        for skippedItem in plan.skippedItems {
            itemResults.append(CleanItemResult(
                itemID: skippedItem.itemID,
                displayName: skippedItem.displayName,
                path: skippedItem.path,
                status: .skipped,
                reclaimedBytes: 0,
                message: skippedItem.reason
            ))
        }

        return CleanResult(startedAt: startedAt, finishedAt: finishedAt, itemResults: itemResults)
    }

    private func result(for target: CleanupPlanTarget, in kind: CleanupPlanGroupKind) -> CleanItemResult {
        let outcome = outcomesByURL[target.url.standardizedFileURL] ?? outcomesByURL[target.url] ?? defaultOutcome

        switch (kind, outcome) {
        case (.informational, _):
            return CleanItemResult(
                itemID: target.itemID,
                displayName: target.displayName,
                path: target.url,
                status: .skipped,
                reclaimedBytes: 0,
                message: "Informational items are not cleaned."
            )
        case (_, .succeeded):
            return CleanItemResult(
                itemID: target.itemID,
                displayName: target.displayName,
                path: target.url,
                status: successStatus(for: kind),
                reclaimedBytes: target.allocatedSize
            )
        case (_, .skipped(let message)):
            return CleanItemResult(
                itemID: target.itemID,
                displayName: target.displayName,
                path: target.url,
                status: .skipped,
                reclaimedBytes: 0,
                message: message
            )
        case (_, .failed(let message)):
            return CleanItemResult(
                itemID: target.itemID,
                displayName: target.displayName,
                path: target.url,
                status: .failed,
                reclaimedBytes: 0,
                message: message
            )
        }
    }

    private func successStatus(for kind: CleanupPlanGroupKind) -> CleanItemStatus {
        switch kind {
        case .permanentDelete, .toolCommand:
            .removed
        case .moveToTrash:
            .trashed
        case .informational:
            .skipped
        }
    }
}

enum CleanupExecutionMode: String, Codable, Sendable {
    case dryRun
    case commit
}

struct CleanupSafetyPolicy: Hashable, Sendable {
    var allowedPermanentDeleteRoots: [URL]
    var allowedTrashRoots: [URL]
    var allowedToolCommandRoots: [URL]

    var allowedExecutionRoots: [URL] {
        Self.deduplicate(allowedPermanentDeleteRoots + allowedTrashRoots + allowedToolCommandRoots)
    }

    init(allowedExecutionRoots: [URL]) {
        let roots = Self.sanitized(allowedExecutionRoots)
        self.allowedPermanentDeleteRoots = roots
        self.allowedTrashRoots = roots
        self.allowedToolCommandRoots = roots
    }

    init(
        permanentDeleteRoots: [URL],
        trashRoots: [URL],
        toolCommandRoots: [URL]
    ) {
        self.allowedPermanentDeleteRoots = Self.sanitized(permanentDeleteRoots)
        self.allowedTrashRoots = Self.sanitized(trashRoots)
        self.allowedToolCommandRoots = Self.sanitized(toolCommandRoots)
    }

    static func fixtureOnly(allowedRoots: [URL]) -> CleanupSafetyPolicy {
        CleanupSafetyPolicy(allowedExecutionRoots: allowedRoots)
    }

    static func defaultUserPolicy(
        homeDirectory: URL = FileManager.default.homeDirectoryForCurrentUser,
        temporaryDirectory: URL = FileManager.default.temporaryDirectory
    ) -> CleanupSafetyPolicy {
        let rules = ScanRuleCatalog.defaultRules(
            homeDirectory: homeDirectory,
            temporaryDirectory: temporaryDirectory
        )
        return policy(from: rules, extraRoots: rootsFromEnvironment())
    }

    static func policy(from rules: [CleanupRule], extraRoots: [URL] = []) -> CleanupSafetyPolicy {
        var permanentDeleteRoots: [URL] = []
        var trashRoots: [URL] = []
        var toolCommandRoots: [URL] = []

        for rule in rules {
            switch rule.cleanupAction {
            case .permanentDelete where rule.category == .junk && rule.risk == .safe:
                permanentDeleteRoots.append(contentsOf: rule.pathRoots)
            case .moveToTrash where rule.category == .unusedReview && (rule.risk == .review || rule.risk == .high):
                trashRoots.append(contentsOf: rule.pathRoots)
            case .toolCommand(_) where rule.category == .junk && rule.risk == .safe:
                toolCommandRoots.append(contentsOf: rule.pathRoots)
            case .permanentDelete, .moveToTrash, .toolCommand(_), .informational:
                continue
            }
        }

        permanentDeleteRoots.append(contentsOf: extraRoots)
        trashRoots.append(contentsOf: extraRoots)
        toolCommandRoots.append(contentsOf: extraRoots)

        return CleanupSafetyPolicy(
            permanentDeleteRoots: permanentDeleteRoots,
            trashRoots: trashRoots,
            toolCommandRoots: toolCommandRoots
        )
    }

    static func rootsFromEnvironment(_ environment: [String: String] = ProcessInfo.processInfo.environment) -> [URL] {
        guard let rawValue = environment["MAC_CLEANER_ALLOWED_CLEANUP_ROOTS"], !rawValue.isEmpty else {
            return []
        }

        return rawValue
            .split(separator: ":", omittingEmptySubsequences: true)
            .map { URL(filePath: String($0), directoryHint: .isDirectory).standardizedFileURL }
    }

    func allows(_ url: URL, for kind: CleanupPlanGroupKind) -> Bool {
        switch kind {
        case .permanentDelete:
            contains(url, underAny: allowedPermanentDeleteRoots)
        case .moveToTrash:
            contains(url, underAny: allowedTrashRoots)
        case .toolCommand:
            contains(url, underAny: allowedToolCommandRoots)
        case .informational:
            false
        }
    }

    func allows(_ url: URL) -> Bool {
        contains(url, underAny: allowedExecutionRoots)
    }

    private func contains(_ url: URL, underAny roots: [URL]) -> Bool {
        let path = url.standardizedFileURL.path
        return roots.contains { root in
            let rootPath = root.path
            guard rootPath != "/" else {
                return false
            }
            return path == rootPath || path.hasPrefix(rootPath + "/")
        }
    }

    private static func sanitized(_ roots: [URL]) -> [URL] {
        deduplicate(roots.map(\.standardizedFileURL).filter { root in
            let path = root.path
            return !path.isEmpty && path != "/"
        })
    }

    private static func deduplicate(_ roots: [URL]) -> [URL] {
        var seen: Set<String> = []
        var deduplicated: [URL] = []

        for root in roots.map(\.standardizedFileURL).sorted(by: { $0.path < $1.path }) {
            guard seen.insert(root.path).inserted else {
                continue
            }
            deduplicated.append(root)
        }

        return deduplicated
    }
}

enum CleanupToolCommandExecution: Equatable, Sendable {
    case disabled
    case enabled
}

struct CleanupCommandOutput: Hashable, Sendable {
    var terminationStatus: Int32
    var standardOutput: String
    var standardError: String
}

enum CleanupCommandError: LocalizedError {
    case nonZeroExit(displayName: String, status: Int32, message: String)

    var errorDescription: String? {
        switch self {
        case .nonZeroExit(let displayName, let status, let message):
            if message.isEmpty {
                return "\(displayName) exited with status \(status)."
            }

            return "\(displayName) exited with status \(status): \(message)"
        }
    }
}

struct CleanupCommandRunner: Sendable {
    private var runOperation: @Sendable (ToolCommand) async throws -> CleanupCommandOutput

    init(run: @escaping @Sendable (ToolCommand) async throws -> CleanupCommandOutput) {
        self.runOperation = run
    }

    func run(_ command: ToolCommand) async throws -> CleanupCommandOutput {
        try await runOperation(command)
    }

    static let live = CleanupCommandRunner { command in
        try await Task.detached(priority: .utility) {
            let process = Process()
            process.executableURL = URL(filePath: command.executablePath)
            process.arguments = command.arguments

            let standardOutput = Pipe()
            let standardError = Pipe()
            process.standardOutput = standardOutput
            process.standardError = standardError

            try process.run()
            process.waitUntilExit()

            let outputData = standardOutput.fileHandleForReading.readDataToEndOfFile()
            let errorData = standardError.fileHandleForReading.readDataToEndOfFile()
            let output = String(data: outputData, encoding: .utf8) ?? ""
            let error = String(data: errorData, encoding: .utf8) ?? ""
            let result = CleanupCommandOutput(
                terminationStatus: process.terminationStatus,
                standardOutput: output,
                standardError: error
            )

            guard process.terminationStatus == 0 else {
                let message = error.isEmpty ? output : error
                throw CleanupCommandError.nonZeroExit(
                    displayName: command.displayName,
                    status: process.terminationStatus,
                    message: message.trimmingCharacters(in: .whitespacesAndNewlines)
                )
            }

            return result
        }.value
    }
}

struct CleanupFileSystem: Sendable {
    var fileExists: @Sendable (URL) -> Bool
    var isDirectory: @Sendable (URL) throws -> Bool
    var isSymbolicLink: @Sendable (URL) throws -> Bool
    var removeItem: @Sendable (URL) throws -> Void
    var trashItem: @Sendable (URL) throws -> URL

    static let live = CleanupFileSystem(
        fileExists: { url in
            FileManager.default.fileExists(atPath: url.path)
        },
        isDirectory: { url in
            let values = try url.resourceValues(forKeys: [.isDirectoryKey])
            return values.isDirectory ?? false
        },
        isSymbolicLink: { url in
            let values = try url.resourceValues(forKeys: [.isSymbolicLinkKey])
            return values.isSymbolicLink ?? false
        },
        removeItem: { url in
            try FileManager.default.removeItem(at: url)
        },
        trashItem: { url in
            var resultingURL: NSURL?
            try FileManager.default.trashItem(at: url, resultingItemURL: &resultingURL)
            return (resultingURL as URL?) ?? url
        }
    )

    static func fixtureTrash(at trashDirectory: URL) -> CleanupFileSystem {
        let trashDirectory = trashDirectory.standardizedFileURL

        return CleanupFileSystem(
            fileExists: { url in
                FileManager.default.fileExists(atPath: url.path)
            },
            isDirectory: { url in
                let values = try url.resourceValues(forKeys: [.isDirectoryKey])
                return values.isDirectory ?? false
            },
            isSymbolicLink: { url in
                let values = try url.resourceValues(forKeys: [.isSymbolicLinkKey])
                return values.isSymbolicLink ?? false
            },
            removeItem: { url in
                try FileManager.default.removeItem(at: url)
            },
            trashItem: { url in
                try FileManager.default.createDirectory(at: trashDirectory, withIntermediateDirectories: true)
                let baseDestination = trashDirectory.appending(path: url.lastPathComponent)
                let destination = uniqueDestination(for: baseDestination)
                try FileManager.default.moveItem(at: url, to: destination)
                return destination
            }
        )
    }

    private static func uniqueDestination(for url: URL) -> URL {
        guard FileManager.default.fileExists(atPath: url.path) else {
            return url
        }

        let parent = url.deletingLastPathComponent()
        let stem = url.deletingPathExtension().lastPathComponent
        let pathExtension = url.pathExtension
        let uniqueName = pathExtension.isEmpty
            ? "\(stem)-\(UUID().uuidString)"
            : "\(stem)-\(UUID().uuidString).\(pathExtension)"
        return parent.appending(path: uniqueName)
    }
}

struct FileCleanupExecutor: Sendable {
    var mode: CleanupExecutionMode
    var safetyPolicy: CleanupSafetyPolicy
    var toolCommandExecution: CleanupToolCommandExecution
    var fileSystem: CleanupFileSystem
    var commandRunner: CleanupCommandRunner
    var dateProvider: @Sendable () -> Date

    init(
        mode: CleanupExecutionMode,
        safetyPolicy: CleanupSafetyPolicy,
        toolCommandExecution: CleanupToolCommandExecution = .disabled,
        fileSystem: CleanupFileSystem = .live,
        commandRunner: CleanupCommandRunner = .live,
        dateProvider: @escaping @Sendable () -> Date = { Date() }
    ) {
        self.mode = mode
        self.safetyPolicy = safetyPolicy
        self.toolCommandExecution = toolCommandExecution
        self.fileSystem = fileSystem
        self.commandRunner = commandRunner
        self.dateProvider = dateProvider
    }

    static func appDefault(
        homeDirectory: URL = FileManager.default.homeDirectoryForCurrentUser,
        temporaryDirectory: URL = FileManager.default.temporaryDirectory
    ) -> FileCleanupExecutor {
        FileCleanupExecutor(
            mode: .commit,
            safetyPolicy: .defaultUserPolicy(
                homeDirectory: homeDirectory,
                temporaryDirectory: temporaryDirectory
            ),
            fileSystem: .live
        )
    }

    var runner: CleanupExecutorRunner {
        CleanupExecutorRunner(
            execute: { plan in
                await execute(plan)
            },
            canExecute: { plan in
                canExecute(plan)
            },
            preflight: { plan in
                preflight(plan)
            }
        )
    }

    func canExecute(_ plan: CleanupPlan) -> Bool {
        plan.groups.contains { group in
            group.targets.contains { target in
                validationMessage(for: target, in: group.kind) == nil
            }
        }
    }

    func preflight(_ plan: CleanupPlan) -> CleanupPreflight {
        var executableGroups: [CleanupPlanGroup] = []
        var blockedTargets: [CleanupPreflightBlockedTarget] = []

        for group in plan.groups {
            var executableTargets: [CleanupPlanTarget] = []

            for target in group.targets {
                if let message = validationMessage(for: target, in: group.kind) {
                    blockedTargets.append(CleanupPreflightBlockedTarget(
                        kind: group.kind,
                        target: target,
                        reason: message
                    ))
                } else {
                    executableTargets.append(target)
                }
            }

            executableGroups.append(CleanupPlanGroup(kind: group.kind, targets: executableTargets))
        }

        return CleanupPreflight(
            executablePlan: CleanupPlan(createdAt: plan.createdAt, groups: executableGroups),
            blockedTargets: blockedTargets,
            plannerSkippedItems: plan.skippedItems
        )
    }

    func execute(_ plan: CleanupPlan) async -> CleanResult {
        let startedAt = dateProvider()
        var itemResults: [CleanItemResult] = []
        var logEntries: [CleanupExecutionLogEntry] = []

        for group in plan.groups {
            for target in group.targets {
                let outcome = await execute(target, in: group.kind)
                itemResults.append(outcome.result)
                logEntries.append(outcome.logEntry)
            }
        }

        for skippedItem in plan.skippedItems {
            let message = skippedItem.reason
            itemResults.append(CleanItemResult(
                itemID: skippedItem.itemID,
                displayName: skippedItem.displayName,
                path: skippedItem.path,
                status: .skipped,
                reclaimedBytes: 0,
                message: message
            ))
            logEntries.append(log(action: "skip", path: skippedItem.path, message: message))
        }

        return CleanResult(
            startedAt: startedAt,
            finishedAt: dateProvider(),
            itemResults: itemResults,
            logEntries: logEntries
        )
    }

    private func execute(
        _ target: CleanupPlanTarget,
        in kind: CleanupPlanGroupKind
    ) async -> (result: CleanItemResult, logEntry: CleanupExecutionLogEntry) {
        if let message = validationMessage(for: target, in: kind) {
            return skipped(target, action: "skip", message: message)
        }

        guard fileSystem.fileExists(target.url) else {
            return skipped(target, action: actionName(for: kind), message: "Target no longer exists.")
        }

        do {
            if try fileSystem.isSymbolicLink(target.url) {
                return skipped(target, action: actionName(for: kind), message: "Symbolic links are not cleaned.")
            }

            switch kind {
            case .permanentDelete:
                guard try !fileSystem.isDirectory(target.url) else {
                    return skipped(target, action: "permanent-delete", message: "Permanent delete is limited to individual regenerated files.")
                }

                if mode == .dryRun {
                    return skipped(target, action: "permanent-delete", message: "Dry run: would permanently delete this regenerated junk file.", isDryRun: true)
                }

                try fileSystem.removeItem(target.url)
                return succeeded(target, status: .removed, action: "permanent-delete", message: "Permanently deleted regenerated junk.")

            case .moveToTrash:
                if mode == .dryRun {
                    return skipped(target, action: "move-to-trash", message: "Dry run: would move this review item to Trash.", isDryRun: true)
                }

                let trashedURL = try fileSystem.trashItem(target.url)
                return succeeded(target, status: .trashed, action: "move-to-trash", message: "Moved to Trash: \(trashedURL.path(percentEncoded: false))")

            case .toolCommand:
                guard case .toolCommand(let command) = target.action else {
                    return skipped(target, action: "tool-command", message: "Cleanup action does not match its confirmation group.")
                }

                if mode == .dryRun {
                    return skipped(target, action: "tool-command", message: "Dry run: would run \(command.displayName).", isDryRun: true)
                }

                let output = try await commandRunner.run(command)
                let message = commandSuccessMessage(for: command, output: output)
                return succeeded(target, status: .removed, action: "tool-command", message: message)

            case .informational:
                return skipped(target, action: actionName(for: kind), message: validationMessage(for: target, in: kind) ?? "This target is not executable.")
            }
        } catch {
            return failed(target, action: actionName(for: kind), message: error.localizedDescription)
        }
    }

    private func validationMessage(for target: CleanupPlanTarget, in kind: CleanupPlanGroupKind) -> String? {
        if let expectedAction = action(for: kind) {
            guard target.action == expectedAction else {
                return "Cleanup action does not match its confirmation group."
            }
        }

        switch kind {
        case .permanentDelete:
            guard safetyPolicy.allows(target.url, for: kind) else {
                return "Cleanup outside allowed permanent-delete roots is disabled."
            }
            guard target.source == .includedPath else {
                return "Permanent delete requires concrete file targets from the scanner."
            }
            guard target.category == .junk, target.risk == .safe, target.action == .permanentDelete else {
                return "Permanent delete is limited to selected safe junk."
            }
            guard isRegeneratedJunk(target) else {
                return "Permanent delete is limited to regenerated caches, temp files, logs, and tool caches."
            }
            return nil

        case .moveToTrash:
            guard safetyPolicy.allows(target.url, for: kind) else {
                return "Cleanup outside allowed Trash roots is disabled."
            }
            guard target.category == .unusedReview, target.action == .moveToTrash else {
                return "Only review items are moved to Trash."
            }
            guard target.risk == .review || target.risk == .high else {
                return "Only review-risk items are moved to Trash."
            }
            return nil

        case .toolCommand:
            guard toolCommandExecution == .enabled else {
                return "Tool-command cleanup is disabled in this build."
            }
            guard safetyPolicy.allows(target.url, for: kind) else {
                return "Tool cleanup outside allowed command roots is disabled."
            }
            guard target.category == .junk, target.risk == .safe else {
                return "Tool cleanup is limited to selected safe junk."
            }
            guard case .toolCommand(let command) = target.action else {
                return "Cleanup action does not match its confirmation group."
            }
            guard isSupportedToolCommand(command) else {
                return "This tool command is not supported by Mac Cleaner."
            }
            return nil

        case .informational:
            return "Informational items are not cleaned."
        }
    }

    private func isRegeneratedJunk(_ target: CleanupPlanTarget) -> Bool {
        let displayName = target.displayName.lowercased()
        let path = target.url.standardizedFileURL.path.lowercased()
        let signals = [
            "cache",
            "caches",
            "temporary",
            "/tmp",
            "/temp",
            "log",
            "logs",
            "deriveddata",
            "homebrew",
            "npm",
            "pip",
            "cocoapods",
            "swiftpm",
            "yarn",
            "pnpm",
            "go-build",
            "gradle",
            "xcode"
        ]

        return signals.contains { displayName.contains($0) || path.contains($0) }
    }

    private func isSupportedToolCommand(_ command: ToolCommand) -> Bool {
        let executablePath = URL(filePath: command.executablePath).standardizedFileURL.path
        let supportedBrewPaths = [
            "/opt/homebrew/bin/brew",
            "/usr/local/bin/brew"
        ]

        return supportedBrewPaths.contains(executablePath) && command.arguments == ["cleanup"]
    }

    private func commandSuccessMessage(for command: ToolCommand, output: CleanupCommandOutput) -> String {
        let trimmedOutput = output.standardOutput.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmedOutput.isEmpty {
            return "Ran \(command.displayName)."
        }

        return "Ran \(command.displayName): \(trimmedOutput)"
    }

    private func action(for kind: CleanupPlanGroupKind) -> CleanupAction? {
        switch kind {
        case .permanentDelete:
            .permanentDelete
        case .moveToTrash:
            .moveToTrash
        case .toolCommand, .informational:
            nil
        }
    }

    private func actionName(for kind: CleanupPlanGroupKind) -> String {
        switch kind {
        case .permanentDelete:
            "permanent-delete"
        case .moveToTrash:
            "move-to-trash"
        case .toolCommand:
            "tool-command"
        case .informational:
            "informational"
        }
    }

    private func succeeded(
        _ target: CleanupPlanTarget,
        status: CleanItemStatus,
        action: String,
        message: String
    ) -> (result: CleanItemResult, logEntry: CleanupExecutionLogEntry) {
        (
            CleanItemResult(
                itemID: target.itemID,
                displayName: target.displayName,
                path: target.url,
                status: status,
                reclaimedBytes: target.allocatedSize,
                message: message
            ),
            log(action: action, path: target.url, message: message)
        )
    }

    private func skipped(
        _ target: CleanupPlanTarget,
        action: String,
        message: String,
        isDryRun: Bool = false
    ) -> (result: CleanItemResult, logEntry: CleanupExecutionLogEntry) {
        (
            CleanItemResult(
                itemID: target.itemID,
                displayName: target.displayName,
                path: target.url,
                status: .skipped,
                reclaimedBytes: 0,
                message: message
            ),
            log(action: action, path: target.url, message: message, isDryRun: isDryRun)
        )
    }

    private func failed(
        _ target: CleanupPlanTarget,
        action: String,
        message: String
    ) -> (result: CleanItemResult, logEntry: CleanupExecutionLogEntry) {
        (
            CleanItemResult(
                itemID: target.itemID,
                displayName: target.displayName,
                path: target.url,
                status: .failed,
                reclaimedBytes: 0,
                message: message
            ),
            log(action: action, path: target.url, message: message)
        )
    }

    private func log(action: String, path: URL, message: String, isDryRun: Bool? = nil) -> CleanupExecutionLogEntry {
        CleanupExecutionLogEntry(
            action: action,
            path: path,
            message: message,
            isDryRun: isDryRun ?? (mode == .dryRun)
        )
    }
}
