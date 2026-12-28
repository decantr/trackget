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
				Button("Find Songs with Missing Tags") {
					Task { await library.scan(URL(fileURLWithPath: folder)) }
				}
			}
			.padding()
			.disabled(library.busy)

			if library.songs.isEmpty {
				ContentUnavailableView("No songs to tag", systemImage: "music.note.list", description: Text("Songs with missing tags are listed here after a search."))
					.frame(maxWidth: .infinity, maxHeight: .infinity)
			} else {
				Table(library.songs, selection: $library.selection) {
					TableColumn("Title", value: \.title)
					TableColumn("Artist", value: \.artist)
					TableColumn("File", value: \.url.lastPathComponent)
					TableColumn("Missing", value: \.missing_text)
					TableColumn("New genre", value: \.new_genre)
					TableColumn("New album", value: \.new_album)
				}
				.disabled(library.busy)
				HStack {
					GenreField(genre: $library.genre, genres: library.genres)
						.textFieldStyle(.roundedBorder)
					Button("Find Details") { Task { await library.findDetails() } }
						.help("Searches Apple's music catalogue by title and artist. It never replaces a tag that a song already has.")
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
				BusyIndicator(progress: library.progress)
			}
			Text(library.status)
				.foregroundStyle(.secondary)
				.lineLimit(2)
				.truncationMode(.middle)
				.help(library.status)
			Spacer()
			if library.searching {
				Button("Stop", action: library.stopSearching)
			}
			if !library.selected_details.isEmpty {
				Button("Apply Details (\(library.selected_details.count))") {
					Task { await library.applyDetails() }
				}
				.disabled(library.busy)
			}
			Button(library.selected_without_genre.isEmpty ? "Set Genre" : "Set Genre (\(library.selected_without_genre.count))") {
				Task { await library.setGenre() }
			}
			.keyboardShortcut(.defaultAction)
			.disabled(!library.can_set_genre)
		}
		.padding()
	}

	private func chooseFolder() {
		library_folder = pickFolder(startingAt: folder) ?? library_folder
	}
}
