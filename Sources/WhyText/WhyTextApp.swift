import AppKit
import SwiftUI

@MainActor
public enum WhyTextAppLauncher {
    public static func run() {
        WhyTextApp.main()
    }
}

@MainActor
struct WhyTextApp: App {
    @StateObject private var appModel: AppModel

    init() {
        NSApplication.shared.setActivationPolicy(.accessory)
        let model: AppModel
        if UISnapshotHarness.isActive {
            model = UISnapshotHarness.makeModel()
            DispatchQueue.main.async { UISnapshotHarness.run(model: model) }
        } else {
            model = AppModel()
        }
        _appModel = StateObject(wrappedValue: model)
    }

    var body: some Scene {
        MenuBarExtra {
            MenuBarView()
                .environmentObject(appModel)
        } label: {
            Image(nsImage: MenuBarIcon.image)
        }
        .menuBarExtraStyle(.menu)

        Settings {
            SettingsView()
                .environmentObject(appModel)
        }
    }
}
