import SwiftUI

struct GenreField: View {
	@Binding var genre: String
	let genres: GenreList

	var body: some View {
		HStack {
			TextField("Genre", text: $genre)
				.onSubmit { genre = genres.matched(genre) }
			Menu("Used genres", systemImage: "chevron.up.chevron.down") {
				ForEach(genres.names, id: \.self) { name in
					Button(name) { genre = name }
				}
				Divider()
				Menu("Remove from This List") {
					ForEach(genres.names, id: \.self) { name in
						Button(name) { genres.forget(name) }
					}
				}
			}
			.labelStyle(.iconOnly)
			.menuStyle(.borderlessButton)
			.menuIndicator(.hidden)
			.fixedSize()
			.disabled(genres.names.isEmpty)
			.help("Choose a genre you have used before")
		}
	}
}

struct NoGenreWarning: View {
	var body: some View {
		Label("No genre", systemImage: "exclamationmark.triangle.fill")
			.foregroundStyle(.orange)
			.fixedSize()
			.help("Players that sort by genre will list this song as unsorted")
	}
}
