import SwiftUI

struct CleanerShellView: View {
    @StateObject private var viewModel = ScanViewModel()

    var body: some View {
        NavigationSplitView {
            ScanSidebarView(viewModel: viewModel)
                .navigationSplitViewColumnWidth(min: 250, ideal: 275, max: 310)
                .background(Color(nsColor: .controlBackgroundColor))
        } detail: {
            HStack(spacing: 0) {
                DestinationContentView(viewModel: viewModel)
                    .frame(minWidth: 560)

                Divider()

                DestinationInspectorView(viewModel: viewModel)
                    .frame(width: 360)
                    .background(Color(nsColor: .windowBackgroundColor))
            }
        }
        .navigationTitle("Mac Cleaner")
        .sheet(isPresented: $viewModel.isConfirmationPresented) {
            CleanupConfirmationSheet(
                preflight: viewModel.cleanupPreflight,
                onCancel: { viewModel.isConfirmationPresented = false },
                onConfirm: viewModel.runCleanup
            )
            .frame(width: 540)
        }
        .onReceive(NotificationCenter.default.publisher(for: .startCleanerScan)) { _ in
            viewModel.scan()
        }
    }
}

private struct DestinationContentView: View {
    @ObservedObject var viewModel: ScanViewModel

    var body: some View {
        switch viewModel.sidebarSelection {
        case .scope, .filter:
            MainCleanerView(viewModel: viewModel)
        case .utility(let utility):
            UtilityDestinationView(utility: utility, scanResult: viewModel.scanResult)
        case .settings:
            SettingsDestinationView(scanResult: viewModel.scanResult)
        }
    }
}

private struct DestinationInspectorView: View {
    @ObservedObject var viewModel: ScanViewModel

    var body: some View {
        switch viewModel.sidebarSelection {
        case .scope, .filter:
            ItemDetailsInspector(item: viewModel.selectedItem)
        case .utility(let utility):
            UtilityDetailsInspector(utility: utility)
        case .settings:
            SettingsDetailsInspector(scanResult: viewModel.scanResult)
        }
    }
}

private struct ScanSidebarView: View {
    @ObservedObject var viewModel: ScanViewModel

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 22) {
                    SidebarSection(title: "Scan Scope") {
                        ForEach(CleanerScanScope.allCases) { scope in
                            SidebarButton(
                                title: scope.rawValue,
                                systemImage: scope.systemImage,
                                value: viewModel.totalReclaimable(for: scope).formattedByteCount,
                                isSelected: viewModel.sidebarSelection == .scope(scope)
                            ) {
                                viewModel.selectSidebar(.scope(scope))
                            }
                        }
                    }

                    SidebarSection(title: "Filters") {
                        ForEach(CleanerItemFilter.allCases) { filter in
                            SidebarButton(
                                title: filter.rawValue,
                                systemImage: filter.systemImage,
                                value: viewModel.totalReclaimable(for: filter).formattedByteCount,
                                tint: filter == .reviewItems ? .orange : nil,
                                isSelected: viewModel.sidebarSelection == .filter(filter)
                            ) {
                                viewModel.selectSidebar(.filter(filter))
                            }
                        }
                    }

                    SidebarSection(title: "Utilities") {
                        ForEach(CleanerUtility.visibleCases) { utility in
                            SidebarButton(
                                title: utility.rawValue,
                                systemImage: utility.systemImage,
                                value: nil,
                                isSelected: viewModel.sidebarSelection == .utility(utility)
                            ) {
                                viewModel.selectSidebar(.utility(utility))
                            }
                        }
                    }
                }
                .padding(.horizontal, 14)
                .padding(.top, 22)
            }

            Spacer(minLength: 12)

            SidebarButton(
                title: "Settings",
                systemImage: "gearshape",
                value: nil,
                isSelected: viewModel.sidebarSelection == .settings
            ) {
                viewModel.selectSidebar(.settings)
            }
            .padding(.horizontal, 14)
            .padding(.bottom, 18)
        }
    }
}

private struct SidebarSection<Content: View>: View {
    var title: String
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title)
                .font(.caption)
                .foregroundStyle(.secondary)
                .padding(.horizontal, 12)

            VStack(spacing: 2) {
                content
            }
        }
    }
}

private struct SidebarButton: View {
    var title: String
    var systemImage: String
    var value: String?
    var tint: Color?
    var isSelected: Bool
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 12) {
                Image(systemName: systemImage)
                    .font(.system(size: 18, weight: .regular))
                    .foregroundStyle(isSelected ? .white : (tint ?? .secondary))
                    .frame(width: 26)

                Text(title)
                    .font(.callout)
                    .foregroundStyle(isSelected ? .white : .primary)

                Spacer(minLength: 8)

                if let value {
                    Text(value)
                        .font(.callout.monospacedDigit())
                        .foregroundStyle(isSelected ? .white.opacity(0.9) : .secondary)
                        .lineLimit(1)
                }
            }
            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
            .padding(.horizontal, 12)
            .background(rowBackground, in: sidebarRowShape)
            .contentShape(sidebarRowShape)
        }
        .buttonStyle(.plain)
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(sidebarRowShape)
    }

    private var rowBackground: Color {
        isSelected ? .accentColor : .clear
    }

    private var sidebarRowShape: RoundedRectangle {
        RoundedRectangle(cornerRadius: 7, style: .continuous)
    }
}

private extension CleanerUtility {
    var tint: Color {
        switch self {
        case .duplicatesFinder:
            .accentColor
        case .uninstaller:
            .orange
        case .storageAnalyzer:
            .green
        }
    }
}

private struct MainCleanerView: View {
    @ObservedObject var viewModel: ScanViewModel

