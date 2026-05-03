import Foundation

struct ScanProgress: Hashable, Sendable {
    var scannedPathCount: Int = 0
    var currentPath: URL?
    var items: [ScanItem] = []
    var skippedPaths: [SkippedPath] = []
    var permissionErrors: [PermissionIssue] = []
}

enum AsyncFileScanner {
    typealias ProgressHandler = @Sendable (ScanProgress) async -> Void

    static func scan(
        roots: [URL],
        rules: [CleanupRule],
        referenceDate: Date = .now,
        activeApplicationBundleIDs: Set<String> = [],
        progress: ProgressHandler? = nil
    ) async -> ScanResult {
        let operation = ScanOperation(
            roots: roots,
            rules: rules,
            referenceDate: referenceDate,
            activeApplicationBundleIDs: activeApplicationBundleIDs,
            progress: progress
        )
        let task = Task.detached(priority: .utility) {
            await operation.run()
        }

        return await withTaskCancellationHandler {
            await task.value
        } onCancel: {
            task.cancel()
        }
    }
}

enum ScannerTraversalIssueClassifier {
    static let systemManagedTemporaryContainerReason = "System-managed temporary container is skipped because macOS or another app owns it."

    static func isSystemManagedTemporaryContainer(_ url: URL) -> Bool {
        let path = url.standardizedFileURL.path
        guard path.hasPrefix("/private/var/folders/") || path.hasPrefix("/var/folders/") else {
            return false
        }

        let components = url.standardizedFileURL.pathComponents
        guard let temporaryRootIndex = components.lastIndex(of: "T"),
              components.indices.contains(temporaryRootIndex + 1) else {
            return false
        }

        return components[(temporaryRootIndex + 1)...].contains("TemporaryItems")
    }
}

private struct ScanOperation: Sendable {
    var roots: [URL]
    var rules: [CleanupRule]
    var referenceDate: Date
    var activeApplicationBundleIDs: Set<String>
    var progress: AsyncFileScanner.ProgressHandler?

