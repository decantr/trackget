import Foundation

struct AudioStream: Decodable {
	let acodec: String?
	let vcodec: String?
	let asr: Double?
	let filesize: Double?
	let filesize_approx: Double?
}

func decodeStreams(_ json: String) -> [AudioStream] {
	let streams = (try? JSONDecoder().decode([AudioStream].self, from: Data(json.utf8))) ?? []
	return streams.filter { $0.vcodec == "none" && $0.acodec != nil && $0.acodec != "none" }
}

extension AudioFormat {
	// yt-dlp lists the best stream last, and the app downloads the best one of this codec or else the best of all
	func stream(in streams: [AudioStream]) -> AudioStream? {
		let codec = switch self {
		case .opus: "opus"
		case .m4a: "mp4a"
		case .mp3: "mp3"
		}
		return streams.last { $0.acodec?.hasPrefix(codec) == true } ?? streams.last
	}

	func expectedSize(of stream: AudioStream, duration: Double) -> Int64? {
		if self == .mp3, stream.acodec?.hasPrefix("mp3") != true {
			// The best variable bitrate of MP3 comes to about 260 kbps
			return duration > 0 ? Int64(duration * 260_000 / 8) : nil
		}
		return (stream.filesize ?? stream.filesize_approx).map { Int64($0) }
	}
}

func audioDetails(date: Date?, size: String?, sample_rate: Double?) -> String {
	let day = date?.formatted(date: .abbreviated, time: .omitted)
	let rate = sample_rate.map { "\(($0 / 1000).formatted()) kHz" }
	return [day, size, rate].compactMap(\.self).joined(separator: " · ")
}

func fileSize(_ bytes: Int64) -> String {
	bytes.formatted(.byteCount(style: .file))
}