    var body: some View {
        VStack(spacing: 0) {
            ScanSummaryHeader(viewModel: viewModel)

            Divider()

            ScrollView {
                VStack(spacing: 16) {
                    if let resultSummary = viewModel.resultSummary {
                        ResultReportBanner(resultSummary: resultSummary, result: viewModel.cleanResult)
                    } else if let scopeGuidance = viewModel.scopeGuidance {
                        GuidanceBanner(message: scopeGuidance)
                    } else if !viewModel.scanResult.permissionErrors.isEmpty || !viewModel.scanResult.skippedPaths.isEmpty {
                        ScanNoticeBanner(
                            skippedPaths: viewModel.scanResult.skippedPaths,
                            permissionErrors: viewModel.scanResult.permissionErrors
                        )
                    }

                    ForEach(CleanupCategory.allCases) { category in
                        CleanupGroupView(
                            category: category,
                            items: viewModel.items(in: category),
                            total: viewModel.totalReclaimable(in: category),
                            isScanning: viewModel.isScanning,
                            hasScanStarted: viewModel.hasScanStarted,
                            onToggle: viewModel.setSelection,
                            onInspect: viewModel.selectDetails
                        )
                    }
                }
                .padding(24)
            }
            .background(Color(nsColor: .textBackgroundColor))
        }
    }
}

private struct ScanSummaryHeader: View {
    @ObservedObject var viewModel: ScanViewModel

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .center, spacing: 24) {
                    HeaderMetrics(viewModel: viewModel)
                        .layoutPriority(1)

                    Spacer(minLength: 18)

                    HeaderActions(viewModel: viewModel)
                        .fixedSize(horizontal: true, vertical: false)
                }

                VStack(alignment: .leading, spacing: 12) {
                    HeaderMetrics(viewModel: viewModel)

                    HeaderActions(viewModel: viewModel)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text(viewModel.statusText)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .layoutPriority(1)

                    if viewModel.isScanning || viewModel.scanResult.scannedPathCount > 0 {
                        Text("\(viewModel.scanResult.scannedPathCount) paths scanned")
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.tertiary)
                            .lineLimit(1)
                            .fixedSize(horizontal: true, vertical: false)
                    }
                }

                if viewModel.isScanning, viewModel.progress == nil {
                    ProgressView()
                        .progressViewStyle(.linear)
                        .tint(.green)
                } else if viewModel.isScanning || viewModel.isCleaning || viewModel.progress != nil {
                    ProgressView(value: viewModel.progress ?? 0, total: 1)
                        .progressViewStyle(.linear)
                        .tint(viewModel.isCleaning ? .orange : .green)
                }
            }
        }
        .padding(.horizontal, 24)
        .padding(.vertical, 16)
        .background(Color(nsColor: .windowBackgroundColor))
    }
}

private struct HeaderMetrics: View {
    @ObservedObject var viewModel: ScanViewModel

    var body: some View {
        HStack(alignment: .center, spacing: 18) {
            MetricView(
                title: viewModel.isShowingScopedCleanerItems ? "Visible Reclaimable" : "Total Reclaimable",
                value: viewModel.displayedReclaimable.formattedByteCount,
                subtitle: "Found in \(viewModel.displayedItems.count) items"
            )

            Divider()
                .frame(height: 58)

            MetricView(
                title: "Selected",
                value: viewModel.displayedSelectedReclaimable.formattedByteCount,
                subtitle: "in \(viewModel.displayedSelectedItems.count) items",
                tint: viewModel.displayedSelectedReclaimable > 0 ? .green : .secondary
            )
        }
    }
}

private struct HeaderActions: View {
    @ObservedObject var viewModel: ScanViewModel

    var body: some View {
        HStack(spacing: 10) {
            HeaderCommandButton(
                title: "Scan",
                systemImage: "arrow.clockwise",
                width: 108,
                isEnabled: !viewModel.isScanning && !viewModel.isCleaning,
                isProminent: !viewModel.isScanning && !viewModel.isCleaning,
                action: { viewModel.scan() }
            )
            .keyboardShortcut("r", modifiers: .command)

            HeaderCommandButton(
                title: "Cancel",
                systemImage: "xmark",
                width: 104,
                isEnabled: viewModel.isScanning || viewModel.isCleaning,
                isProminent: false,
                action: viewModel.cancel
            )

            HeaderCommandButton(
                title: "Clean",
                systemImage: "trash",
                width: 108,
                isEnabled: viewModel.canClean,
                isProminent: viewModel.canClean,
                action: viewModel.presentConfirmation
            )
        }
    }
}

private struct HeaderCommandButton: View {
    var title: String
    var systemImage: String
    var width: CGFloat
    var isEnabled: Bool
    var isProminent: Bool
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            Label(title, systemImage: systemImage)
                .font(.callout.weight(.medium))
                .lineLimit(1)
                .frame(width: width, height: 30)
                .foregroundStyle(foregroundColor)
                .background(backgroundColor, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .stroke(borderColor, lineWidth: isProminent && isEnabled ? 0 : 1)
                }
        }
        .buttonStyle(.plain)
        .disabled(!isEnabled)
        .opacity(isEnabled ? 1 : 0.62)
        .accessibilityLabel(title)
    }

    private var foregroundColor: Color {
        if isProminent && isEnabled {
            return .white
        }

        return isEnabled ? .primary : .secondary
    }

    private var backgroundColor: Color {
        if isProminent && isEnabled {
            return .accentColor
        }

        return Color(nsColor: .controlBackgroundColor)
    }

    private var borderColor: Color {
        isEnabled ? Color(nsColor: .separatorColor) : Color(nsColor: .separatorColor).opacity(0.7)
    }
}

private struct MetricView: View {
    var title: String
    var value: String
    var subtitle: String
    var tint: Color = .primary

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .lineLimit(1)

            Text(value)
                .font(.system(size: 30, weight: .regular))
                .monospacedDigit()
                .foregroundStyle(tint)
                .lineLimit(1)
                .minimumScaleFactor(0.82)

            Text(subtitle)
                .font(.callout)
                .foregroundStyle(.secondary)
                .lineLimit(1)
        }
        .frame(minWidth: 154, maxWidth: 190, alignment: .leading)
    }
}

