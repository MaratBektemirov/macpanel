import AppKit
import SwiftUI

@main
struct MacPanelApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate

    var body: some Scene {
        MenuBarExtra {
            FanPanel(model: FanModel.shared)
        } label: {
            MenuBarLabel(model: FanModel.shared)
        }
        .menuBarExtraStyle(.window)
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
        // Hand the fan back to automatic before the Mac sleeps, so the last manual
        // target is not left in the SMC across sleep.
        NSWorkspace.shared.notificationCenter.addObserver(
            self,
            selector: #selector(systemWillSleep),
            name: NSWorkspace.willSleepNotification,
            object: nil
        )
    }

    @MainActor @objc private func systemWillSleep() {
        FanModel.shared.setAuto(id: nil)
    }

    func applicationWillTerminate(_ notification: Notification) {
        FanModel.shared.setAuto(id: nil)
    }
}

struct MenuBarLabel: View {
    var model: FanModel

    var body: some View {
        Text(model.badge)
    }
}
