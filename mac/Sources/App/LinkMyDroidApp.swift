import AppKit
import SwiftUI

@MainActor
final class LinkMyDroidAppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.servicesProvider = self
        NSUpdateDynamicServices()
    }

    func application(_ application: NSApplication, open urls: [URL]) {
        for url in urls {
            AppState.shared.handleIncomingURL(url)
        }
    }

    @objc func sendFilesService(
        _ pboard: NSPasteboard,
        userData: String?,
        error: AutoreleasingUnsafeMutablePointer<NSString>
    ) {
        let urls = (pboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL]) ?? []
        guard !urls.isEmpty else { return }
        AppState.shared.sendFilesFromFinder(urls)
    }
}

@main
struct LinkMyDroidApp: App {
    @NSApplicationDelegateAdaptor(LinkMyDroidAppDelegate.self) private var appDelegate
    @State private var appState = AppState.shared
    @Environment(\.openWindow) private var openWindow
    @Environment(\.openSettings) private var openSettings

    var body: some Scene {
        Window("LinkMyDroid", id: "dashboard") {
            DashboardView(appState: appState) {
                activateAndOpenSettings()
            }
            .frame(minWidth: 900, minHeight: 640)
        }
        .windowStyle(.hiddenTitleBar)
        .defaultSize(width: 1120, height: 700)
        .handlesExternalEvents(matching: ["dashboard"])
        // Scene level, so a banner click still works when the window is closed.
        .onChange(of: appState.dashboardOpenRequests) { activateAndOpenDashboard() }

        MenuBarExtra(isInserted: $appState.showInMenuBar) {
            MenuPopoverView(
                appState: appState,
                onOpenDashboard: { activateAndOpenDashboard() },
                onOpenSettings: { activateAndOpenSettings() }
            )
        } label: {
            Image("MenuBarIcon")
                .renderingMode(.template)
                .opacity(appState.isLinked ? 1.0 : 0.48)
        }
        .menuBarExtraStyle(.window)

        Settings {
            SettingsWindowView(appState: appState)
        }
    }

    private func activateAndOpenDashboard() {
        NSApp.activate(ignoringOtherApps: true)
        openWindow(id: "dashboard")
    }

    private func activateAndOpenSettings() {
        NSApp.activate(ignoringOtherApps: true)
        openSettings()
    }
}
