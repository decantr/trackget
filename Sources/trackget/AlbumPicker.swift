import SwiftUI

struct AlbumPicker: View {
	var label = "Album"
	let name: String
	let cover: URL?
	let albums: [AppleAlbum]
	let chosen: AppleAlbum?
	let choose: (AppleAlbum?) -> Void

	var body: some View {
		LabeledContent(label) {
			AlbumMenu(albums: albums, chosen: chosen, choose: choose) {
				if let cover {
					AlbumCover(url: cover, size: 48)
				}
				Text(name.isEmpty ? "Choose…" : name)
					.lineLimit(2)
			}
		}
	}
}

struct AlbumMenu<Content: View>: View {
	let albums: [AppleAlbum]
	let chosen: AppleAlbum?
	let choose: (AppleAlbum?) -> Void
	@ViewBuilder let content: () -> Content
	@State private var show_choices = false

	var body: some View {
		Button { show_choices = true } label: {
			HStack {
				content()
				Image(systemName: "chevron.up.chevron.down")
					.foregroundStyle(.secondary)
			}
			.contentShape(Rectangle())
		}
		.buttonStyle(.plain)
		.popover(isPresented: $show_choices, arrowEdge: .trailing) {
			AlbumChoices(albums: albums, chosen: chosen) { album in
				choose(album)
				show_choices = false
			}
		}
	}
}

struct AlbumChoices: View {
	let albums: [AppleAlbum]
	let chosen: AppleAlbum?
	let choose: (AppleAlbum?) -> Void

	var body: some View {
		ScrollView {
			VStack(alignment: .leading, spacing: 8) {
				ForEach(albums) { album in
					Button { choose(album) } label: { row(album) }
				}
				Divider()
				Button("No album") { choose(nil) }
			}
			.buttonStyle(.plain)
			.padding()
		}
		.frame(width: 360, height: 360)
	}

	private func row(_ album: AppleAlbum) -> some View {
		HStack {
			AlbumCover(url: album.small_cover_url, size: 40)
			VStack(alignment: .leading) {
				Text(album.name)
					.lineLimit(2)
				Text(album.year + (album.track_number.isEmpty ? "" : ", track \(album.track_number)") + (album.is_same_recording ? "" : ", other version"))
					.font(.caption)
					.foregroundStyle(.secondary)
			}
			Spacer()
			if chosen == album {
				Image(systemName: "checkmark")
			}
		}
		.contentShape(Rectangle())
	}
}

struct AlbumCover: View {
	let url: URL?
	let size: Double

	var body: some View {
		AsyncImage(url: url) { $0.resizable().scaledToFit() } placeholder: { Color.secondary.opacity(0.2) }
			.frame(width: size, height: size)
			.clipShape(.rect(cornerRadius: 4))
	}
}
