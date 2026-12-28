import Foundation
import Testing
@testable import trackget

@MainActor
struct UpdatePromptTests {
	private func model(installed: String = "2026.12.01", latest: String? = "2026.12.01") -> Model {
		let model = Model(genres: GenreList(defaults: nil))
		model.installed_version = installed
		model.latest_version = latest
		return model
	}

	@Test func doesNotAskWithoutUpdate() {
		#expect(!model().should_offer_update)
		#expect(!model(latest: nil).should_offer_update)
	}

	@Test func asksForYtDlpUpdateUntilDeclined() {
		let model = model(latest: "2026.12.20")
		#expect(model.should_offer_update)
		model.update_declined = true
		#expect(!model.should_offer_update)
	}

	@Test func doesNotDownloadWhileBusy() async {
		let model = model()
		let song = URL(fileURLWithPath: "/song.mp3")
		model.saved_file = song
		model.busy = true
		await model.download(to: URL(fileURLWithPath: "/none"), format: .mp3, remove_non_music: false)
		#expect(model.saved_file == song)
		#expect(model.log.isEmpty)
	}

	@Test func readsToolVersion() async throws {
		#expect(try await toolVersion(URL(fileURLWithPath: "/bin/echo")) == "--version")
	}

	@Test(arguments: ["/bin/ls", "/usr/bin/true"])
	func refusesVersionOfBrokenTool(path: String) async {
		await #expect(throws: ShellError.self) {
			try await toolVersion(URL(fileURLWithPath: path))
		}
	}

	@Test func asksForAppUpdate() {
		let model = model()
		let address = URL(fileURLWithPath: "/TrackGet.zip")
		model.app_update = AppRelease(version: "9.0.0", zip_url: address, checksum_url: address)
		#expect(model.should_offer_update)
	}
}