    func run() async -> ScanResult {
        let fileManager = FileManager.default
        await progress?(Self.progressSnapshot(
                scannedPathCount: 0,
                currentPath: nil,
                aggregates: nil,
                skippedPaths: [],
                permissionErrors: []
            ))

        let installedApplications = InstalledApplicationIndex.make(fileManager: fileManager, rules: rules)
        let activeBrowserSkips = Self.activeBrowserSkips(for: rules, activeApplicationBundleIDs: activeApplicationBundleIDs)
        let skippedRuleIndexes = Set(activeBrowserSkips.map(\.ruleIndex))
        let skippedRoots = activeBrowserSkips.map(\.root)
        let effectiveRoots = Self.effectiveScanRoots(requestedRoots: roots, rules: rules, excludedRoots: skippedRoots)
        let pruningPolicy = RequiredOnlyDirectoryPruningPolicy(
            rules: rules,
            skippedRuleIndexes: skippedRuleIndexes,
            installedApplications: installedApplications
        )

        var aggregates: [AggregationKey: ItemAggregate] = [:]
        var claimedDirectories: [ClaimedDirectory] = []
        var skippedPaths = activeBrowserSkips.map { skip in
            SkippedPath(url: skip.root, reason: skip.reason)
        }
        var permissionErrors: [PermissionIssue] = []
        var scannedPathCount = 0
        var lastReportedPathCount = 0

        if let firstRoot = effectiveRoots.first {
            await progress?(Self.progressSnapshot(
                scannedPathCount: 0,
                currentPath: firstRoot,
                aggregates: nil,
                skippedPaths: skippedPaths,
                permissionErrors: permissionErrors
            ))
        }

        for root in effectiveRoots {
            if Task.isCancelled {
                break
            }

            await progress?(Self.progressSnapshot(
                scannedPathCount: scannedPathCount,
                currentPath: root,
                aggregates: nil,
                skippedPaths: skippedPaths,
                permissionErrors: permissionErrors
            ))

            guard let rootResource = Self.resourceValues(
                for: root,
                skippedPaths: &skippedPaths,
                permissionErrors: &permissionErrors
            ) else {
                continue
            }

            if rootResource.isDirectory {
                if Self.isUnderAnySkippedRoot(rootResource.url, skippedRoots: skippedRoots) {
                    continue
                }

                if pruningPolicy.shouldPrune(rootResource.url) {
                    continue
                }
            }

            let shouldStop = process(
                rootResource,
                installedApplications: installedApplications,
                skippedRuleIndexes: skippedRuleIndexes,
                skippedRoots: skippedRoots,
                aggregates: &aggregates,
                claimedDirectories: &claimedDirectories,
                skippedPaths: &skippedPaths,
                scannedPathCount: &scannedPathCount
            )
            if shouldStop {
                break
            }
            if scannedPathCount != lastReportedPathCount {
                lastReportedPathCount = scannedPathCount
                await progress?(Self.progressSnapshot(
                    scannedPathCount: scannedPathCount,
                    currentPath: rootResource.url,
                    aggregates: shouldReportProgressItems(scannedPathCount) ? aggregates : nil,
                    skippedPaths: skippedPaths,
                    permissionErrors: permissionErrors
                ))
            }

            guard rootResource.isDirectory, !rootResource.isSymbolicLink else {
                continue
            }

            guard let enumerator = fileManager.enumerator(
                at: root,
                includingPropertiesForKeys: Array(Self.resourceKeys),
                options: [],
                errorHandler: { url, error in
                    Self.recordTraversalError(error, url: url, skippedPaths: &skippedPaths, permissionErrors: &permissionErrors)
                    return true
                }
            ) else {
                skippedPaths.append(SkippedPath(url: root, reason: "Unable to enumerate this folder."))
                continue
            }

            while let url = enumerator.nextObject() as? URL {
                if Task.isCancelled {
                    skippedPaths.append(SkippedPath(url: url, reason: "Scan cancelled."))
                    break
                }

                guard let resource = Self.resourceValues(
                    for: url,
                    skippedPaths: &skippedPaths,
                    permissionErrors: &permissionErrors
                ) else {
                    continue
                }

                if resource.isSymbolicLink {
                    if resource.isDirectory {
                        enumerator.skipDescendants()
                    }

                    let shouldStop = process(
                        resource,
                        installedApplications: installedApplications,
                        skippedRuleIndexes: skippedRuleIndexes,
                        skippedRoots: skippedRoots,
                        aggregates: &aggregates,
                        claimedDirectories: &claimedDirectories,
                        skippedPaths: &skippedPaths,
                        scannedPathCount: &scannedPathCount
                    )
                    if shouldStop {
                        break
                    }
                    continue
                }

                if Self.isUnderAnySkippedRoot(resource.url, skippedRoots: skippedRoots) {
                    if resource.isDirectory {
                        enumerator.skipDescendants()
                    }
                    continue
                }

                if resource.isDirectory, pruningPolicy.shouldPrune(resource.url) {
                    enumerator.skipDescendants()
                    continue
                }

                let shouldStop = process(
                    resource,
                    installedApplications: installedApplications,
                    skippedRuleIndexes: skippedRuleIndexes,
                    skippedRoots: skippedRoots,
                    aggregates: &aggregates,
                    claimedDirectories: &claimedDirectories,
                    skippedPaths: &skippedPaths,
                    scannedPathCount: &scannedPathCount
                )
                if shouldStop {
                    break
                }
                if shouldReportPathProgress(scannedPathCount, lastReportedPathCount: lastReportedPathCount) {
                    lastReportedPathCount = scannedPathCount
                    await progress?(Self.progressSnapshot(
                        scannedPathCount: scannedPathCount,
                        currentPath: resource.url,
                        aggregates: shouldReportProgressItems(scannedPathCount) ? aggregates : nil,
                        skippedPaths: skippedPaths,
                        permissionErrors: permissionErrors
                    ))
                }
            }
        }

        var items = aggregates.values.map { aggregate in
            aggregate.makeScanItem()
        }
        items.append(contentsOf: Self.syntheticItems(for: rules, existingItems: items, fileManager: fileManager))
        items.sort(using: ScanItemSortComparator())

        await progress?(Self.progressSnapshot(
            scannedPathCount: scannedPathCount,
            currentPath: nil,
            aggregates: aggregates,
            skippedPaths: skippedPaths,
            permissionErrors: permissionErrors
        ))

        return ScanResult(
            scannedAt: referenceDate,
            items: items,
            skippedPaths: Self.deduplicatedSkippedPaths(skippedPaths),
            permissionErrors: Self.deduplicatedPermissionErrors(permissionErrors),
            scannedPathCount: scannedPathCount
        )
    }

    private func process(
        _ resource: FileResourceValues,
        installedApplications: InstalledApplicationIndex,
        skippedRuleIndexes: Set<Int>,
        skippedRoots: [URL],
        aggregates: inout [AggregationKey: ItemAggregate],
        claimedDirectories: inout [ClaimedDirectory],
        skippedPaths: inout [SkippedPath],
        scannedPathCount: inout Int
    ) -> Bool {
        if Task.isCancelled {
            skippedPaths.append(SkippedPath(url: resource.url, reason: "Scan cancelled."))
            return true
        }

        if resource.isSymbolicLink {
            skippedPaths.append(SkippedPath(url: resource.url, reason: "Symbolic links are not followed."))
            return false
        }

        if Self.isUnderAnySkippedRoot(resource.url, skippedRoots: skippedRoots) {
            return false
        }

        scannedPathCount += 1

        if let claim = Self.deepestClaim(containing: resource.url, claims: claimedDirectories), !resource.isDirectory {
            add(resource, to: claim, installedApplications: installedApplications, aggregates: &aggregates)
            return false
        }

        if resource.isDirectory, let claim = Self.fastClaim(for: resource, rules: rules, skippedRuleIndexes: skippedRuleIndexes) {
            claimedDirectories.append(claim)
            return false
        }

        guard let match = Self.match(
            resource,
            rules: rules,
            referenceDate: referenceDate,
            installedApplications: installedApplications,
            skippedRuleIndexes: skippedRuleIndexes
        ) else {
            return false
        }

        if resource.isDirectory {
            if Self.shouldClaimDirectory(resource, for: match.rule) {
                claimedDirectories.append(ClaimedDirectory(
                    path: resource.url.standardizedFileURL.path,
                    key: match.key,
                    mode: .allDescendantFiles
                ))
            }
            return false
        }

        add(resource, to: match.key, aggregates: &aggregates)
        return false
    }

