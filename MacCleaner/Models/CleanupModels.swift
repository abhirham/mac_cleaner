import Foundation

enum CleanupCategory: String, CaseIterable, Codable, Identifiable, Sendable {
    case junk = "Junk"
    case unusedReview = "Unused / Review"

    var id: String { rawValue }

    var systemImage: String {
        switch self {
        case .junk:
            "sparkles"
        case .unusedReview:
            "exclamationmark.circle"
        }
    }
}

enum CleanupRiskLevel: String, CaseIterable, Codable, Identifiable, Sendable {
    case safe = "Safe"
    case review = "Review"
    case high = "High Risk"
    case informational = "Info"

    var id: String { rawValue }
}

struct ToolCommand: Hashable, Codable, Sendable {
    var executablePath: String
    var arguments: [String]
    var displayName: String

    init(executablePath: String, arguments: [String] = [], displayName: String) {
        self.executablePath = executablePath
        self.arguments = arguments
        self.displayName = displayName
    }
}

enum CleanupAction: Hashable, Codable, Sendable {
    case permanentDelete
    case moveToTrash
    case toolCommand(ToolCommand)
    case informational

    var displayName: String {
        switch self {
        case .permanentDelete:
            "Permanent Delete"
        case .moveToTrash:
            "Move to Trash"
        case .toolCommand(let command):
            command.displayName
        case .informational:
            "Informational"
        }
    }

    var isDestructive: Bool {
        switch self {
        case .permanentDelete:
            true
        case .moveToTrash, .toolCommand, .informational:
            false
        }
    }
}

enum CleanupMatcher: Hashable, Codable, Sendable {
    case any
    case fileExtensions([String])
    case nameContains([String])
    case pathContains([String])
    case compound([CleanupMatcher])

    func matches(_ url: URL) -> Bool {
        switch self {
        case .any:
            true
        case .fileExtensions(let extensions):
            extensions.contains { candidate in
                url.pathExtension.localizedCaseInsensitiveCompare(candidate) == .orderedSame
            }
        case .nameContains(let fragments):
            fragments.contains { fragment in
                url.lastPathComponent.localizedCaseInsensitiveContains(fragment)
            }
        case .pathContains(let fragments):
            fragments.contains { fragment in
                url.path.localizedCaseInsensitiveContains(fragment)
            }
        case .compound(let matchers):
            matchers.allSatisfy { $0.matches(url) }
        }
    }
}

struct CleanupRule: Identifiable, Hashable, Codable, Sendable {
    var id: UUID
    var displayName: String
    var pathRoots: [URL]
    var matcher: CleanupMatcher
    var category: CleanupCategory
    var risk: CleanupRiskLevel
    var defaultSelection: Bool
    var minimumAge: TimeInterval?
    var cleanupAction: CleanupAction
    var reason: String

    init(
        id: UUID = UUID(),
        displayName: String,
        pathRoots: [URL],
        matcher: CleanupMatcher = .any,
        category: CleanupCategory,
        risk: CleanupRiskLevel,
        defaultSelection: Bool,
        minimumAge: TimeInterval? = nil,
        cleanupAction: CleanupAction,
        reason: String
    ) {
        self.id = id
        self.displayName = displayName
        self.pathRoots = pathRoots
        self.matcher = matcher
        self.category = category
        self.risk = risk
        self.defaultSelection = defaultSelection
        self.minimumAge = minimumAge
        self.cleanupAction = cleanupAction
        self.reason = reason
    }

    func matches(_ url: URL, modifiedAt: Date?, referenceDate: Date = .now) -> Bool {
        guard isUnderConfiguredRoot(url), matcher.matches(url) else {
            return false
        }

        guard let minimumAge else {
            return true
        }

        guard let modifiedAt else {
            return false
        }

        return referenceDate.timeIntervalSince(modifiedAt) >= minimumAge
    }

    private func isUnderConfiguredRoot(_ url: URL) -> Bool {
        let candidatePath = url.standardizedFileURL.path

        return pathRoots.contains { root in
            let rootPath = root.standardizedFileURL.path
            return candidatePath == rootPath || candidatePath.hasPrefix(rootPath + "/")
        }
    }
}

struct ScanItem: Identifiable, Hashable, Codable, Sendable {
    var id: UUID
    var displayName: String
    var path: URL
    var byteSize: Int64
    var allocatedSize: Int64
    var reason: String
    var category: CleanupCategory
    var isSelected: Bool
    var risk: CleanupRiskLevel
    var cleanupAction: CleanupAction
    var lastModified: Date?
    var lastAccessed: Date?
    var includedPaths: [CleanupPath]

    init(
        id: UUID = UUID(),
        displayName: String,
        path: URL,
        byteSize: Int64,
        allocatedSize: Int64? = nil,
        reason: String,
        category: CleanupCategory,
        isSelected: Bool,
        risk: CleanupRiskLevel,
        cleanupAction: CleanupAction,
        lastModified: Date? = nil,
        lastAccessed: Date? = nil,
        includedPaths: [CleanupPath] = []
    ) {
        self.id = id
        self.displayName = displayName
        self.path = path
        self.byteSize = byteSize
        self.allocatedSize = allocatedSize ?? byteSize
        self.reason = reason
        self.category = category
        self.isSelected = isSelected
        self.risk = risk
        self.cleanupAction = cleanupAction
        self.lastModified = lastModified
        self.lastAccessed = lastAccessed
        self.includedPaths = includedPaths
    }
}