private struct ScanNoticeBanner: View {
    var skippedPaths: [SkippedPath]
    var permissionErrors: [PermissionIssue]
    @State private var isExpanded = false

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: permissionErrors.isEmpty ? "info.circle" : "lock.trianglebadge.exclamationmark")
                .font(.system(size: 17, weight: .medium))
                .foregroundStyle(permissionErrors.isEmpty ? Color(nsColor: .secondaryLabelColor) : Color.orange)
                .frame(width: 22)

            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                    .font(.callout.weight(.medium))

                Text(message)
                    .font(.callout)
                    .foregroundStyle(.secondary)

                if !permissionErrors.isEmpty {
                    IssueExampleList(
                        items: permissionErrors.prefix(3).map { IssueExample(path: $0.url.path(percentEncoded: false), detail: $0.message) }
                    )
                } else if !skipGroups.isEmpty {
                    DisclosureGroup(isExpanded: $isExpanded) {
                        VStack(alignment: .leading, spacing: 6) {
                            ForEach(skipGroups.prefix(isExpanded ? 6 : 2)) { group in
                                HStack(alignment: .firstTextBaseline, spacing: 8) {
                                    Text("\(group.count)")
                                        .font(.caption.monospacedDigit())
                                        .foregroundStyle(.secondary)
                                        .frame(width: 36, alignment: .trailing)

                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(group.reason)
                                            .font(.caption)
                                            .lineLimit(2)

                                        Text(group.examplePath)
                                            .font(.caption)
                                            .foregroundStyle(.secondary)
                                            .lineLimit(1)
                                            .truncationMode(.middle)
                                            .help(group.examplePath)
                                    }
                                }
                            }

                            if skipGroups.count > 6, isExpanded {
                                Text("\(skipGroups.count - 6) more skipped-path groups")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }
                        .padding(.top, 4)
                    } label: {
                        Text(isExpanded ? "Hide skipped-path groups" : "Show skipped-path groups")
                            .font(.caption.weight(.medium))
                    }
                    .font(.caption)
                }
            }

            Spacer()
        }
        .padding(14)
        .background(Color(nsColor: .windowBackgroundColor))
        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .stroke(Color(nsColor: .separatorColor), lineWidth: 1)
        }
    }

    private var title: String {
        if !permissionErrors.isEmpty {
            return "\(permissionErrors.count) permission \(permissionErrors.count == 1 ? "issue" : "issues") found"
        }

        return "\(skippedPaths.count) skipped \(skippedPaths.count == 1 ? "path" : "paths")"
    }

    private var message: String {
        if !permissionErrors.isEmpty {
            return "Grant Full Disk Access in System Settings > Privacy & Security > Full Disk Access, then scan again."
        }

        return "Some folders are skipped when apps are running or when symbolic links would leave the scan scope."
    }

    private var skipGroups: [SkippedPathGroup] {
        let groups = Dictionary(grouping: skippedPaths) { skippedPath in
            skippedPath.reason
        }

        return groups.map { reason, paths in
            SkippedPathGroup(
                reason: reason,
                count: paths.count,
                examplePath: paths.sorted { $0.url.path < $1.url.path }.first?.url.path(percentEncoded: false) ?? ""
            )
        }
        .sorted {
            if $0.count == $1.count {
                return $0.reason < $1.reason
            }
            return $0.count > $1.count
        }
    }
}

private struct SkippedPathGroup: Identifiable {
    var id: String { reason + examplePath }
    var reason: String
    var count: Int
    var examplePath: String
}

private struct IssueExample: Identifiable {
    var id: String { path + detail }
    var path: String
    var detail: String
}

private struct IssueExampleList: View {
    var items: [IssueExample]

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            ForEach(items) { item in
                Text(item.path)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
                    .truncationMode(.middle)
                    .help(item.detail.isEmpty ? item.path : "\(item.path)\n\(item.detail)")
            }
        }
    }
}

private struct GuidanceBanner: View {
    var message: String

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: "info.circle")
                .font(.system(size: 17, weight: .medium))
                .foregroundStyle(Color(nsColor: .secondaryLabelColor))
                .frame(width: 22)

            VStack(alignment: .leading, spacing: 3) {
                Text("Focused scan required")
                    .font(.callout.weight(.medium))

                Text(message)
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }

            Spacer()
        }
        .padding(14)
        .background(Color(nsColor: .windowBackgroundColor))
        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .stroke(Color(nsColor: .separatorColor), lineWidth: 1)
        }
    }
}

private struct ResultReportBanner: View {
    var resultSummary: String
    var result: CleanResult?

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: "checkmark.circle")
                .font(.system(size: 18, weight: .medium))
                .foregroundStyle(.green)

            VStack(alignment: .leading, spacing: 2) {
                Text("Cleanup report")
                    .font(.callout.weight(.medium))

                Text(resultSummary)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Spacer()

            Text((result?.reclaimedBytes ?? 0).formattedByteCount)
                .font(.callout.monospacedDigit())
                .foregroundStyle(.green)
        }
        .padding(.horizontal, 14)
        .frame(height: 54)
        .background(Color(nsColor: .windowBackgroundColor))
        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .stroke(Color(nsColor: .separatorColor), lineWidth: 1)
        }
    }
}

private struct UtilityDestinationView: View {
    var utility: CleanerUtility
    var scanResult: ScanResult

    var body: some View {
        VStack(spacing: 0) {
            UtilityHeaderView(
                title: utility.rawValue,
                subtitle: subtitle,
                systemImage: utility.systemImage,
                tint: utility.tint,
                primaryValue: primaryValue,
                primaryLabel: primaryLabel,
                secondaryValue: secondaryValue,
                secondaryLabel: secondaryLabel,
                actionTitle: nil
            )

            Divider()

            ScrollView {
                VStack(spacing: 16) {
                    UtilityStatusSection(
                        title: primarySectionTitle,
                        rows: primaryRows
                    )

                    UtilityStatusSection(
                        title: "Safety",
                        rows: safetyRows
                    )
                }
                .padding(24)
            }
            .background(Color(nsColor: .textBackgroundColor))
        }
    }

    private var primaryValue: String {
        switch utility {
        case .duplicatesFinder:
            "0"
        case .uninstaller:
            "\(applicationRelatedItems.count)"
        case .storageAnalyzer:
            scanResult.totalReclaimable.formattedByteCount
        }
    }

    private var subtitle: String {
        switch utility {
        case .duplicatesFinder:
            "Review surface"
        case .uninstaller:
            "Application review"
        case .storageAnalyzer:
            "Storage summary"
        }
    }

