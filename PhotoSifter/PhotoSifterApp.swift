import SwiftUI

@main
struct PhotoSifterApp: App {
    var body: some Scene {
        WindowGroup("PhotoSifter") {
            RootView()
                #if os(macOS)
                .frame(minWidth: 720, minHeight: 560)
                #endif
        }
        .windowResizability(.contentMinSize)
    }
}

struct RootView: View {
    @State private var model = SifterModel()

    var body: some View {
        Group {
            switch model.state {
            case .idle:
                StartView()
            case .sifting:
                SiftView()
            case .done:
                SummaryView()
            }
        }
        .environment(model)
        .onChange(of: model.state) { _, newValue in
            if newValue != .idle {
                Task { await model.refreshAlbums() }
            }
        }
    }
}
