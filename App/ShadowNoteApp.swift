import SwiftUI

@main
struct ShadowNoteApp: App {
    @State private var model = LibraryModel()

    var body: some Scene {
        WindowGroup {
            MainView()
                .environment(model)
                .preferredColorScheme(.dark)
        }
    }
}
