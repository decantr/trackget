import Foundation
import Observation

// Players group songs by the exact genre text, so a new spelling of a known genre takes the known one
@MainActor
@Observable
final class GenreList {
	private(set) var names: [String]
	@ObservationIgnored private let defaults: UserDefaults?

	init(defaults: UserDefaults? = .standard) {
		self.defaults = defaults
		names = defaults?.stringArray(forKey: "genres") ?? []
	}

	func matched(_ text: String) -> String {
		let name = trimmed(text)
		return names.first { genreKey($0) == genreKey(name) } ?? name
	}

	func remember(_ text: String) {
		let name = matched(text)
		guard !name.isEmpty, !names.contains(name) else {
			return
		}
		names.append(name)
		names.sort { $0.localizedStandardCompare($1) == .orderedAscending }
		defaults?.set(names, forKey: "genres")
	}

	func forget(_ name: String) {
		names.removeAll { $0 == name }
		defaults?.set(names, forKey: "genres")
	}
}

private func genreKey(_ name: String) -> String {
	let key = name.lowercased().filter { $0.isLetter || $0.isNumber }
	return key.isEmpty ? name : key
}
