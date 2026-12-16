import SwiftUI

// The app shell. WP-2A builds the window, the menu bar item, notifications and setup.
@main
struct HaloMain: App {
    var body: some Scene {
        WindowGroup("Halo") {
            Text("Halo")
        }
    }
}
