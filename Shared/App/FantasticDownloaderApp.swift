import SwiftUI

@main
struct FantasticDownloaderApp: App {
    @State private var manager = DownloadManager()

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environment(manager)
                #if os(macOS)
                .frame(minWidth: 460, minHeight: 720)
                #endif
        }
        #if os(macOS)
        .windowStyle(.hiddenTitleBar)
        .defaultSize(width: 540, height: 900)
        .commands {
            CommandGroup(replacing: .newItem) {}
        }

        Settings {
            SettingsView()
        }
        #endif
    }
}
