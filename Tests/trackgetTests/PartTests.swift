import Testing
@testable import trackget

struct PartTests {
	@Test func decodesChapters() {
		let json = #"[{"start_time": 0.0, "title": "Intro", "end_time": 12.5}, {"start_time": 12.5, "title": "Be My Baby", "end_time": 200.0}]"#
		#expect(decodeChapters(json) == [
			Chapter(start_time: 0, end_time: 12.5, title: "Intro"),
			Chapter(start_time: 12.5, end_time: 200, title: "Be My Baby"),
		])
		#expect(decodeChapters("").isEmpty)
	}

	@Test(arguments: [(2.0, 0.0), (10.0, 6.0), (100.0, 96.0), (150.0, 116.0), (300.0, 256.0)])
	func shiftsTimeAfterRemovedSegments(time: Double, expected: Double) {
		let removed = [
			Chapter(start_time: 0, end_time: 4, title: nil),
			Chapter(start_time: 120, end_time: 160, title: nil),
			Chapter(start_time: 130, end_time: 140, title: nil),
		]
		#expect(shiftTime(time, removed: removed) == expected)
	}

	@Test(arguments: [("0:00", 0.0), ("2:28", 148.0), ("1:02:05", 3725.0), ("95", 95.0), ("2:28.5", 148.5)])
	func parsesClock(text: String, expected: Double) {
		#expect(parseClock(text) == expected)
	}

	@Test(arguments: ["", "2:", "a:10", "1:2:3:4", "-5"])
	func rejectsBadClock(text: String) {
		#expect(parseClock(text) == nil)
	}

	@Test(arguments: [(5.0, "0:05"), (65.4, "1:05"), (3725.0, "1:02:05")])
	func formatsClockTime(seconds: Double, expected: String) {
		#expect(clockTime(seconds) == expected)
	}

	@Test func numbersIncludedParts() {
		#expect(defaultTrackNumbers([true, false, true, true]) == ["1/3", "", "2/3", "3/3"])
		#expect(defaultTrackNumbers([false]) == [""])
	}

	@Test func givesMedleyPartsTheTrackOfTheAlbum() {
		let parts = [(included: true, title: "Foreplay"), (included: true, title: "Long Time")]
		#expect(partTracks(parts, of: "Foreplay / Long Time", track: "3/8") == ["3/8", "3/8"])
		#expect(partTracks([parts[0], (false, "Other")], of: "Foreplay / Long Time", track: "3/8") == ["3/8", ""])
		#expect(partTracks(parts, of: "Foreplay / Long Time", track: "") == ["1/2", "2/2"])
		#expect(partTracks(parts, of: "Boston (Full Album)", track: "3/8") == ["1/2", "2/2"])
		#expect(partTracks(parts + [(true, "Smokin'")], of: "Foreplay / Long Time", track: "3/8") == ["1/3", "2/3", "3/3"])
	}

	@MainActor
	@Test func writesTrackAndDiscOfMedleyParts() {
		let model = Model(genres: GenreList(defaults: nil))
		model.title = "Foreplay / Long Time"
		model.track_number = "3/8"
		model.disc_number = "1/1"
		model.setSplit(true)
		#expect(model.part_tracks == ["3/8", "3/8"])
		func tags(_ key: String) -> String? {
			model.partTags(model.parts[1], track: "3/8", ext: "mp3").first { $0.0 == key }?.1
		}
		#expect(tags("track") == "3/8")
		#expect(tags("disc") == "1/1")
		model.parts[1].title = "Smokin'"
		model.parts[1].track = "7"
		#expect(tags("track") == "7")
		#expect(tags("disc") == "")
	}

	@MainActor
	@Test func numbersPartsThatAreSeparateTracks() {
		let model = Model(genres: GenreList(defaults: nil))
		model.title = "Rock You / Champions"
		model.setSplit(true)
		model.useAlbum(AppleAlbum(name: "A", artist: "A", release_date: "1977", track_number: "", disc_count: 1, part_tracks: ["rockyou": "1/11"]))
		#expect(model.part_tracks == ["1/11", ""])
		model.track_number = "5"
		#expect(model.part_tracks == ["5", "5"])

		model.useAlbum(AppleAlbum(name: "Live", artist: "A", release_date: "1979", track_number: "", disc_count: 1))
		#expect(model.part_tracks == ["", ""])
		model.useAlbum(nil)
		#expect(model.part_tracks == ["1/2", "2/2"])
		model.useAlbum(AppleAlbum(name: "Live", artist: "A", release_date: "1979", track_number: "", disc_count: 1))
		model.title = "Full Album"
		#expect(model.part_tracks == ["1/2", "2/2"])
	}

	@Test func guessesPartFromNumberedChapter() {
		#expect(guessPart(chapterTitle: "2. Be My Baby", artist: "Eddie Money") == TrackGuess(artist: "Eddie Money", title: "Be My Baby"))
		#expect(guessPart(chapterTitle: "Ronnie Spector - Be My Baby", artist: "Eddie Money") == TrackGuess(artist: "Ronnie Spector", title: "Be My Baby"))
	}
}

struct SplitTitleTests {
	@Test(arguments: [
		("Foreplay / Long Time", ["Foreplay", "Long Time"]),
		("Take Me Home Tonight/Be My Baby (feat. Ronnie Spector)", ["Take Me Home Tonight", "Be My Baby (feat. Ronnie Spector)"]),
		("24/7", ["24/7"]),
		("Midnight City", ["Midnight City"]),
	])
	func splitsTitle(title: String, expected: [String]) {
		#expect(splitTitle(title) == expected)
	}
}

struct WebAddressTests {
	@Test(arguments: ["https://www.youtube.com/watch?v=TnwqUEelQjE", "http://soundcloud.com/a/b", "https://youtu.be/abc"])
	func acceptsWebAddress(text: String) {
		#expect(isWebAddress(text))
	}

	@Test(arguments: ["Foreplay / Long Time", "youtube.com/watch?v=abc", "https://a.com/x https://b.com/y", "ftp://example.com/a", "https://localhost/a", ""])
	func rejectsOtherText(text: String) {
		#expect(!isWebAddress(text))
	}
}
