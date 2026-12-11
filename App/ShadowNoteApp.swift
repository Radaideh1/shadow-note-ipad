import SwiftUI

@main
struct ShadowNoteApp: App {
    @State private var model = LibraryModel()
    @State private var theme = ThemeStore.shared

    var body: some Scene {
        WindowGroup {
            MainView()
                .environment(model)
                .preferredColorScheme(theme.palette.scheme)
        }
    }
}
