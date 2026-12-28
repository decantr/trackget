import SwiftUI

@main
struct TrackgetApp: App {
	var body: some Scene {
		Window("TrackGet", id: "main") {
			ContentView()
		}
		.windowResizability(.contentMinSize)

		Settings {
			SettingsView()
		}
	}
}