    private func add(
        _ resource: FileResourceValues,
        to claim: ClaimedDirectory,
        installedApplications: InstalledApplicationIndex,
        aggregates: inout [AggregationKey: ItemAggregate]
    ) {
        switch claim.mode {
        case .allDescendantFiles:
            add(resource, to: claim.key, aggregates: &aggregates)
        case .matchingDescendantFiles:
            let rule = rules[claim.key.ruleIndex]
            guard rule.matches(resource.url, modifiedAt: resource.modifiedAt, referenceDate: referenceDate) else {
                return
            }
            guard Self.passesScannerSpecificChecks(
                resource,
                rule: rule,
                matchingRoot: claim.root,
                installedApplications: installedApplications
            ) else {
                return
            }
            add(resource, to: claim.key, aggregates: &aggregates)
        }
    }

    private func add(
        _ resource: FileResourceValues,
        to key: AggregationKey,
        aggregates: inout [AggregationKey: ItemAggregate]
    ) {
        if aggregates[key] == nil {
            let rule = rules[key.ruleIndex]
            aggregates[key] = ItemAggregate(rule: rule, root: key.root)
        }

        aggregates[key]?.add(resource)
    }

    private static func progressSnapshot(
        scannedPathCount: Int,
        currentPath: URL?,
        aggregates: [AggregationKey: ItemAggregate]?,
        skippedPaths: [SkippedPath],
        permissionErrors: [PermissionIssue]
    ) -> ScanProgress {
        ScanProgress(
            scannedPathCount: scannedPathCount,
            currentPath: currentPath,
            items: progressItems(from: aggregates),
            skippedPaths: deduplicatedSkippedPaths(skippedPaths),
            permissionErrors: deduplicatedPermissionErrors(permissionErrors)
        )
    }

    private static func progressItems(from aggregates: [AggregationKey: ItemAggregate]?) -> [ScanItem] {
        guard let aggregates, !aggregates.isEmpty else {
            return []
        }

        return aggregates.values
            .map { $0.makeScanItem(sortedIncludedPaths: false) }
            .sorted(using: ScanItemSortComparator())
    }

    private func shouldReportPathProgress(_ scannedPathCount: Int, lastReportedPathCount: Int) -> Bool {
        scannedPathCount.isMultiple(of: 250) && scannedPathCount != lastReportedPathCount
    }

    private func shouldReportProgressItems(_ scannedPathCount: Int) -> Bool {
        scannedPathCount.isMultiple(of: 2_500)
    }
}

private extension ScanOperation {
    static let largeFileMinimumSize: Int64 = 1_000_000_000

    static let resourceKeys: Set<URLResourceKey> = [
        .isDirectoryKey,
        .isSymbolicLinkKey,
        .fileSizeKey,
        .totalFileAllocatedSizeKey,
        .fileAllocatedSizeKey,
        .contentModificationDateKey,
        .contentAccessDateKey
    ]

    static func effectiveScanRoots(requestedRoots: [URL], rules: [CleanupRule], excludedRoots: [URL]) -> [URL] {
        let requested = requestedRoots.map(\.standardizedFileURL)
        var candidates: [URL] = []

        for rule in rules where !isSyntheticOnlyRule(rule) {
            for ruleRoot in rule.pathRoots.map(\.standardizedFileURL) {
                guard !isUnderAnySkippedRoot(ruleRoot, skippedRoots: excludedRoots) else {
                    continue
                }

                if requested.isEmpty {
                    candidates.append(ruleRoot)
                    continue
                }

                for requestedRoot in requested {
                    if isPath(ruleRoot.path, under: requestedRoot.path) {
                        candidates.append(ruleRoot)
                    } else if isPath(requestedRoot.path, under: ruleRoot.path) {
                        candidates.append(requestedRoot)
                    }
                }
            }
        }

        return collapseNestedRoots(candidates)
    }

    static func collapseNestedRoots(_ roots: [URL]) -> [URL] {
        let uniqueRoots = Dictionary(grouping: roots.map(\.standardizedFileURL), by: { $0.path })
            .compactMap { $0.value.first }
            .sorted { lhs, rhs in
                if lhs.path.count == rhs.path.count {
                    lhs.path < rhs.path
                } else {
                    lhs.path.count < rhs.path.count
                }
            }

        var collapsed: [URL] = []
        for root in uniqueRoots {
            guard !collapsed.contains(where: { isPath(root.path, under: $0.path) }) else {
                continue
            }
            collapsed.append(root)
        }
        return collapsed
    }

    static func resourceValues(
        for url: URL,
        skippedPaths: inout [SkippedPath],
        permissionErrors: inout [PermissionIssue]
    ) -> FileResourceValues? {
        do {
            let values = try url.resourceValues(forKeys: resourceKeys)
            let byteSize = Int64(values.fileSize ?? 0)
            let allocatedSize = Int64(values.totalFileAllocatedSize ?? values.fileAllocatedSize ?? values.fileSize ?? 0)

            return FileResourceValues(
                url: url.standardizedFileURL,
                isDirectory: values.isDirectory ?? false,
                isSymbolicLink: values.isSymbolicLink ?? false,
                byteSize: byteSize,
                allocatedSize: allocatedSize,
                modifiedAt: values.contentModificationDate,
                accessedAt: values.contentAccessDate
            )
        } catch {
            recordTraversalError(error, url: url, skippedPaths: &skippedPaths, permissionErrors: &permissionErrors)
            return nil
        }
    }

