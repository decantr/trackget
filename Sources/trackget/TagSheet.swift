import SwiftUI

struct TagSheet: View {
	let song: LibrarySong
	let library: Library
	@State private var tags: [String: String]
	@State private var failure = ""
	@Environment(\.dismiss) private var dismiss

	init(song: LibrarySong, library: Library) {
		self.song = song
		self.library = library
		let keys = Self.fields.map(\.0) + ["genre"]
		tags = Dictionary(uniqueKeysWithValues: keys.map { ($0, song.tags[$0] ?? "") })
	}

	private static let fields = [
		("title", "Title"), ("artist", "Artist"), ("album", "Album"), ("album_artist", "Album artist"),
		("date", "Year"), ("track", "Track number"), ("disc", "Disc number"),
	]

	var body: some View {
		VStack(spacing: 0) {
			Form {
				Section(song.url.lastPathComponent) {
					ForEach(Self.fields, id: \.0) { key, label in
						TextField(label, text: text(key))
					}
					GenreField(genre: text("genre"), genres: library.genres)
				}
			}
			.formStyle(.grouped)
			HStack {
				Text(failure)
					.foregroundStyle(.red)
				Spacer()
				Button("Cancel", role: .cancel) { dismiss() }
					.keyboardShortcut(.cancelAction)
				Button("Save", action: save)
					.keyboardShortcut(.defaultAction)
					.disabled(trimmed(tags["title"] ?? "").isEmpty || changedTags(from: song.tags, to: tags).isEmpty)
			}
			.padding()
		}
		.disabled(library.busy)
		.frame(width: 460, height: 420)
	}

	private func text(_ key: String) -> Binding<String> {
		Binding { tags[key] ?? "" } set: { tags[key] = $0 }
	}

	private func save() {
		Task {
			do {
				try await library.editTags(tags, of: song)
				dismiss()
			} catch {
				failure = error.localizedDescription
			}
		}
	}
}
