import Foundation

// ffmpeg takes tag values as plain arguments, which avoids yt-dlp's --parse-metadata escaping rules; an empty value removes the tag
@MainActor
func writeAudio(
	from source: URL,
	to target: URL,
	tags: [(String, String)],
	cover: URL? = nil,
	range: (Double, Double?)? = nil,
	encoder: [String] = [],
	log: (String) -> Void
) async throws {
	let ext = target.pathExtension.lowercased()
	let is_ogg = ["opus", "ogg", "oga"].contains(ext)
	let uses_vorbis_tags = is_ogg || ext == "flac"
	let metadata_file = is_ogg ? try await oggMetadataFile(source, cover: cover, keeps_chapters: range == nil) : nil
	defer { metadata_file.map { try? FileManager.default.removeItem(at: $0) } }

	var arguments = ["-nostdin", "-y", "-v", "error"]
	// Seeking on the input keeps the cover art stream, which starts at zero
	if let (start, end) = range {
		arguments += ["-ss", String(format: "%.3f", start)]
		if let end {
			arguments += ["-to", String(format: "%.3f", end)]
		}
	}
	// Only audio and cover art: m4a keeps chapters in a data stream that ffmpeg cannot copy back
	arguments += ["-i", source.path]
	if let metadata_file {
		arguments += ["-f", "ffmetadata", "-i", metadata_file.path, "-map_metadata", "1"]
	} else if let cover {
		arguments += ["-i", cover.path]
	}
	// Each file type has its own tag names, so a conversion writes only the given tags; a plain -1 also drops the chapter names
	if !encoder.isEmpty {
		arguments += ["-map_metadata:s:a", "-1"] + (metadata_file == nil ? ["-map_metadata:g", "-1"] : [])
	}
	arguments += ["-map", "0:a"]
	if !is_ogg {
		arguments += cover == nil
			? ["-map", "0:v?"]
			: ["-map", "1:v", "-disposition:v", "attached_pic", "-metadata:s:v", "comment=Cover (front)"]
	}
	arguments += ["-c", "copy"] + encoder
	if range != nil || is_ogg {
		arguments += ["-map_chapters", "-1"]
	}
	// A copied flac stream keeps the full-length header; flac to flac is lossless
	if range != nil && ext == "flac" {
		arguments += ["-c:a", "flac"]
	}
	// Ogg tags belong to the stream, and a copied stream tag wins over a container tag
	let tag_option = is_ogg ? "-metadata:s:a:0" : "-metadata"
	for (key, value) in uses_vorbis_tags ? tags.flatMap(vorbisTags) : tags {
		arguments += [tag_option, "\(key)=\(trimmed(value))"]
	}
	if ext == "mp3" {
		arguments += ["-id3v2_version", "3"]
	}
	arguments.append(target.path)

	var last_line = ""
	let status = try await runProcess(Tools.path("ffmpeg"), arguments) { line in
		last_line = line
		log(line)
	}
	if status != 0 {
		try? FileManager.default.removeItem(at: target)
		throw ShellError(message: "ffmpeg failed: \(last_line)")
	}
}

