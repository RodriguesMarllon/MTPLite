import SwiftUI

@main
struct MTPLiteApp: App {
    @StateObject private var model = BrowserModel()

    var body: some Scene {
        WindowGroup("MTP Lite") {
            ContentView()
                .environmentObject(model)
                .frame(minWidth: 520, minHeight: 420)
        }
    }
}
