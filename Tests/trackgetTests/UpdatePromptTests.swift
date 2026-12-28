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

	@Test func asksForAppUpdate() {
		let model = model()
		let address = URL(fileURLWithPath: "/TrackGet.zip")
		model.app_update = AppRelease(version: "9.0.0", zip_url: address, checksum_url: address)
		#expect(model.should_offer_update)
	}
}
