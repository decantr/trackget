import CryptoKit
import Foundation

@MainActor
final class AppleCache {
	// Raise the number when the search rules change, because the files hold results of those rules
	static let app_folder = Tools.bin_dir.deletingLastPathComponent().appendingPathComponent("apple-cache/1", isDirectory: true)

	private struct Reply<Value: Codable>: Codable {
		let saved_at: Date
		let value: Value
	}

	private static let day: TimeInterval = 24 * 60 * 60

	private let folder: URL?
	private let limit: AppleLimit
	private let now: () -> Date
	private var refreshing: Set<String> = []

	init(folder: URL? = nil, limit: AppleLimit = AppleLimit(), now: @escaping () -> Date = { .now }) {
		self.folder = folder
		self.limit = limit
		self.now = now
	}

	func hasMatch(title: String, artist: String) -> Bool {
		load(AppleMatch.self, for: searchKey(title: title, artist: artist)) != nil
	}

	func match(title: String, artist: String, search: @escaping (String, String) async throws -> AppleMatch?) async throws -> AppleMatch? {
		try await value(for: searchKey(title: title, artist: artist)) { try await search(title, artist) }
	}

	func hasTracks(of collection_id: Int) -> Bool {
		load([AppleSong].self, for: albumKey(collection_id)) != nil
	}

	func tracks(of collection_id: Int, find: @escaping (Int) async throws -> [AppleSong]) async throws -> [AppleSong] {
		let songs = try await value(for: albumKey(collection_id)) {
			let songs = try await find(collection_id)
			return songs.isEmpty ? nil : songs
		}
		return songs ?? []
	}

	private func albumKey(_ collection_id: Int) -> String {
		"album \(collection_id)"
	}

	private func value<Value: Codable>(for key: String, fetch: @escaping () async throws -> Value?) async throws -> Value? {
		if let reply = load(Value.self, for: key) {
			if now().timeIntervalSince(reply.saved_at) > 180 * Self.day {
				refresh(key, fetch: fetch)
			}
			return reply.value
		}
		let value = try await fetch()
		save(value, for: key)
		return value
	}

	private func refresh<Value: Codable>(_ key: String, fetch: @escaping () async throws -> Value?) {
		guard !refreshing.contains(key), limit.takeSpareTurn() else {
			return
		}
		refreshing.insert(key)
		Task {
			defer { refreshing.remove(key) }
			// An old result is better than none
			if let value = try? await fetch() {
				save(value, for: key)
			}
		}
	}

	private func load<Value: Codable>(_ type: Value.Type, for key: String) -> Reply<Value?>? {
		guard let file = file(for: key), let data = try? Data(contentsOf: file), let reply = try? JSONDecoder().decode(Reply<Value?>.self, from: data) else {
			return nil
		}
		// Apple can add a missing song later
		let is_expired = reply.value == nil && now().timeIntervalSince(reply.saved_at) > Self.day
		return is_expired ? nil : reply
	}

	// The app works without the cache, so a failed save is not an error
	private func save<Value: Codable>(_ value: Value?, for key: String) {
		guard let folder, let file = file(for: key), let data = try? JSONEncoder().encode(Reply(saved_at: now(), value: value)) else {
			return
		}
		try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
		try? data.write(to: file, options: .atomic)
	}

	private func file(for key: String) -> URL? {
		let name = SHA256.hash(data: Data(key.utf8)).map { String(format: "%02x", $0) }.joined()
		return folder?.appendingPathComponent("\(name).json")
	}
}
