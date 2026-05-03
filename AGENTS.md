# Mac Cleaner App Plan

## Summary

Build a native SwiftUI macOS cleaner in `/Users/abhirhamsavarap/Projects/mac_cleaner`. The workspace is currently empty, and this machine has macOS 26.4.1, Xcode 26.0.1, and Swift 6.2, so the app should be a greenfield native Mac app.

The app will scan, group, explain, let you select/deselect, then clean with a two-step strategy:

- **Junk**: regenerated caches, logs, temp files, browser caches, package-manager caches.
- **Unused / Review**: downloads/installers, old large files, app leftovers, Xcode archives/simulators/backups, Time Machine snapshot info.

## UI Design Skill

Before any UI, UX, SwiftUI layout, visual polish, screenshot comparison, dialog, progress/result state, or component work, load and follow the project UI skill:

- `/Users/abhirhamsavarap/.agents/skills/mac-cleaner-native-ui/SKILL.md`

That skill codifies the selected Direction 1 design language: native light-mode macOS utility, calm sidebar, compact operational header, grouped cleanup checklist, safety-forward badges, and a right-side details inspector.

Use this mockup as the canonical visual reference for UI decisions and screenshot comparison:

- `/Users/abhirhamsavarap/Projects/mac_cleaner/design/mockups/native-utility-direction.png`

The product safety rules in this file remain authoritative. The UI skill fills in the visual system, component behavior, spacing, typography, and interaction patterns wherever this plan does not specify them.

## Research Basis

Use Apple and tool-author guidance as the safety line:

