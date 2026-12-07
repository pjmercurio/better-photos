import SwiftUI

@main
struct PaulPhotosApp: App {
    @State private var library = PhotoLibrary()

    init() {
        Avenir.styleNavigationBars()
    }

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(library)
        }
    }
}
