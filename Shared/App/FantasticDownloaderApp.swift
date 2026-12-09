import SwiftUI

@main
struct FantasticDownloaderApp: App {
    @State private var manager = DownloadManager()

    var body: some Scene {
        #if os(macOS)
        WindowGroup {
            ContentView()
                .environment(manager)
                .frame(minWidth: 460, minHeight: 720)
        }
        .windowStyle(.hiddenTitleBar)
        .defaultSize(width: 540, height: 900)
        .commands {
            CommandGroup(replacing: .newItem) {}
        }

        Settings {
            SettingsView()
        }
        #else
        WindowGroup {
            ContentView()
                .environment(manager)
        }
        #endif
    }
}