    private var primaryLabel: String {
        switch utility {
        case .duplicatesFinder:
            "duplicate groups"
        case .uninstaller:
            "app-related groups"
        case .storageAnalyzer:
            "reclaimable"
        }
    }

    private var secondaryValue: String {
        switch utility {
        case .duplicatesFinder:
            scanResult.scannedPathCount == 0 ? "No scan" : "\(scanResult.scannedPathCount)"
        case .uninstaller:
            reviewItems.reclaimableByteSize.formattedByteCount
        case .storageAnalyzer:
            "\(scanResult.items.count)"
        }
    }

    private var secondaryLabel: String {
        switch utility {
        case .duplicatesFinder:
            scanResult.scannedPathCount == 0 ? "source data" : "paths indexed"
        case .uninstaller:
            "review space"
        case .storageAnalyzer:
            "groups"
        }
    }

    private var primarySectionTitle: String {
        switch utility {
        case .duplicatesFinder:
            "Duplicate Review"
        case .uninstaller:
            "Application Review"
        case .storageAnalyzer:
            "Storage Groups"
        }
    }

    private var primaryRows: [UtilityStatusRowModel] {
        switch utility {
        case .duplicatesFinder:
            [
                UtilityStatusRowModel(
                    icon: "doc.on.doc",
                    title: "No duplicate groups",
                    detail: scanResult.scannedPathCount == 0 ? "Run a scan before duplicate analysis." : "No duplicate grouping engine is connected yet.",
                    value: "0",
                    tint: .secondary
                ),
                UtilityStatusRowModel(
                    icon: "folder",
                    title: "Indexed paths",
                    detail: scanResult.scannedPathCount == 0 ? "Waiting for scan input." : "Available from the latest scan.",
                    value: "\(scanResult.scannedPathCount)",
                    tint: .accentColor
                )
            ]
        case .uninstaller:
            [
                UtilityStatusRowModel(
                    icon: "app",
                    title: "App-related cleanup groups",
                    detail: "Review app caches, simulator data, and leftovers from the scan.",
                    value: "\(applicationRelatedItems.count)",
                    tint: .accentColor
                ),
                UtilityStatusRowModel(
                    icon: "tray.and.arrow.down",
                    title: "Review-only space",
                    detail: "Ambiguous user data stays out of permanent delete.",
                    value: reviewItems.reclaimableByteSize.formattedByteCount,
                    tint: .orange
                )
            ]
        case .storageAnalyzer:
            [
                UtilityStatusRowModel(
                    icon: "sparkles",
                    title: "Junk",
                    detail: "Regenerated caches, logs, temp files, and tool caches.",
                    value: junkItems.reclaimableByteSize.formattedByteCount,
                    tint: .green
                ),
                UtilityStatusRowModel(
                    icon: "exclamationmark.circle",
                    title: "Unused / Review",
                    detail: "Downloads, archives, backups, leftovers, and large files.",
                    value: reviewItems.reclaimableByteSize.formattedByteCount,
                    tint: .orange
                )
            ]
        }
    }

    private var safetyRows: [UtilityStatusRowModel] {
        switch utility {
        case .duplicatesFinder:
            [
                UtilityStatusRowModel(icon: "checkmark.shield", title: "Manual review", detail: "Duplicate cleanup must compare exact paths before selection.", value: "Required", tint: .green),
                UtilityStatusRowModel(icon: "trash", title: "Cleanup action", detail: "Duplicate candidates should move to Trash, not permanent delete.", value: "Trash", tint: .orange)
            ]
        case .uninstaller:
            [
                UtilityStatusRowModel(icon: "person.crop.circle.badge.exclamationmark", title: "User data boundary", detail: "Application Support remains review-only because it can hold documents.", value: "Review", tint: .orange),
                UtilityStatusRowModel(icon: "xmark.shield", title: "No silent uninstall", detail: "Apps and leftovers require explicit selection and confirmation.", value: "Guarded", tint: .green)
            ]
        case .storageAnalyzer:
            [
                UtilityStatusRowModel(icon: "info.circle", title: "Informational rows", detail: "Managed storage summaries are shown without cleanup actions.", value: "Info", tint: .secondary),
                UtilityStatusRowModel(icon: "checkmark.shield", title: "Safety tiers", detail: "Safe junk and review items remain separated in totals.", value: "Active", tint: .green)
            ]
        }
    }

    private var junkItems: [ScanItem] {
        scanResult.items.filter { $0.category == .junk }
    }

    private var reviewItems: [ScanItem] {
        scanResult.items.filter { $0.category == .unusedReview || $0.risk == .review || $0.risk == .high }
    }

    private var applicationRelatedItems: [ScanItem] {
        scanResult.items.filter { item in
            item.displayName.localizedCaseInsensitiveContains("application")
                || item.displayName.localizedCaseInsensitiveContains("xcode")
                || item.displayName.localizedCaseInsensitiveContains("simulator")
                || item.displayName.localizedCaseInsensitiveContains("browser")
        }
    }
}

private struct UtilityHeaderView: View {
    var title: String
    var subtitle: String
    var systemImage: String
    var tint: Color
    var primaryValue: String
    var primaryLabel: String
    var secondaryValue: String
    var secondaryLabel: String
    var actionTitle: String?

    var body: some View {
        HStack(alignment: .center, spacing: 18) {
            Image(systemName: systemImage)
                .font(.system(size: 24, weight: .regular))
                .foregroundStyle(tint)
                .frame(width: 40, height: 40)
                .background(tint.opacity(0.12), in: RoundedRectangle(cornerRadius: 8, style: .continuous))

            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                    .font(.title3.weight(.semibold))

                Text(subtitle)
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }

            Spacer(minLength: 18)

            HeaderValue(value: primaryValue, label: primaryLabel)
            HeaderValue(value: secondaryValue, label: secondaryLabel)

            if let actionTitle {
                Button(actionTitle) {}
                    .controlSize(.large)
                    .buttonStyle(.bordered)
                    .disabled(true)
            }
        }
        .padding(.horizontal, 24)
        .padding(.vertical, 18)
        .background(Color(nsColor: .windowBackgroundColor))
    }
}