    static func recordTraversalError(
        _ error: Error,
        url: URL,
        skippedPaths: inout [SkippedPath],
        permissionErrors: inout [PermissionIssue]
    ) {
        if isPermissionDenied(error) {
            if ScannerTraversalIssueClassifier.isSystemManagedTemporaryContainer(url) {
                skippedPaths.append(SkippedPath(url: url, reason: ScannerTraversalIssueClassifier.systemManagedTemporaryContainerReason))
            } else {
                permissionErrors.append(PermissionIssue(url: url, message: error.localizedDescription))
            }
        } else {
            skippedPaths.append(SkippedPath(url: url, reason: error.localizedDescription))
        }
    }

    static func isPermissionDenied(_ error: Error) -> Bool {
        let nsError = error as NSError
        if nsError.domain == NSCocoaErrorDomain, nsError.code == NSFileReadNoPermissionError {
            return true
        }

        if nsError.domain == NSPOSIXErrorDomain, nsError.code == 1 || nsError.code == 13 {
            return true
        }

        return false
    }

    static func match(
        _ resource: FileResourceValues,
        rules: [CleanupRule],
        referenceDate: Date,
        installedApplications: InstalledApplicationIndex,
        skippedRuleIndexes: Set<Int>
    ) -> RuleMatch? {
        for (index, rule) in rules.enumerated() {
            guard !skippedRuleIndexes.contains(index), rule.cleanupAction != .informational else {
                continue
            }

            guard let matchingRoot = matchingRoot(for: resource.url, in: rule) else {
                continue
            }

            guard rule.matches(resource.url, modifiedAt: resource.modifiedAt, referenceDate: referenceDate) else {
                continue
            }

            guard passesScannerSpecificChecks(
                resource,
                rule: rule,
                matchingRoot: matchingRoot,
                installedApplications: installedApplications
            ) else {
                continue
            }

            return RuleMatch(rule: rule, key: AggregationKey(ruleIndex: index, root: matchingRoot))
        }

        return nil
    }

    static func matchingRoot(for url: URL, in rule: CleanupRule) -> URL? {
        let candidatePath = url.standardizedFileURL.path
        return rule.pathRoots
            .map(\.standardizedFileURL)
            .sorted { $0.path.count > $1.path.count }
            .first { isPath(candidatePath, under: $0.path) }
    }

    static func passesScannerSpecificChecks(
        _ resource: FileResourceValues,
        rule: CleanupRule,
        matchingRoot: URL,
        installedApplications: InstalledApplicationIndex
    ) -> Bool {
        if isLargeOldFilesRule(rule) {
            return !resource.isDirectory && max(resource.byteSize, resource.allocatedSize) >= largeFileMinimumSize
        }

        if isApplicationSupportLeftoversRule(rule) {
            return isApplicationSupportLeftover(
                resource.url,
                root: matchingRoot,
                installedApplications: installedApplications
            )
        }

        return true
    }

    static func shouldClaimDirectory(_ resource: FileResourceValues, for rule: CleanupRule) -> Bool {
        guard !resource.isSymbolicLink else {
            return false
        }

        if case .fileExtensions = rule.matcher {
            return true
        }

        return false
    }

    static func fastClaim(
        for resource: FileResourceValues,
        rules: [CleanupRule],
        skippedRuleIndexes: Set<Int>
    ) -> ClaimedDirectory? {
        guard resource.isDirectory, !resource.isSymbolicLink else {
            return nil
        }

        let directory = resource.url.standardizedFileURL
        for (index, rule) in rules.enumerated() {
            guard !skippedRuleIndexes.contains(index) else {
                continue
            }

            guard shouldFastClaimDescendants(of: directory, for: rule) else {
                continue
            }

            return ClaimedDirectory(
                path: directory.path,
                key: AggregationKey(ruleIndex: index, root: directory),
                mode: rule.minimumAge == nil ? .allDescendantFiles : .matchingDescendantFiles,
                root: directory
            )
        }

        return nil
    }

    static func shouldFastClaimDescendants(of directory: URL, for rule: CleanupRule) -> Bool {
        guard rule.category == .junk, rule.risk == .safe, rule.cleanupAction == .permanentDelete else {
            return false
        }

        guard case .any = rule.matcher else {
            return false
        }

        let directoryPath = directory.standardizedFileURL.path
        guard rule.pathRoots.contains(where: { $0.standardizedFileURL.path == directoryPath }) else {
            return false
        }

        return true
    }

    static func isLargeOldFilesRule(_ rule: CleanupRule) -> Bool {
        rule.displayName.localizedCaseInsensitiveContains("large old files")
    }

    static func isApplicationSupportLeftoversRule(_ rule: CleanupRule) -> Bool {
        rule.displayName.localizedCaseInsensitiveContains("application support leftovers")
    }