struct CleanupPath: Identifiable, Hashable, Codable, Sendable {
    var id: UUID
    var url: URL
    var byteSize: Int64
    var allocatedSize: Int64

    init(id: UUID = UUID(), url: URL, byteSize: Int64, allocatedSize: Int64? = nil) {
        self.id = id
        self.url = url
        self.byteSize = byteSize
        self.allocatedSize = allocatedSize ?? byteSize
    }
}

struct SkippedPath: Identifiable, Hashable, Codable, Sendable {
    var id: UUID
    var url: URL
    var reason: String

    init(id: UUID = UUID(), url: URL, reason: String) {
        self.id = id
        self.url = url
        self.reason = reason
    }
}

struct PermissionIssue: Identifiable, Hashable, Codable, Sendable {
    var id: UUID
    var url: URL
    var message: String

    init(id: UUID = UUID(), url: URL, message: String) {
        self.id = id
        self.url = url
        self.message = message
    }
}

struct ScanResult: Hashable, Codable, Sendable {
    var scannedAt: Date
    var items: [ScanItem]
    var skippedPaths: [SkippedPath]
    var permissionErrors: [PermissionIssue]
    var scannedPathCount: Int

    init(
        scannedAt: Date = .now,
        items: [ScanItem] = [],
        skippedPaths: [SkippedPath] = [],
        permissionErrors: [PermissionIssue] = [],
        scannedPathCount: Int = 0
    ) {
        self.scannedAt = scannedAt
        self.items = items
        self.skippedPaths = skippedPaths
        self.permissionErrors = permissionErrors
        self.scannedPathCount = scannedPathCount
    }

    static let empty = ScanResult()

    var totalReclaimable: Int64 {
        items.reclaimableByteSize
    }

    var selectedReclaimable: Int64 {
        items.filter(\.isSelected).reclaimableByteSize
    }

    func items(in category: CleanupCategory) -> [ScanItem] {
        items.filter { $0.category == category }
    }

    func totalReclaimable(in category: CleanupCategory) -> Int64 {
        items(in: category).reclaimableByteSize
    }
}

enum CleanItemStatus: String, CaseIterable, Codable, Identifiable, Sendable {
    case removed = "Removed"
    case trashed = "Moved to Trash"
    case skipped = "Skipped"
    case failed = "Failed"

    var id: String { rawValue }
}

struct CleanupExecutionLogEntry: Identifiable, Hashable, Codable, Sendable {
    var id: UUID
    var action: String
    var path: URL
    var message: String
    var isDryRun: Bool

    init(id: UUID = UUID(), action: String, path: URL, message: String, isDryRun: Bool) {
        self.id = id
        self.action = action
        self.path = path
        self.message = message
        self.isDryRun = isDryRun
    }
}

struct CleanItemResult: Identifiable, Hashable, Codable, Sendable {
    var id: UUID
    var itemID: UUID
    var displayName: String
    var path: URL
    var status: CleanItemStatus
    var reclaimedBytes: Int64
    var message: String?

    init(
        id: UUID = UUID(),
        itemID: UUID,
        displayName: String,
        path: URL,
        status: CleanItemStatus,
        reclaimedBytes: Int64,
        message: String? = nil
    ) {
        self.id = id
        self.itemID = itemID
        self.displayName = displayName
        self.path = path
        self.status = status
        self.reclaimedBytes = reclaimedBytes
        self.message = message
    }
}

struct CleanResult: Hashable, Codable, Sendable {
    var startedAt: Date
    var finishedAt: Date
    var itemResults: [CleanItemResult]
    var logEntries: [CleanupExecutionLogEntry]

    init(
        startedAt: Date,
        finishedAt: Date = .now,
        itemResults: [CleanItemResult],
        logEntries: [CleanupExecutionLogEntry] = []
    ) {
        self.startedAt = startedAt
        self.finishedAt = finishedAt
        self.itemResults = itemResults
        self.logEntries = logEntries
    }

    var removedCount: Int {
        count(for: .removed)
    }

    var trashedCount: Int {
        count(for: .trashed)
    }

    var skippedCount: Int {
        count(for: .skipped)
    }

    var failedCount: Int {
        count(for: .failed)
    }

    var reclaimedBytes: Int64 {
        itemResults
            .filter { $0.status == .removed || $0.status == .trashed }
            .reduce(0) { $0 + $1.reclaimedBytes }
    }

    private func count(for status: CleanItemStatus) -> Int {
        itemResults.filter { $0.status == status }.count
    }
}

extension Sequence where Element == ScanItem {
    var reclaimableByteSize: Int64 {
        reduce(0) { $0 + $1.allocatedSize }
    }
}

extension Int64 {
    var formattedByteCount: String {
        ByteCountFormatter.string(fromByteCount: self, countStyle: .file)
    }
}