private struct HeaderValue: View {
    var value: String
    var label: String

    var body: some View {
        VStack(alignment: .trailing, spacing: 3) {
            Text(value)
                .font(.system(size: 22, weight: .regular))
                .monospacedDigit()
                .lineLimit(1)

            Text(label)
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(1)
        }
        .frame(minWidth: 96, alignment: .trailing)
    }
}

private struct UtilityStatusRowModel: Identifiable {
    var id: String { title }
    var icon: String
    var title: String
    var detail: String
    var value: String
    var tint: Color
}

private struct UtilityStatusSection: View {
    var title: String
    var rows: [UtilityStatusRowModel]

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text(title)
                    .font(.headline)

                Spacer()
            }
            .frame(height: 40)
            .padding(.horizontal, 14)

            VStack(spacing: 0) {
                ForEach(rows) { row in
                    UtilityStatusRow(row: row)
                    if row.id != rows.last?.id {
                        Divider()
                            .padding(.leading, 66)
                    }
                }
            }
            .background(Color(nsColor: .windowBackgroundColor))
            .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .stroke(Color(nsColor: .separatorColor), lineWidth: 1)
            }
        }
    }
}

private struct UtilityStatusRow: View {
    var row: UtilityStatusRowModel

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: row.icon)
                .font(.system(size: 20, weight: .regular))
                .foregroundStyle(row.tint)
                .frame(width: 36, height: 36)
                .background(row.tint.opacity(0.12), in: RoundedRectangle(cornerRadius: 7, style: .continuous))

            VStack(alignment: .leading, spacing: 3) {
                Text(row.title)
                    .font(.callout)
                    .lineLimit(1)

                Text(row.detail)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }

            Spacer(minLength: 12)

            Text(row.value)
                .font(.callout.monospacedDigit())
                .foregroundStyle(row.tint)
                .lineLimit(1)
                .frame(minWidth: 72, alignment: .trailing)
        }
        .frame(height: 62)
        .padding(.horizontal, 14)
    }
}

private struct SettingsDestinationView: View {
    var scanResult: ScanResult

    var body: some View {
        VStack(spacing: 0) {
            UtilityHeaderView(
                title: "Settings",
                subtitle: "Preferences",
                systemImage: "gearshape",
                tint: .accentColor,
                primaryValue: "Personal",
                primaryLabel: "build",
                secondaryValue: "Off",
                secondaryLabel: "sandbox",
                actionTitle: nil
            )

            Divider()

            ScrollView {
                VStack(spacing: 16) {
                    UtilityStatusSection(title: "Permissions", rows: [
                        UtilityStatusRowModel(
                            icon: fullDiskAccessIcon,
                            title: "Full Disk Access",
                            detail: fullDiskAccessDetail,
                            value: fullDiskAccessValue,
                            tint: fullDiskAccessTint
                        ),
                        UtilityStatusRowModel(icon: "externaldrive.badge.checkmark", title: "Stable app path", detail: "/Applications/MacCleaner.app", value: "Target", tint: .green),
                        UtilityStatusRowModel(icon: "signature", title: "Signing", detail: "Current debug app is signed to run locally.", value: "Ad hoc", tint: .orange)
                    ])

                    UtilityStatusSection(title: "Cleanup Defaults", rows: [
                        UtilityStatusRowModel(icon: "checkmark.shield", title: "Safe junk", detail: "Regenerated junk is selected by default after scan.", value: "On", tint: .green),
                        UtilityStatusRowModel(icon: "tray.and.arrow.down", title: "Review items", detail: "User-data-adjacent items start unselected and move to Trash.", value: "Review", tint: .orange),
                        UtilityStatusRowModel(icon: "trash.slash", title: "Trash", detail: "Trash is shown but never preselected.", value: "Off", tint: .secondary)
                    ])
                }
                .padding(24)
            }
            .background(Color(nsColor: .textBackgroundColor))
        }
    }

    private var hasScanned: Bool {
        scanResult.scannedPathCount > 0 || !scanResult.items.isEmpty || !scanResult.permissionErrors.isEmpty || !scanResult.skippedPaths.isEmpty
    }

    private var fullDiskAccessValue: String {
        if !scanResult.permissionErrors.isEmpty {
            return "Denied"
        }

        return hasScanned ? "Verified" : "Needs scan"
    }

    private var fullDiskAccessDetail: String {
        if let issue = scanResult.permissionErrors.first {
            return "Latest scan could not access \(issue.url.lastPathComponent). Recheck System Settings."
        }

        return hasScanned
            ? "Latest scan completed without permission-denied folders."
            : "Run a scan after granting access to verify permissions."
    }

    private var fullDiskAccessIcon: String {
        scanResult.permissionErrors.isEmpty ? "checkmark.shield" : "lock.trianglebadge.exclamationmark"
    }

    private var fullDiskAccessTint: Color {
        if !scanResult.permissionErrors.isEmpty {
            return .orange
        }

        return hasScanned ? .green : .secondary
    }
}

private struct CleanupGroupView: View {
    var category: CleanupCategory
    var items: [ScanItem]
    var total: Int64
    var isScanning: Bool
    var hasScanStarted: Bool
    var onToggle: (ScanItem.ID, Bool) -> Void
    var onInspect: (ScanItem.ID) -> Void

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Image(systemName: "chevron.down")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)

                Text(category.rawValue)
                    .font(.headline)

                Spacer()

                Text(total.formattedByteCount)
                    .font(.headline.monospacedDigit())
                    .foregroundStyle(.primary)
            }
            .frame(height: 40)
            .padding(.horizontal, 14)
            .background(Color(nsColor: .textBackgroundColor))

            if items.isEmpty {
                EmptyGroupRow(category: category, isScanning: isScanning, hasScanStarted: hasScanStarted)
            } else {
                VStack(spacing: 0) {
                    ForEach(items) { item in
                        CleanupItemRow(item: item, onToggle: onToggle, onInspect: onInspect)
                        if item.id != items.last?.id {
                            Divider()
                                .padding(.leading, 86)
                        }
                    }
                }
                .background(Color(nsColor: .windowBackgroundColor))
                .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .stroke(Color(nsColor: .separatorColor), lineWidth: 1)
                }
            }
        }
    }
}