    static func isApplicationSupportLeftover(
        _ url: URL,
        root: URL,
        installedApplications: InstalledApplicationIndex
    ) -> Bool {
        guard let topLevelName = topLevelComponent(of: url, under: root) else {
            return false
        }

        let normalized = InstalledApplicationIndex.normalizedIdentifier(topLevelName)
        guard normalized.contains("."), !Self.applicationSupportAllowlist.contains(normalized) else {
            return false
        }

        return !installedApplications.contains(identifier: normalized)
    }

    static let applicationSupportAllowlist: Set<String> = [
        "com.apple.sharedfilelist",
        "com.apple.tcc",
        "com.apple.transparency",
        "com.apple.windowmanager",
        "com.apple.backgroundtaskmanagementagent",
        "com.apple.remotedesktop"
    ]

    static func topLevelComponent(of url: URL, under root: URL) -> String? {
        let rootPath = root.standardizedFileURL.path
        let candidatePath = url.standardizedFileURL.path
        guard isPath(candidatePath, under: rootPath), candidatePath != rootPath else {
            return nil
        }

        let prefix = rootPath == "/" ? "/" : rootPath + "/"
        let relativePath = String(candidatePath.dropFirst(prefix.count))
        return relativePath.split(separator: "/", maxSplits: 1).first.map(String.init)
    }

    static func deepestClaim(containing url: URL, claims: [ClaimedDirectory]) -> ClaimedDirectory? {
        let candidatePath = url.standardizedFileURL.path
        return claims
            .filter { isPath(candidatePath, under: $0.path) && candidatePath != $0.path }
            .max { $0.path.count < $1.path.count }
    }

    static func activeBrowserSkips(
        for rules: [CleanupRule],
        activeApplicationBundleIDs: Set<String>
    ) -> [BrowserRuleSkip] {
        let activeBundleIDs = Set(activeApplicationBundleIDs.map { $0.lowercased() })
        guard !activeBundleIDs.isEmpty else {
            return []
        }

        var skips: [BrowserRuleSkip] = []
        for (index, rule) in rules.enumerated() {
            guard let signature = BrowserRuleSignature.matching(rule: rule) else {
                continue
            }

            guard !signature.bundleIDs.isDisjoint(with: activeBundleIDs) else {
                continue
            }

            for root in rule.pathRoots {
                skips.append(BrowserRuleSkip(
                    ruleIndex: index,
                    root: root.standardizedFileURL,
                    reason: "\(signature.displayName) cache skipped because \(signature.displayName) is running."
                ))
            }
        }

        return skips
    }

    static func isUnderAnySkippedRoot(_ url: URL, skippedRoots: [URL]) -> Bool {
        let candidatePath = url.standardizedFileURL.path
        return skippedRoots.contains { root in
            isPath(candidatePath, under: root.standardizedFileURL.path)
        }
    }

    static func syntheticItems(for rules: [CleanupRule], existingItems: [ScanItem], fileManager: FileManager) -> [ScanItem] {
        var items: [ScanItem] = []
        let existingKeys = Set(existingItems.map { SyntheticRuleKey(ruleName: $0.displayName, rootPath: $0.path.standardizedFileURL.path) })

        for rule in rules where isSyntheticOnlyRule(rule) {
            for root in rule.pathRoots.map(\.standardizedFileURL) {
                let key = SyntheticRuleKey(ruleName: rule.displayName, rootPath: root.path)
                guard !existingKeys.contains(key) else {
                    continue
                }

                if rule.cleanupAction != .informational, !fileManager.fileExists(atPath: root.path) {
                    continue
                }

                items.append(ScanItem(
                    displayName: rule.displayName,
                    path: root,
                    byteSize: 0,
                    allocatedSize: 0,
                    reason: rule.reason,
                    category: rule.category,
                    isSelected: false,
                    risk: rule.risk,
                    cleanupAction: rule.cleanupAction,
                    includedPaths: []
                ))
            }
        }

        return items
    }

    static func deduplicatedSkippedPaths(_ skippedPaths: [SkippedPath]) -> [SkippedPath] {
        var seen: Set<String> = []
        var deduplicated: [SkippedPath] = []

        for skippedPath in skippedPaths {
            let key = skippedPath.url.standardizedFileURL.path + "\n" + skippedPath.reason
            guard seen.insert(key).inserted else {
                continue
            }
            deduplicated.append(skippedPath)
        }

        return deduplicated.sorted { $0.url.path < $1.url.path }
    }

    static func deduplicatedPermissionErrors(_ permissionErrors: [PermissionIssue]) -> [PermissionIssue] {
        var seen: Set<String> = []
        var deduplicated: [PermissionIssue] = []

        for issue in permissionErrors {
            let key = issue.url.standardizedFileURL.path + "\n" + issue.message
            guard seen.insert(key).inserted else {
                continue
            }
            deduplicated.append(issue)
        }

        return deduplicated.sorted { $0.url.path < $1.url.path }
    }

    static func isPath(_ candidatePath: String, under rootPath: String) -> Bool {
        if rootPath == "/" {
            return candidatePath.hasPrefix("/")
        }

        return candidatePath == rootPath || candidatePath.hasPrefix(rootPath + "/")
    }