- Apple says caches are regenerated and app cache files belong in `~/Library/Caches`; logs belong in `Library/Logs`; `Application Support` can include user data, so treat it as review-only: [Apple File System Guide](https://developer.apple.com/library/archive/documentation/FileManagement/Conceptual/FileSystemProgrammingGuide/MacOSXDirectories/MacOSXDirectories.html).
- Apple's storage guidance calls out Downloads, old device backups, unused apps, Trash, media, and System Data as common space targets: [Free up storage space on Mac](https://support.apple.com/en-us/102624).
- Time Machine local snapshots are counted as available storage and auto-managed, so show them as informational/review-only, not default-cleaned: [Apple Time Machine local snapshots](https://support.apple.com/en-us/102154).
- Browser/dev/package caches use official paths or commands where possible: [Homebrew cleanup](https://docs.brew.sh/Manpage), [npm cache](https://docs.npmjs.com/cli/v7/commands/npm-cache/), [pip cache](https://pip.pypa.io/en/stable/topics/caching/), [Chromium cache directory](https://chromium.googlesource.com/chromium/src/+/112.0.5615.165/docs/user_data_dir.md?autodive=0%2F%2F).

## Key Changes

Create a native SwiftUI app with App Sandbox disabled for this personal utility build. Use normal macOS privacy prompts and an optional Full Disk Access guidance screen only when broader folders are denied.

## Issue-First Fix Workflow

Before fixing scanner, cleanup, UI, or install-readiness problems, Codex must first audit the current app behavior and update `issues.md` with only the remaining open issues. Remove completed/stale items from `issues.md` during that audit so the file is the live source of truth for the next implementation pass.

After `issues.md` is current, fix the listed issues in priority order, starting with safety and destructive-action risks before polish or feature depth. As each issue is fixed and verified, remove it from `issues.md`; do not leave checked-off completed items behind unless the user explicitly asks for a historical checklist. Run the appropriate tests/build after fixes, and for manual app testing refresh `/Applications/MacCleaner.app` through the stable install workflow.

## Full Disk Access Development Workflow

macOS Full Disk Access is tracked by TCC against the launched app bundle identity and signing state. Rebuilt development apps inside `DerivedData` can lose access because the bundle is disposable and may be re-signed or replaced in a way macOS treats as a different app.

For manual testing that needs Full Disk Access:

- Build normally into `DerivedData`, but do not grant Full Disk Access to the `DerivedData` copy.
- Whenever Codex runs a build for manual testing, it must refresh the stable installed copy too. Use `scripts/dev-build-install.sh` instead of a bare `xcodebuild build` for this workflow.
- Install or copy the built app to one stable path, preferably `/Applications/MacCleaner.app`.
- Grant Full Disk Access to `/Applications/MacCleaner.app` in System Settings.
- Always launch the `/Applications/MacCleaner.app` copy for manual privacy-permission testing.
- After rebuilds, refresh that stable app copy and keep the signing identity consistent. Prefer an Apple Development signing identity or another stable local signing identity over changing ad-hoc signatures.
- If Full Disk Access appears to disappear after a rebuild, assume the permission was attached to a different app copy or signing identity. Reinstall to the stable path, quit/reopen the app, and verify the Full Disk Access entry points to `/Applications/MacCleaner.app`.

The preferred pro workflow is: run `scripts/dev-build-install.sh`, grant Full Disk Access to `/Applications/MacCleaner.app` once, then test only that installed app.

Add core models:

- `CleanupRule`: path roots, matcher, category, risk level, default selection, age threshold, and delete mode.
- `ScanItem`: display name, path, size, reason, category, selected state, risk, and cleanup action.
- `CleanupAction`: `permanentDelete`, `moveToTrash`, `toolCommand`, or `informational`.
- `ScanResult` and `CleanResult`: totals, skipped paths, permission errors, and per-item results.

Implement scanners:

- Efficient async file walking with cancellation, progress, allocated-size accounting, no symlink following, permission-denial capture, and active-app detection for browser/app caches.
- Default-selected safe junk: stale user caches, stale temp files, old logs, browser caches when the browser is closed, Homebrew cleanup candidates, npm/pip caches, Xcode DerivedData and Xcode caches.
- Review-only unused items: Downloads installers/archives older than 30 days, large old files, app leftovers from absent apps, iOS backups, Xcode Archives, simulator devices, Mail downloads, and Time Machine snapshot summaries.

Implement cleaning:

- Permanent delete only selected regenerated junk/cache/temp/log/tool-cache items.
- Move review/unused items to Trash.
- Show `~/.Trash` as a Junk row, but leave it unselected by default because emptying Trash is permanent.
- Confirmation sheet must separate "Permanent delete" and "Move to Trash" totals before running.
- Post-clean report shows removed, trashed, skipped, failed, and space reclaimed.

Implement UI:

- First screen is the actual cleaner, not a landing page.
- Left side: scan scope and category filters.
- Main area: grouped checklist under **Junk** and **Unused / Review**, with size, reason, path, last modified/accessed, risk badge, and cleanup action.
- Header: total reclaimable, selected reclaimable, Scan, Cancel, Clean.
- Details drawer: exact paths and why the item is considered junk/reviewable.
- Progress and result views must keep showing what is being removed.

## Test Plan

- Unit-test rule matching, age thresholds, default selection, grouped totals, two-step delete planning, and active-app skip behavior.
- Use temp-directory fixtures for scanner tests: nested files, symlinks, denied folders, packages, empty folders, huge sparse-ish files, and stale/recent timestamps.
- Use mock deletion executors for permanent delete, Trash move, and command-based cleanup.
- Manual acceptance on macOS 26.4.1: scan without Full Disk Access, scan with user-granted home/Library/Downloads access, deselect items, clean only fixture-safe paths, verify report and no UI freezes.
- Build verification with Xcode plus Swift unit tests.

## Assumptions

- "Professional grade scope" means comprehensive but safety-tiered: broad detection, conservative defaults, and no silent deletion of user data.
- This is a personal native app, not a Mac App Store sandboxed product.
- v1 will not install a privileged helper or clean other users' home folders.
- Time Machine snapshots are shown with guidance, not automatically deleted.
