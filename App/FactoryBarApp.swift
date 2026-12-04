import SwiftUI

@main
struct FactoryBarApp: App {
    @NSApplicationDelegateAdaptor private var delegate: AppDelegate
    @StateObject private var model = FeedModel.shared

    var body: some Scene {
        MenuBarExtra {
            MenuContent(model: model)
        } label: {
            Image(nsImage: menuBarImage(model.state, dim: model.dim))
        }
        .menuBarExtraStyle(.window)
    }
}

/// Opens the drop-down at a project when the widget's link arrives (`factorybar://project/<name>`).
final class AppDelegate: NSObject, NSApplicationDelegate {
    func application(_ application: NSApplication, open urls: [URL]) {
        guard let name = urls.lazy.compactMap(projectName(in:)).first else { return }
        Task { @MainActor in
            FeedModel.shared.expanded = name
            openMenuBarExtra()
        }
    }
}

/// SwiftUI has no call to open a `MenuBarExtra`, so this clicks its status item, unless its window is already shown.
@MainActor
private func openMenuBarExtra() {
    let shown = NSApp.windows.contains { $0.className.contains("MenuBarExtraWindow") && $0.isVisible }
    guard !shown else { return }
    let item = NSApp.windows.lazy.filter { $0.className == "NSStatusBarWindow" }
        .compactMap { $0.value(forKey: "statusItem") as? NSStatusItem }.first
    item?.button?.performClick(nil)
}