    static func isSyntheticOnlyRule(_ rule: CleanupRule) -> Bool {
        rule.cleanupAction == .informational
            || rule.displayName.localizedCaseInsensitiveCompare("Trash") == .orderedSame
    }
}

private struct FileResourceValues: Sendable {
    var url: URL
    var isDirectory: Bool
    var isSymbolicLink: Bool
    var byteSize: Int64
    var allocatedSize: Int64
    var modifiedAt: Date?
    var accessedAt: Date?
}

private struct AggregationKey: Hashable, Sendable {
    var ruleIndex: Int
    var root: URL
}

private struct RuleMatch: Sendable {
    var rule: CleanupRule
    var key: AggregationKey
}

private enum ClaimedDirectoryMode: Sendable {
    case allDescendantFiles
    case matchingDescendantFiles
}

private struct ClaimedDirectory: Sendable {
    var path: String
    var key: AggregationKey
    var mode: ClaimedDirectoryMode
    var root: URL

    init(path: String, key: AggregationKey, mode: ClaimedDirectoryMode, root: URL? = nil) {
        self.path = path
        self.key = key
        self.mode = mode
        self.root = root ?? key.root
    }
}

private struct ItemAggregate: Sendable {
    var rule: CleanupRule
    var root: URL
    var byteSize: Int64 = 0
    var allocatedSize: Int64 = 0
    var lastModified: Date?
    var lastAccessed: Date?
    var includedPaths: [CleanupPath] = []

    mutating func add(_ resource: FileResourceValues) {
        byteSize += resource.byteSize
        allocatedSize += resource.allocatedSize
        lastModified = newest(lastModified, resource.modifiedAt)
        lastAccessed = newest(lastAccessed, resource.accessedAt)
        includedPaths.append(CleanupPath(url: resource.url, byteSize: resource.byteSize, allocatedSize: resource.allocatedSize))
    }

    func makeScanItem(sortedIncludedPaths: Bool = true) -> ScanItem {
        ScanItem(
            displayName: displayName,
            path: root,
            byteSize: byteSize,
            allocatedSize: allocatedSize,
            reason: rule.reason,
            category: rule.category,
            isSelected: isDefaultSelected,
            risk: rule.risk,
            cleanupAction: rule.cleanupAction,
            lastModified: lastModified,
            lastAccessed: lastAccessed,
            includedPaths: sortedIncludedPaths ? includedPaths.sorted { $0.url.path < $1.url.path } : includedPaths
        )
    }

    private var displayName: String {
        guard rule.pathRoots.count > 1, !root.lastPathComponent.isEmpty else {
            return rule.displayName
        }

        return "\(rule.displayName): \(root.lastPathComponent)"
    }

    private var isDefaultSelected: Bool {
        guard rule.defaultSelection, rule.category == .junk, rule.risk == .safe else {
            return false
        }

        if rule.cleanupAction == .informational {
            return false
        }

        return true
    }

    private func newest(_ lhs: Date?, _ rhs: Date?) -> Date? {
        switch (lhs, rhs) {
        case (.none, .none):
            return nil
        case (.some(let date), .none), (.none, .some(let date)):
            return date
        case (.some(let lhs), .some(let rhs)):
            return max(lhs, rhs)
        }
    }
}

private struct ScanItemSortComparator: SortComparator {
    var order: SortOrder = .forward

    func compare(_ lhs: ScanItem, _ rhs: ScanItem) -> ComparisonResult {
        let lhsCategoryRank = categoryRank(lhs.category)
        let rhsCategoryRank = categoryRank(rhs.category)
        if lhsCategoryRank != rhsCategoryRank {
            return lhsCategoryRank < rhsCategoryRank ? .orderedAscending : .orderedDescending
        }

        if lhs.isSelected != rhs.isSelected {
            return lhs.isSelected ? .orderedAscending : .orderedDescending
        }

        if lhs.allocatedSize != rhs.allocatedSize {
            return lhs.allocatedSize > rhs.allocatedSize ? .orderedAscending : .orderedDescending
        }

        return lhs.displayName.localizedStandardCompare(rhs.displayName)
    }

    private func categoryRank(_ category: CleanupCategory) -> Int {
        switch category {
        case .junk:
            return 0
        case .unusedReview:
            return 1
        }
    }
}

private struct BrowserRuleSkip: Sendable {
    var ruleIndex: Int
    var root: URL
    var reason: String
}

private struct BrowserRuleSignature: Sendable {
    var displayName: String
    var displayNameFragments: Set<String>
    var pathFragments: Set<String>
    var bundleIDs: Set<String>

    static func matching(rule: CleanupRule) -> BrowserRuleSignature? {
        let ruleName = rule.displayName.lowercased()
        let rootPaths = rule.pathRoots.map { $0.path.lowercased() }

        return signatures.first { signature in
            signature.displayNameFragments.contains { ruleName.contains($0) }
                || signature.pathFragments.contains { fragment in
                    rootPaths.contains { $0.contains(fragment) }
                }
        }
    }

