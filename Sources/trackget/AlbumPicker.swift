import SwiftUI

struct AlbumPicker: View {
	let model: Model
	@State private var show_choices = false

	var body: some View {
		LabeledContent("Album") {
			Button { show_choices = true } label: {
				HStack {
					if let cover_url = model.cover_url {
						AlbumCover(url: cover_url, size: 48)
					}
					Text(model.album.isEmpty ? "Choose…" : model.album)
						.lineLimit(2)
					Image(systemName: "chevron.up.chevron.down")
						.foregroundStyle(.secondary)
				}
				.contentShape(Rectangle())
			}
			.buttonStyle(.plain)
			.popover(isPresented: $show_choices, arrowEdge: .trailing) {
				AlbumChoices(albums: model.album_choices, chosen: model.apple_album) { album in
					model.useAlbum(album)
					show_choices = false
				}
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

private struct AlbumCover: View {
	let url: URL?
	let size: Double

	var body: some View {
		AsyncImage(url: url) { $0.resizable() } placeholder: { Color.secondary.opacity(0.2) }
			.frame(width: size, height: size)
			.clipShape(.rect(cornerRadius: 4))
	}
}
