import AppKit
import SwiftUI

struct LibraryView: View {
	@Bindable var library: Library
	@AppStorage("output_folder") private var output_folder = defaultFolder().path
	@AppStorage("library_folder") private var library_folder = ""

	private var folder: String { library_folder.isEmpty ? output_folder : library_folder }

	var body: some View {
		VStack(spacing: 0) {
			HStack {
				Text(folder)
					.lineLimit(1)
					.truncationMode(.head)
				Spacer()
				Button("Choose…", action: chooseFolder)
				Button("Find Songs Without a Genre") {
					Task { await library.scan(URL(fileURLWithPath: folder)) }
				}
			}
			.padding()
			.disabled(library.busy)

			if library.songs.isEmpty {
				ContentUnavailableView("No songs to tag", systemImage: "music.note.list", description: Text("Songs without a genre are listed here after a search."))
					.frame(maxWidth: .infinity, maxHeight: .infinity)
			} else {
				Table(library.songs, selection: $library.selection) {
					TableColumn("Title", value: \.title)
					TableColumn("Artist", value: \.artist)
					TableColumn("File", value: \.url.lastPathComponent)
					TableColumn("Suggested genre", value: \.suggested_genre)
				}
				.disabled(library.busy)
				HStack {
					GenreField(genre: $library.genre, genres: library.genres)
						.textFieldStyle(.roundedBorder)
					Button("Suggest Genres") { Task { await library.suggestGenres() } }
						.help("Searches Apple's music catalogue by title and artist")
					Button("Select All") { library.selection = Set(library.songs.map(\.id)) }
				}
				.padding([.horizontal, .top])
				.disabled(library.busy)
			}
			footer
		}
	}

	private var footer: some View {
		HStack(spacing: 12) {
			if library.busy {
				if let progress = library.progress {
					ProgressView(value: progress).frame(width: 120)
				} else {
					ProgressView().controlSize(.small)
				}
			}
			Text(library.status)
				.foregroundStyle(.secondary)
				.lineLimit(2)
				.truncationMode(.middle)
				.help(library.status)
			Spacer()
			if library.suggesting {
				Button("Stop", action: library.stopSuggesting)
			}
			if !library.selected_suggestions.isEmpty {
				Button("Apply Suggestions (\(library.selected_suggestions.count))") {
					Task { await library.applySuggestions() }
				}
				.disabled(library.busy)
			}
			Button(library.selection.isEmpty ? "Set Genre" : "Set Genre (\(library.selection.count))") {
				Task { await library.tagSelected() }
			}
			.keyboardShortcut(.defaultAction)
			.disabled(!library.can_tag)
		}
		.padding()
	}

	private func chooseFolder() {
		let panel = NSOpenPanel()
		panel.canChooseDirectories = true
		panel.canChooseFiles = false
		panel.directoryURL = URL(fileURLWithPath: folder)
		if panel.runModal() == .OK, let url = panel.url {
			library_folder = url.path
		}
	}
}