    static let signatures: [BrowserRuleSignature] = [
        BrowserRuleSignature(
            displayName: "Safari",
            displayNameFragments: ["safari"],
            pathFragments: ["com.apple.safari", "/safari/"],
            bundleIDs: ["com.apple.safari"]
        ),
        BrowserRuleSignature(
            displayName: "Chrome",
            displayNameFragments: ["chrome", "chromium"],
            pathFragments: ["/google/chrome", "/chromium"],
            bundleIDs: ["com.google.chrome", "com.google.chrome.beta", "com.google.chrome.dev", "com.google.chrome.canary", "org.chromium.chromium"]
        ),
        BrowserRuleSignature(
            displayName: "Firefox",
            displayNameFragments: ["firefox"],
            pathFragments: ["/firefox", "/mozilla/firefox"],
            bundleIDs: ["org.mozilla.firefox", "org.mozilla.firefoxdeveloperedition"]
        ),
        BrowserRuleSignature(
            displayName: "Edge",
            displayNameFragments: ["edge"],
            pathFragments: ["/microsoft edge"],
            bundleIDs: ["com.microsoft.edgemac", "com.microsoft.edgemac.beta", "com.microsoft.edgemac.dev", "com.microsoft.edgemac.canary"]
        ),
        BrowserRuleSignature(
            displayName: "Brave",
            displayNameFragments: ["brave"],
            pathFragments: ["/bravesoftware/brave-browser"],
            bundleIDs: ["com.brave.browser", "com.brave.browser.beta", "com.brave.browser.nightly"]
        ),
        BrowserRuleSignature(
            displayName: "Arc",
            displayNameFragments: ["arc"],
            pathFragments: ["/arc"],
            bundleIDs: ["company.thebrowser.browser"]
        ),
        BrowserRuleSignature(
            displayName: "Opera",
            displayNameFragments: ["opera"],
            pathFragments: ["/opera", "com.operasoftware.opera"],
            bundleIDs: ["com.operasoftware.opera"]
        )
    ]
}

private struct RequiredOnlyDirectoryPruningPolicy: Sendable {
    var applicationSupportRoots: [URL]
    var cacheRoots: [URL]
    var actionableRuleRoots: [URL]
    var installedApplications: InstalledApplicationIndex

    init(
        rules: [CleanupRule],
        skippedRuleIndexes: Set<Int>,
        installedApplications: InstalledApplicationIndex
    ) {
        var applicationSupportRoots: [URL] = []
        var cacheRoots: [URL] = []
        var actionableRuleRoots: [URL] = []

        for (index, rule) in rules.enumerated() {
            guard !skippedRuleIndexes.contains(index), rule.cleanupAction != .informational else {
                continue
            }

            let roots = rule.pathRoots.map(\.standardizedFileURL)
            actionableRuleRoots.append(contentsOf: roots)

            if rule.displayName.localizedCaseInsensitiveContains("application support leftovers") {
                applicationSupportRoots.append(contentsOf: roots)
            }

            if rule.displayName.localizedCaseInsensitiveContains("stale user caches") {
                cacheRoots.append(contentsOf: roots.filter { $0.path.hasSuffix("/Library/Caches") })
            }
        }

        self.applicationSupportRoots = Self.deduplicate(applicationSupportRoots)
        self.cacheRoots = Self.deduplicate(cacheRoots)
        self.actionableRuleRoots = Self.deduplicate(actionableRuleRoots)
        self.installedApplications = installedApplications
    }

    func shouldPrune(_ directory: URL) -> Bool {
        let candidate = directory.standardizedFileURL

        if shouldPruneApplicationSupportDirectory(candidate) {
            return true
        }

        if shouldPruneAppleCacheDirectory(candidate) {
            return true
        }

        return false
    }

    private func shouldPruneApplicationSupportDirectory(_ directory: URL) -> Bool {
        guard let root = containingRoot(for: directory, in: applicationSupportRoots) else {
            return false
        }

        guard directory.standardizedFileURL.path != root.standardizedFileURL.path else {
            return false
        }

        guard !intersectsSpecificActionableRoot(directory, broadRoot: root) else {
            return false
        }

        guard let topLevelName = topLevelComponent(of: directory, under: root) else {
            return false
        }

        let normalized = InstalledApplicationIndex.normalizedIdentifier(topLevelName)
        if normalized.hasPrefix("com.apple.") || Self.applicationSupportRequiredIdentifiers.contains(normalized) {
            return true
        }

        guard normalized.contains(".") else {
            return true
        }

        return installedApplications.contains(identifier: normalized)
    }

    private func shouldPruneAppleCacheDirectory(_ directory: URL) -> Bool {
        guard let root = containingRoot(for: directory, in: cacheRoots) else {
            return false
        }

        guard directory.standardizedFileURL.path != root.standardizedFileURL.path else {
            return false
        }

        guard !intersectsSpecificActionableRoot(directory, broadRoot: root) else {
            return false
        }

        guard let topLevelName = topLevelComponent(of: directory, under: root) else {
            return false
        }

        let normalized = InstalledApplicationIndex.normalizedIdentifier(topLevelName)
        return normalized.hasPrefix("com.apple.") || Self.appleRequiredCacheNames.contains(normalized)
    }

    private func containingRoot(for directory: URL, in roots: [URL]) -> URL? {
        let candidatePath = directory.standardizedFileURL.path
        return roots
            .map(\.standardizedFileURL)
            .sorted { $0.path.count > $1.path.count }
            .first { isPath(candidatePath, under: $0.path) }
    }