private struct EmptyGroupRow: View {
    var category: CleanupCategory
    var isScanning: Bool
    var hasScanStarted: Bool

    var body: some View {
        HStack(spacing: 12) {
            if isScanning {
                ProgressView()
                    .controlSize(.small)
                    .frame(width: 44)
            } else {
                Image(systemName: category.systemImage)
                    .font(.system(size: 24))
                    .foregroundStyle(.secondary)
                    .frame(width: 44)
            }

            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                    .font(.callout)

                Text(message)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }

            Spacer()
        }
        .frame(height: 64)
        .padding(.horizontal, 14)
        .background(Color(nsColor: .windowBackgroundColor))
        .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 7, style: .continuous)
                .stroke(Color(nsColor: .separatorColor), lineWidth: 1)
        }
    }

    private var title: String {
        if isScanning {
            return "Looking for matching items"
        }

        return hasScanStarted ? "No items in this filter" : "Ready for first scan"
    }

    private var message: String {
        if isScanning {
            return "Results will appear when this scan finishes."
        }

        return hasScanStarted ? "Change the sidebar filter or run a scan again." : "Run a scan to populate this group."
    }
}

private struct CleanupItemRow: View {
    var item: ScanItem
    var onToggle: (ScanItem.ID, Bool) -> Void
    var onInspect: (ScanItem.ID) -> Void

    var body: some View {
        HStack(spacing: 0) {
            Toggle(
                "",
                isOn: Binding(
                    get: { item.isSelected },
                    set: { onToggle(item.id, $0) }
                )
            )
            .labelsHidden()
            .frame(width: 28)
            .disabled(item.cleanupAction == .informational)

            CleanupIcon(item: item)
                .frame(width: 56)

            VStack(alignment: .leading, spacing: 3) {
                Text(item.displayName)
                    .font(.callout)
                    .lineLimit(1)

                Text(item.reason)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)

                Text(item.path.path(percentEncoded: false))
                    .font(.caption)
                    .foregroundStyle(.tertiary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .help(item.path.path(percentEncoded: false))
            }

            Spacer(minLength: 16)

            VStack(alignment: .trailing, spacing: 3) {
                Text(item.allocatedSize.formattedByteCount)
                    .font(.callout.monospacedDigit())

                Text("\(max(item.includedPaths.count, 1)) \(item.includedPaths.count == 1 ? "item" : "items")")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .frame(width: 112, alignment: .trailing)

            ActionBadge(action: item.cleanupAction, risk: item.risk)
                .frame(width: 92)

            Button {
                onInspect(item.id)
            } label: {
                Image(systemName: "info.circle")
                    .font(.system(size: 17))
            }
            .buttonStyle(.borderless)
            .help("Show details")
            .frame(width: 32, height: 32)
        }
        .frame(height: 64)
        .padding(.horizontal, 14)
        .background(item.isSelected ? Color.accentColor.opacity(0.035) : Color(nsColor: .windowBackgroundColor))
        .accessibilityElement(children: .combine)
        .accessibilityLabel(item.displayName)
        .accessibilityValue("\(item.allocatedSize.formattedByteCount), \(item.risk.rawValue), \(item.cleanupAction.displayName)")
    }
}

private struct CleanupIcon: View {
    var item: ScanItem

    var body: some View {
        Image(systemName: systemImage)
            .font(.system(size: 24, weight: .regular))
            .foregroundStyle(tint)
            .frame(width: 36, height: 36)
            .background(tint.opacity(0.12), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
    }

    private var systemImage: String {
        let name = item.displayName.lowercased()
        if name.contains("trash") { return "trash" }
        if name.contains("log") { return "doc.text" }
        if name.contains("xcode") { return "hammer" }
        if name.contains("homebrew") { return "shippingbox" }
        if name.contains("disk image") { return "externaldrive" }
        if name.contains("application") { return "app" }
        if name.contains("large") { return "doc" }
        if name.contains("language") { return "globe" }
        if name.contains("time machine") { return "clock.arrow.circlepath" }
        return item.category == .junk ? "folder.fill" : "doc"
    }

    private var tint: Color {
        switch item.risk {
        case .safe:
            .accentColor
        case .review:
            .orange
        case .high:
            .red
        case .informational:
            .secondary
        }
    }
}

private struct ActionBadge: View {
    var action: CleanupAction
    var risk: CleanupRiskLevel

    var body: some View {
        Text(label)
            .font(.caption.weight(.medium))
            .lineLimit(1)
            .padding(.horizontal, 7)
            .padding(.vertical, 3)
            .foregroundStyle(foregroundColor)
            .background(foregroundColor.opacity(0.12), in: RoundedRectangle(cornerRadius: 5, style: .continuous))
    }

    private var label: String {
        switch action {
        case .permanentDelete:
            risk == .safe ? "Safe" : "Permanent"
        case .moveToTrash:
            "Review"
        case .toolCommand:
            "Disabled"
        case .informational:
            "Info"
        }
    }

    private var foregroundColor: Color {
        switch action {
        case .permanentDelete:
            risk == .safe ? .green : .red
        case .moveToTrash:
            .orange
        case .toolCommand:
            .secondary
        case .informational:
            .secondary
        }
    }
}

private struct RiskBadge: View {
    var risk: CleanupRiskLevel

    var body: some View {
        Text(risk.rawValue)
            .font(.caption.weight(.medium))
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .foregroundStyle(foregroundColor)
            .background(foregroundColor.opacity(0.12), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
    }

    private var foregroundColor: Color {
        switch risk {
        case .safe:
            .green
        case .review:
            .orange
        case .high:
            .red
        case .informational:
            .secondary
        }
    }
}

private struct ItemDetailsInspector: View {
    var item: ScanItem?

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            Text("Details")
                .font(.headline)

            if let item {
                InspectorContent(item: item)
            } else {
                VStack(alignment: .leading, spacing: 8) {
                    Image(systemName: "info.circle")
                        .font(.system(size: 28))
                        .foregroundStyle(.secondary)

                    Text("No item selected")
                        .font(.callout)

                    Text("Select an item to review exact paths and cleanup safety.")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }

            Spacer()
        }
        .padding(26)
    }
}

private struct UtilityDetailsInspector: View {
    var utility: CleanerUtility

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            Text("Details")
                .font(.headline)

