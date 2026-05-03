import SwiftUI

@main
struct MacCleanerApp: App {
    var body: some Scene {
        WindowGroup("Mac Cleaner") {
            CleanerShellView()
                .preferredColorScheme(.light)
                .frame(minWidth: 1100, idealWidth: 1360, minHeight: 720, idealHeight: 900)
        }
        .defaultSize(width: 1360, height: 900)
        .windowResizability(.contentSize)
        .commands {
            CommandGroup(after: .appInfo) {
                Button("Scan") {
                    NotificationCenter.default.post(name: .startCleanerScan, object: nil)
                }
                .keyboardShortcut("r", modifiers: .command)
            }
        }
    }
}

extension Notification.Name {
    static let startCleanerScan = Notification.Name("MacCleaner.startCleanerScan")
}