    private func intersectsSpecificActionableRoot(_ directory: URL, broadRoot: URL) -> Bool {
        let directoryPath = directory.standardizedFileURL.path
        let broadRootPath = broadRoot.standardizedFileURL.path

        return actionableRuleRoots.contains { ruleRoot in
            let ruleRootPath = ruleRoot.standardizedFileURL.path
            guard ruleRootPath != broadRootPath else {
                return false
            }

            return isPath(ruleRootPath, under: directoryPath) || isPath(directoryPath, under: ruleRootPath)
        }
    }

    private func topLevelComponent(of url: URL, under root: URL) -> String? {
        let rootPath = root.standardizedFileURL.path
        let candidatePath = url.standardizedFileURL.path
        guard isPath(candidatePath, under: rootPath), candidatePath != rootPath else {
            return nil
        }

        let relativePath = String(candidatePath.dropFirst(rootPath.count + 1))
        return relativePath.split(separator: "/", maxSplits: 1).first.map(String.init)
    }

    private func isPath(_ candidatePath: String, under rootPath: String) -> Bool {
        candidatePath == rootPath || candidatePath.hasPrefix(rootPath + "/")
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

    private static let applicationSupportRequiredIdentifiers: Set<String> = [
        "com.apple.backgroundtaskmanagementagent",
        "com.apple.remotedesktop",
        "com.apple.sharedfilelist",
        "com.apple.tcc",
        "com.apple.transparency",
        "com.apple.windowmanager"
    ]

    private static let appleRequiredCacheNames: Set<String> = [
        "cloudkit",
        "clouddocs",
        "familycircle",
        "passkit"
    ]
}

private struct InstalledApplicationIndex: Sendable {
    var names: Set<String>
    var bundleIDs: Set<String>

    static func make(fileManager: FileManager, rules: [CleanupRule]) -> InstalledApplicationIndex {
        let homeApplicationsDirectories = applicationSupportHomes(from: rules)
            .map { $0.appending(path: "Applications") }
        let applicationDirectories = [
            URL(filePath: "/Applications"),
            URL(filePath: "/System/Applications")
        ] + homeApplicationsDirectories

        var names: Set<String> = []
        var bundleIDs: Set<String> = []

        for directory in applicationDirectories {
            collectApplications(
                in: directory,
                fileManager: fileManager,
                names: &names,
                bundleIDs: &bundleIDs
            )
        }

        return InstalledApplicationIndex(names: names, bundleIDs: bundleIDs)
    }

    static func collectApplications(
        in directory: URL,
        fileManager: FileManager,
        names: inout Set<String>,
        bundleIDs: inout Set<String>
    ) {
        guard let children = try? fileManager.contentsOfDirectory(
            at: directory,
            includingPropertiesForKeys: [.isDirectoryKey, .isPackageKey],
            options: [.skipsHiddenFiles]
        ) else {
            return
        }

        for child in children {
            if child.pathExtension.localizedCaseInsensitiveCompare("app") == .orderedSame {
                insertApplication(child, names: &names, bundleIDs: &bundleIDs)
                continue
            }

            guard (try? child.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true else {
                continue
            }

            collectNestedApplications(
                in: child,
                fileManager: fileManager,
                names: &names,
                bundleIDs: &bundleIDs
            )
        }
    }

    static func collectNestedApplications(
        in directory: URL,
        fileManager: FileManager,
        names: inout Set<String>,
        bundleIDs: inout Set<String>
    ) {
        guard let children = try? fileManager.contentsOfDirectory(
            at: directory,
            includingPropertiesForKeys: nil,
            options: [.skipsHiddenFiles]
        ) else {
            return
        }

        for child in children where child.pathExtension.localizedCaseInsensitiveCompare("app") == .orderedSame {
            insertApplication(child, names: &names, bundleIDs: &bundleIDs)
        }
    }

    static func insertApplication(_ appURL: URL, names: inout Set<String>, bundleIDs: inout Set<String>) {
        names.insert(normalizedIdentifier(appURL.deletingPathExtension().lastPathComponent))
        if let bundleID = Bundle(url: appURL)?.bundleIdentifier {
            bundleIDs.insert(normalizedIdentifier(bundleID))
        }
    }

    static func applicationSupportHomes(from rules: [CleanupRule]) -> [URL] {
        rules
            .flatMap(\.pathRoots)
            .map(\.standardizedFileURL)
            .filter { $0.path.hasSuffix("/Library/Application Support") }
            .map { $0.deletingLastPathComponent().deletingLastPathComponent() }
    }

    func contains(identifier: String) -> Bool {
        let normalized = Self.normalizedIdentifier(identifier)
        if names.contains(normalized) || bundleIDs.contains(normalized) {
            return true
        }

        let appNameCandidate = normalized.split(separator: ".").last.map(String.init)
        return appNameCandidate.map { names.contains($0) } ?? false
    }

    static func normalizedIdentifier(_ value: String) -> String {
        value
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "_", with: "-")
            .lowercased()
    }
}

private struct SyntheticRuleKey: Hashable {
    var ruleName: String
    var rootPath: String
}