            HStack(spacing: 12) {
                Image(systemName: utility.systemImage)
                    .font(.system(size: 24, weight: .regular))
                    .foregroundStyle(utility.tint)
                    .frame(width: 38, height: 38)
                    .background(utility.tint.opacity(0.12), in: RoundedRectangle(cornerRadius: 8, style: .continuous))

                VStack(alignment: .leading, spacing: 3) {
                    Text(utility.rawValue)
                        .font(.headline)

                    Text(status)
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
            }

            InspectorSection(title: "Input") {
                Text(input)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }

            InspectorSection(title: "Cleanup Boundary") {
                Text(boundary)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }

            Divider()

            InspectorSection(title: "Safety") {
                HStack(alignment: .top, spacing: 10) {
                    Image(systemName: safetyIcon)
                        .font(.system(size: 20, weight: .medium))
                        .foregroundStyle(utility.tint)

                    Text(safety)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
            }

            Spacer()
        }
        .padding(26)
    }

    private var status: String {
        switch utility {
        case .duplicatesFinder:
            "Analysis surface"
        case .uninstaller:
            "Review surface"
        case .storageAnalyzer:
            "Summary surface"
        }
    }

    private var input: String {
        switch utility {
        case .duplicatesFinder:
            "Uses scan output as source data for duplicate candidates."
        case .uninstaller:
            "Uses application-related scan groups and review-only leftovers."
        case .storageAnalyzer:
            "Uses the latest scan totals grouped by safety category."
        }
    }

    private var boundary: String {
        switch utility {
        case .duplicatesFinder:
            "Duplicate candidates should be moved to Trash after review."
        case .uninstaller:
            "App leftovers are never treated as regenerated junk by default."
        case .storageAnalyzer:
            "Storage summaries do not create cleanup actions on their own."
        }
    }

    private var safetyIcon: String {
        switch utility {
        case .duplicatesFinder:
            "doc.on.doc"
        case .uninstaller:
            "checkmark.shield"
        case .storageAnalyzer:
            "info.circle"
        }
    }

    private var safety: String {
        switch utility {
        case .duplicatesFinder:
            "Duplicate cleanup needs exact-path review before any file is selected."
        case .uninstaller:
            "Application Support can contain documents, so the UI keeps it in review-only territory."
        case .storageAnalyzer:
            "Analyzer rows are informational unless a concrete cleaner item is selected elsewhere."
        }
    }
}

private struct SettingsDetailsInspector: View {
    var scanResult: ScanResult

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            Text("Details")
                .font(.headline)

            HStack(spacing: 12) {
                Image(systemName: "gearshape")
                    .font(.system(size: 24, weight: .regular))
                    .foregroundStyle(Color.accentColor)
                    .frame(width: 38, height: 38)
                    .background(Color.accentColor.opacity(0.12), in: RoundedRectangle(cornerRadius: 8, style: .continuous))

                VStack(alignment: .leading, spacing: 3) {
                    Text("Settings")
                        .font(.headline)

                    Text("Personal build")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
            }

            InspectorSection(title: "Full Disk Access") {
                Text(fullDiskAccessDetail)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }

            InspectorSection(title: "Cleanup Defaults") {
                Text("Safe regenerated junk can be preselected; review items stay unselected and move to Trash.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }

            Divider()

            InspectorSection(title: "Build") {
                Text("This debug build is sandbox-free for local testing and currently signed to run locally.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }

            Spacer()
        }
        .padding(26)
    }

    private var hasScanned: Bool {
        scanResult.scannedPathCount > 0 || !scanResult.items.isEmpty || !scanResult.permissionErrors.isEmpty || !scanResult.skippedPaths.isEmpty
    }

    private var fullDiskAccessDetail: String {
        if let issue = scanResult.permissionErrors.first {
            return "Latest scan hit a permission denial at \(issue.url.path(percentEncoded: false)). Recheck Full Disk Access for /Applications/MacCleaner.app."
        }

        if hasScanned {
            return "Latest scan completed without permission-denied folders. Keep testing the stable installed copy at /Applications/MacCleaner.app."
        }

        return "Run a scan after granting access to verify the stable installed copy at /Applications/MacCleaner.app."
    }
}

private struct InspectorContent: View {
    var item: ScanItem

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            HStack(spacing: 14) {
                CleanupIcon(item: item)

                VStack(alignment: .leading, spacing: 4) {
                    Text(item.displayName)
                        .font(.headline)
                        .lineLimit(2)

                    HStack(spacing: 6) {
                        RiskBadge(risk: item.risk)

                        Text("\(item.allocatedSize.formattedByteCount) \(item.isSelected ? "selected" : "available")")
                            .font(.callout.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                }

                Spacer()
            }

            InspectorSection(title: "Why") {
                Text(item.reason)
            }

            InspectorSection(title: "What's Included") {
                VStack(alignment: .leading, spacing: 5) {
                    ForEach(includedDescriptions, id: \.self) { line in
                        Label(line, systemImage: "circle.fill")
                            .font(.caption)
                            .labelStyle(.titleAndIcon)
                    }
                }
                .foregroundStyle(.secondary)
            }

            InspectorSection(title: "Top Locations") {
                VStack(alignment: .leading, spacing: 9) {
                    if item.includedPaths.isEmpty {
                        LocationRow(url: item.path, byteSize: item.allocatedSize)
                    } else {
                        ForEach(item.includedPaths.prefix(5)) { path in
                            LocationRow(url: path.url, byteSize: path.allocatedSize)
                        }
                    }

                    if item.includedPaths.count > 5 {
                        Button("Show all (\(item.includedPaths.count))") {}
                            .buttonStyle(.link)
                    }
                }
            }

            Divider()

            InspectorSection(title: "Safety") {
                HStack(alignment: .top, spacing: 10) {
                    Image(systemName: safetyIcon)
                        .foregroundStyle(safetyColor)
                        .font(.system(size: 20, weight: .medium))

                    VStack(alignment: .leading, spacing: 5) {
                        Text(safetyTitle)
                            .font(.callout.weight(.medium))
                            .foregroundStyle(safetyColor)

                        Text(safetyDescription)
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                }
            }
        }
        .font(.subheadline)
    }

    private var includedDescriptions: [String] {
        switch item.cleanupAction {
        case .permanentDelete:
            item.risk == .safe
                ? ["Only listed stale file targets", "Parent folders are kept", "Regenerated cache, log, or temp data"]
                : ["Trash contents selected manually", "Permanent deletion requires confirmation"]
        case .moveToTrash:
            ["Reviewable user files", "Moved to Trash in a real cleanup", "Not selected by default"]
        case .toolCommand:
            ["Tool-managed cache", "Command cleanup disabled", "Shown for review only"]
        case .informational:
            ["Storage information", "Managed by macOS", "No cleanup action"]
        }
    }

    private var safetyIcon: String {
        switch item.cleanupAction {
        case .permanentDelete:
            item.risk == .safe ? "checkmark.shield.fill" : "exclamationmark.triangle.fill"
        case .moveToTrash:
            "tray.and.arrow.down"
        case .toolCommand:
            "terminal"
        case .informational:
            "info.circle"
        }
    }

    private var safetyColor: Color {
        switch item.cleanupAction {
        case .permanentDelete:
            item.risk == .safe ? .green : .red
        case .moveToTrash:
            .orange
        case .toolCommand:
            .secondary
        case .informational:
            .secondary
        }
    }

    private var safetyTitle: String {
        switch item.cleanupAction {
        case .permanentDelete:
            item.risk == .safe ? "Safe to Clean" : "Permanent Delete"
        case .moveToTrash:
            "Review Before Cleaning"
        case .toolCommand:
            "Command Disabled"
        case .informational:
            "Managed by macOS"
        }
    }

    private var safetyDescription: String {
        switch item.cleanupAction {
        case .permanentDelete:
            item.risk == .safe
                ? "Only the listed scanner file targets are permanently deleted after confirmation; parent folders are retained."
                : "This item is intentionally unselected because permanent deletion cannot be undone."
        case .moveToTrash:
            "Review items move to Trash after confirmation so they can be recovered."
        case .toolCommand:
            "Mac Cleaner will skip tool commands in this build and record them as not cleaned."
        case .informational:
            "This row is shown for awareness only and is not cleaned automatically."
        }
    }
}

private struct InspectorSection<Content: View>: View {
    var title: String
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title)
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)

            content
                .foregroundStyle(.primary)
        }
    }
}

private struct LocationRow: View {
    var url: URL
    var byteSize: Int64

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(url.path(percentEncoded: false))
                .font(.subheadline)
                .lineLimit(1)
                .truncationMode(.middle)
                .help(url.path(percentEncoded: false))

