import Foundation
import Testing
@testable import trackget

struct InstallToolsTests {
	// CI runs this first through make test-tools, because the other suites skip without ffmpeg
	@Test(.enabled(if: ProcessInfo.processInfo.environment["INSTALL_TOOLS"] != nil))
	func installsTestTools() async throws {
		let needed = ["ffmpeg", "ffprobe"]
		for tool in Tools.missing where needed.contains(tool.name) {
			try await Tools.install(tool)
		}
		#expect(!Tools.missing.contains { needed.contains($0.name) })
	}
}
