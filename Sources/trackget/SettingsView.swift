import SwiftUI

struct SettingsView: View {
	let close: () -> Void
	@AppStorage("output_folder") private var output_folder = defaultFolder().path
	@AppStorage("audio_format") private var audio_format = AudioFormat.mp3
	@AppStorage("remove_non_music") private var remove_non_music = true

	var body: some View {
		VStack(spacing: 0) {
			Form {
				HStack {
					LabeledContent("Folder") {
						Text(output_folder)
							.lineLimit(1)
							.truncationMode(.head)
					}
					Button("Choose…", action: chooseFolder)
				}
				Picker("Format", selection: $audio_format) {
					ForEach(AudioFormat.allCases) { format in
						Text(format.label).tag(format)
					}
				}
				Toggle("Remove non-music parts", isOn: $remove_non_music)
					.help("Cuts intros, skits and outros that SponsorBlock users have marked in music videos")
			}
			.formStyle(.grouped)

			HStack {
				Spacer()
				Button("Done", action: close)
					.keyboardShortcut(.defaultAction)
			}
			.padding()
		}
	}

	private func chooseFolder() {
		output_folder = pickFolder(startingAt: output_folder) ?? output_folder
	}
}