            Spacer(minLength: 6)

            Text(byteSize.formattedByteCount)
                .font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)
        }
    }
}

private struct CleanupConfirmationSheet: View {
    var preflight: CleanupPreflight
    var onCancel: () -> Void
    var onConfirm: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack(spacing: 12) {
                Image(systemName: "trash")
                    .font(.system(size: 24))
                    .foregroundStyle(.red)
                    .frame(width: 36, height: 36)

                VStack(alignment: .leading, spacing: 3) {
                    Text("Clean Allowed Items?")
                        .font(.headline)

                    Text("Only allowed cleanup targets will run; blocked and informational rows are skipped.")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
            }

            VStack(spacing: 10) {
                ConfirmationSummaryRow(
                    title: "Permanent delete",
                    subtitle: "\(summary.permanentDelete.targetCount) targets",
                    size: summary.permanentDelete.allocatedSize,
                    tint: .red
                )

                ConfirmationSummaryRow(
                    title: "Move to Trash",
                    subtitle: "\(summary.moveToTrash.targetCount) targets",
                    size: summary.moveToTrash.allocatedSize,
                    tint: .orange
                )

                ConfirmationSummaryRow(
                    title: "Tool commands",
                    subtitle: "\(summary.toolCommand.targetCount) commands",
                    size: summary.toolCommand.allocatedSize,
                    tint: .secondary
                )

                ConfirmationSummaryRow(
                    title: "Skipped / blocked",
                    subtitle: "\(preflight.nonExecutableTargetCount) not cleaned",
                    size: preflight.nonExecutableAllocatedSize,
                    tint: .secondary
                )
            }

            if preflight.nonExecutableTargetCount > 0 {
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(preflight.blockedTargets.prefix(3)) { blockedTarget in
                        Text("\(blockedTarget.target.displayName): \(blockedTarget.reason)")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(2)
                    }

                    ForEach(preflight.plannerSkippedItems.prefix(max(0, 3 - preflight.blockedTargets.count))) { skippedItem in
                        Text("\(skippedItem.displayName): \(skippedItem.reason)")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(2)
                    }

                    if preflight.nonExecutableTargetCount > 3 {
                        Text("\(preflight.nonExecutableTargetCount - 3) more targets will be reported as skipped.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                .padding(10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
            }

            Text("Permanent deletion cannot be undone. Safe rows delete only concrete scanner file targets; review rows move to Trash when enabled.")
                .font(.caption)
                .foregroundStyle(.secondary)

            HStack {
                Spacer()

                Button("Cancel", action: onCancel)
                    .keyboardShortcut(.cancelAction)

                Button("Clean Allowed Items", action: onConfirm)
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(24)
    }

    private var summary: CleanupConfirmationSummary {
        preflight.executableSummary
    }
}

private struct ConfirmationSummaryRow: View {
    var title: String
    var subtitle: String
    var size: Int64
    var tint: Color

    var body: some View {
        HStack(spacing: 10) {
            Circle()
                .fill(tint)
                .frame(width: 8, height: 8)

            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.callout.weight(.medium))

                Text(subtitle)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Spacer()

            Text(size.formattedByteCount)
                .font(.callout.monospacedDigit())
                .foregroundStyle(size > 0 ? tint : .secondary)
        }
        .padding(.horizontal, 12)
        .frame(height: 46)
        .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
    }
}

#Preview {
    CleanerShellView()
}