// ffmpeg itself writes chapters that start in the second half of a second one second late
func oggChapterMetadata(_ chapters: [Chapter]) -> String {
	chapters.enumerated().map { index, chapter in
		let key = String(format: "CHAPTER%03d", index)
		let milliseconds = max(0, Int((chapter.start_time * 1000).rounded()))
		let seconds = milliseconds / 1000
		let time = String(format: "%02d:%02d:%02d.%03d", seconds / 3600, seconds / 60 % 60, seconds % 60, milliseconds % 1000)
		let name = chapterName(chapter).replacing(/[=;#\\]/) { "\\\($0.0)" }
		// ffmpeg joins a line that ends in a backslash with the next one, even an escaped backslash
		return "\(key)=\(time)\n\(key)NAME=\(name)\(name.hasSuffix("\\") ? " " : "")\n"
	}.joined()
}

private func chapterName(_ chapter: Chapter) -> String {
	trimmed((chapter.title ?? "").split(whereSeparator: \.isNewline).joined(separator: " "))
}

func hasSameChapters(_ before: [Chapter], _ after: [Chapter]) -> Bool {
	before.count == after.count && zip(before, after).allSatisfy { old, new in
		abs(old.start_time - new.start_time) < 0.1 && (chapterName(old).isEmpty || chapterName(old) == chapterName(new))
	}
}

// MP3 and M4A keep "3/8" in one field, but Vorbis players expect the total in its own tag, and they disagree on its name
private func vorbisTags(_ key: String, _ value: String) -> [(String, String)] {
	guard let total_names = vorbis_totals[key] else {
		return [(key, value)]
	}
	let numbers = value.split(separator: "/", maxSplits: 1).map(String.init)
	let total = numbers.count == 2 ? numbers[1] : ""
	return [(key, numbers.first ?? "")] + total_names.map { ($0, total) }
}

private let vorbis_totals = ["track": ["TRACKTOTAL", "TOTALTRACKS"], "disc": ["DISCTOTAL", "TOTALDISCS"]]

// ffmpeg cannot write a cover art stream to Ogg, only the tag that holds the picture; a file avoids the argument size limit and keeps the order
@MainActor
private func oggMetadataFile(_ source: URL, cover: URL?, keeps_chapters: Bool) async throws -> URL {
	let info = try await readAudioInfo(source)
	let old_cover = cover == nil && info.has_cover ? try await extractCover(of: source) : nil
	defer { old_cover.map { try? FileManager.default.removeItem(at: $0) } }
	var metadata = try (cover ?? old_cover).map { try oggCoverMetadata(Data(contentsOf: $0)) } ?? ";FFMETADATA1\n"
	if keeps_chapters {
		metadata += oggChapterMetadata(info.chapters)
	}
	let file = FileManager.default.temporaryDirectory.appendingPathComponent("trackget-metadata-\(UUID().uuidString).txt")
	try metadata.write(to: file, atomically: true, encoding: .utf8)
	return file
}

let front_cover = 3

func imageType(_ picture: Data) -> String {
	picture.starts(with: [0x89, 0x50, 0x4E, 0x47]) ? "image/png" : "image/jpeg"
}

func oggCoverMetadata(_ picture: Data) -> String {
	let mime = imageType(picture)
	var block = Data()
	func append(_ number: Int) {
		withUnsafeBytes(of: UInt32(number).bigEndian) { block.append(contentsOf: $0) }
	}
	append(front_cover)
	append(mime.utf8.count)
	block.append(contentsOf: mime.utf8)
	// No description; zero means unknown for width, height, depth and colour count
	for _ in 0..<5 {
		append(0)
	}
	append(picture.count)
	block.append(picture)
	let value = block.base64EncodedString().replacingOccurrences(of: "=", with: "\\=")
	return ";FFMETADATA1\nMETADATA_BLOCK_PICTURE=\(value)\n"
}

@MainActor
func setTags(_ tags: [String: String], cover: URL? = nil, of file: URL) async throws {
	let file_manager = FileManager.default
	let tags = tags.mapValues(trimmed)
	let file_date = try modifiedDate(file)
	let before = try await readAudioInfo(file)
	let temp_dir = try file_manager.url(for: .itemReplacementDirectory, in: .userDomainMask, appropriateFor: file, create: true)
	defer { try? file_manager.removeItem(at: temp_dir) }
	let copy = temp_dir.appendingPathComponent(file.lastPathComponent)
	let ext = file.pathExtension.lowercased()
	if ext == "mp3" {
		try mp3WithTags(Data(contentsOf: file), tags: tags, cover: cover.map { try Data(contentsOf: $0) }).write(to: copy)
	} else {
		let at_risk = tagsAtRisk(before.tags.filter { tags[$0.key] == nil })
		guard at_risk.isEmpty else {
			throw ShellError(message: "Not changed, because these tags could be damaged: \(at_risk.joined(separator: ", "))")
		}
		try await writeAudio(from: file, to: copy, tags: tags.map { ($0.key, $0.value) }, cover: cover, log: { _ in })
	}

	let after = try await readAudioInfo(copy)
	var lost = lostTags(before: before.tags.merging(tags) { $1 }, after: after.tags)
	if after.cover_count < before.cover_count {
		lost.append("cover art")
	}
	if !hasSameChapters(before.chapters, after.chapters) {
		lost.append("chapters")
	}
	guard lost.isEmpty else {
		throw ShellError(message: "Not changed, because it would lose: \(lost.joined(separator: ", "))")
	}
	guard abs(before.duration - after.duration) <= max(1, before.duration * 0.02) else {
		throw ShellError(message: "Not changed, because the length would change")
	}
	guard try modifiedDate(file) == file_date else {
		throw ShellError(message: "Not changed, because another app changed the song")
	}
	_ = try file_manager.replaceItemAt(file, withItemAt: copy)
}

func modifiedDate(_ file: URL) throws -> Date? {
	try FileManager.default.attributesOfItem(atPath: file.path)[.modificationDate] as? Date
}

// Links in the path of a file that is already in the Trash cannot be resolved, but its folder still exists
func isSameFile(_ one: URL, _ two: URL) -> Bool {
	one.lastPathComponent == two.lastPathComponent
		&& one.deletingLastPathComponent().resolvingSymlinksInPath() == two.deletingLastPathComponent().resolvingSymlinksInPath()
}

let technical_tags: Set = ["encoder", "major_brand", "minor_version", "compatible_brands", "handler_name", "vendor_id", "language", "creation_time", "duration"]
private let trackget_tags: Set = ["title", "artist", "artists", "album", "album_artist", "date", "genre", "track", "disc"]

// ffmpeg renames or drops some other tags without a sign
func tagsAtRisk(_ tags: [String: String]) -> [String] {
	(tags.keys.filter { !technical_tags.contains($0) && !trackget_tags.contains($0) } + joinedTags(tags)).sorted()
}

// ffmpeg joins repeated tags with a bare semicolon
func joinedTags(_ tags: [String: String]) -> [String] {
	tags.filter { trackget_tags.contains($0.key) && $0.value.contains(/;(?! )/) }.keys.sorted()
}

func lostTags(before: [String: String], after: [String: String]) -> [String] {
	before.filter { !technical_tags.contains($0.key) && $0.value != after[$0.key] ?? "" }.keys.sorted()
}

struct AudioInfo {
	let duration: Double
	let cover_count: Int
	let cover_size: CGSize?
	let chapters: [Chapter]
	// Keys are lowercase, because flac and opus store tags in upper case
	let tags: [String: String]
	var sample_rate: Double?

	var has_cover: Bool { cover_count > 0 }

	// Album covers are square and video thumbnails are wide; several pictures were chosen by hand, so they stay
	var has_video_thumbnail: Bool {
		guard cover_count == 1, let cover_size else {
			return false
		}
		return cover_size.width > cover_size.height * 1.3
	}
}

@MainActor
func readAudioInfo(_ file: URL) async throws -> AudioInfo {
	struct Probe: Decodable {
		struct Format: Decodable {
			let duration: String?
			let tags: [String: String]?
		}
		struct Stream: Decodable {
			let codec_type: String?
			let sample_rate: String?
			let width: Double?
			let height: Double?
			let tags: [String: String]?
		}
		struct ProbeChapter: Decodable {
			let start_time: String
			let end_time: String
			let tags: [String: String]?
		}
		let format: Format
		let streams: [Stream]?
		let chapters: [ProbeChapter]?
	}
	var output = ""
	let status = try await runProcess(
		Tools.path("ffprobe"),
		["-v", "quiet", "-show_chapters", "-show_entries", "format=duration:format_tags:stream=codec_type,sample_rate,width,height:stream_tags", "-of", "json", file.path]
	) { line in
		output += line + "\n"
	}
	guard status == 0, let probe = try? JSONDecoder().decode(Probe.self, from: Data(output.utf8)) else {
		throw ShellError(message: "Could not read \(file.lastPathComponent)")
	}
	// Ogg files keep their tags on the stream, other formats on the container
	let audio = probe.streams?.first { $0.codec_type == "audio" }
	var tags: [String: String] = [:]
	for (key, value) in (audio?.tags ?? [:]).merging(probe.format.tags ?? [:], uniquingKeysWith: { $1 }) {
		tags[key.lowercased()] = value
	}
	for (key, total_names) in vorbis_totals {
		let totals = total_names.compactMap { tags.removeValue(forKey: $0.lowercased()) }
		if let number = tags[key], !number.contains("/"), let total = totals.first {
			tags[key] = "\(number)/\(total)"
		}
	}
	let chapters = (probe.chapters ?? []).map { chapter in
		Chapter(start_time: Double(chapter.start_time) ?? 0, end_time: Double(chapter.end_time) ?? 0, title: chapter.tags?["title"])
	}
	let covers = probe.streams?.filter { $0.codec_type == "video" } ?? []
	var cover_size: CGSize?
	if let width = covers.first?.width, let height = covers.first?.height, width > 0, height > 0 {
		cover_size = CGSize(width: width, height: height)
	}
	return AudioInfo(duration: Double(probe.format.duration ?? "") ?? 0, cover_count: covers.count, cover_size: cover_size, chapters: chapters, tags: tags, sample_rate: audio?.sample_rate.flatMap { Double($0) })
}

// Streams decoded samples through a small buffer, so a long file never sits in memory
func loadPeaks(_ file: URL, duration: Double, count: Int) async throws -> [Float] {
	let sample_rate = 8000.0
	let ffmpeg = Tools.path("ffmpeg")
	let environment = toolEnvironment()
	return try await Task.detached {
		let process = Process()
		process.executableURL = ffmpeg
		process.arguments = ["-nostdin", "-v", "error", "-i", file.path, "-map", "0:a:0", "-ac", "1", "-ar", "8000", "-f", "f32le", "pipe:1"]
		process.environment = environment
		let pipe = Pipe()
		process.standardOutput = pipe
		process.standardError = FileHandle.nullDevice
		try process.run()

		let per_peak = max(1, Int(duration * sample_rate) / count)
		var peaks: [Float] = []
		peaks.reserveCapacity(count + 1)
		var current: Float = 0
		var in_peak = 0
		var leftover = Data()
		while let chunk = try pipe.fileHandleForReading.read(upToCount: 1 << 16), !chunk.isEmpty {
			let data = leftover + chunk
			let usable = data.count / 4 * 4
			data.withUnsafeBytes { raw in
				for offset in stride(from: 0, to: usable, by: 4) {
					current = max(current, abs(raw.loadUnaligned(fromByteOffset: offset, as: Float.self)))
					in_peak += 1
					if in_peak == per_peak {
						peaks.append(current)
						current = 0
						in_peak = 0
					}
				}
			}
			leftover = Data(data.dropFirst(usable))
		}
		process.waitUntilExit()
		if in_peak > 0 {
			peaks.append(current)
		}
		let loudest = peaks.max() ?? 0
		return loudest > 0 ? peaks.map { $0 / loudest } : peaks
	}.value
}

struct Span: Equatable {
	let start: Double
	let end: Double

	var middle: Double { (start + end) / 2 }
}

// A gap between songs is usually at least a second below -40 dB
@MainActor
func detectSilence(_ file: URL, noise: String = "-40dB", seconds: Double = 1) async throws -> [Span] {
	var spans: [Span] = []
	var start: Double?
	let status = try await runProcess(
		Tools.path("ffmpeg"),
		["-nostdin", "-nostats", "-i", file.path, "-map", "0:a:0", "-af", "silencedetect=noise=\(noise):d=\(seconds)", "-f", "null", "-"]
	) { line in
		if let match = line.firstMatch(of: /silence_start: (-?[\d.]+)/) {
			start = max(0, Double(match.1) ?? 0)
		} else if let match = line.firstMatch(of: /silence_end: ([\d.]+)/), let from = start, let end = Double(match.1) {
			spans.append(Span(start: from, end: end))
			start = nil
		}
	}
	if status != 0 {
		throw ShellError(message: "Silence detection failed")
	}
	return spans
}

func safeName(_ name: String) -> String {
	name.replacingOccurrences(of: "/", with: "-").replacingOccurrences(of: ":", with: "-")
}

func fileDetails(_ file: URL) async -> String {
	let attributes = try? FileManager.default.attributesOfItem(atPath: file.path)
	let size = attributes?[.size] as? Int64
	return audioDetails(
		date: attributes?[.modificationDate] as? Date,
		size: size.map(fileSize),
		sample_rate: (try? await readAudioInfo(file))?.sample_rate
	)
}

func uniqueFile(in folder: URL, name: String, ext: String, current: URL? = nil) -> URL {
	let safe_name = safeName(name)
	var candidate = folder.appendingPathComponent("\(safe_name).\(ext)")
	var counter = 2
	while candidate.path != current?.path && FileManager.default.fileExists(atPath: candidate.path) {
		candidate = folder.appendingPathComponent("\(safe_name) (\(counter)).\(ext)")
		counter += 1
	}
	return candidate
}
