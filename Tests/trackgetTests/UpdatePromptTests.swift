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

	@Test(arguments: [
		("2026.12.01", "2026.12.01", nil),
		("2026.12.01", "2026.12.20", "Update yt-dlp to 2026.12.20"),
		("2026.12.01", nil, "Update yt-dlp"),
		("", "2026.12.01", "Reinstall yt-dlp"),
	] as [(String, String?, String?)])
	func offersYtDlpActionOnlyWhenNeeded(installed: String, latest: String?, action: String?) {
		let model = model(installed: installed, latest: latest)
		#expect(model.ytdlp_action == nil)
		model.was_ytdlp_checked = true
		#expect(model.ytdlp_action == action)
	}

	@Test func offersToInstallMissingToolsFirst() {
		let model = model(installed: "")
		model.was_ytdlp_checked = true
		model.has_missing_tools = true
		#expect(model.ytdlp_action == "Install missing tools")
	}

	@Test func isReadyOnlyWithAnUpdatedYtDlpThatStarts() {
		#expect(model().is_ytdlp_ready)
		#expect(!model(installed: "").is_ytdlp_ready)
		#expect(!model(latest: "2026.12.20").is_ytdlp_ready)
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

	@Test func namesTheMissingTool() async {
		await #expect { try await toolVersion(URL(fileURLWithPath: "/none/yt-dlp_macos")) } throws: {
			$0.localizedDescription == "yt-dlp is missing, install the missing tools first"
		}
	}

	@Test func asksForAppUpdate() {
		let model = model()
		let address = URL(fileURLWithPath: "/TrackGet.zip")
		model.app_update = AppRelease(version: "9.0.0", zip_url: address, checksum_url: address)
		#expect(model.should_offer_update)
	}
}
