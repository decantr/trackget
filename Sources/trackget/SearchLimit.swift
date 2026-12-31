import Foundation

struct SearchLimit {
	let count: Int
	let window: Duration
	var times: [ContinuousClock.Instant] = []

	func wait(at now: ContinuousClock.Instant) -> Duration {
		guard times.count >= count else {
			return .zero
		}
		return max(.zero, window - (now - times[times.count - count]))
	}

	func free(at now: ContinuousClock.Instant) -> Int {
		count - times.count { now - $0 < window }
	}

	mutating func record(at now: ContinuousClock.Instant) {
		times = (times + [now]).suffix(count)
	}
}

// Apple allows about 20 searches a minute for the whole app, so the tabs share one limit
@MainActor
final class AppleLimit {
	private var limit: SearchLimit

	init(_ limit: SearchLimit = SearchLimit(count: 18, window: .seconds(60))) {
		self.limit = limit
	}

	// Background work leaves half of the turns for the user
	func takeSpareTurn() -> Bool {
		guard limit.free(at: .now) > limit.count / 2 else {
			return false
		}
		limit.record(at: .now)
		return true
	}

	// Returns false when the user stops the wait
	func waitForTurn(shouldStop: () -> Bool = { false }, onWait: (String) -> Void) async -> Bool {
		while !shouldStop() {
			let wait = limit.wait(at: .now)
			if wait == .zero {
				limit.record(at: .now)
				return true
			}
			onWait("Apple allows the next search in \(wait.components.seconds + 1) s…")
			// Short steps, so Stop works during the wait
			try? await Task.sleep(for: min(wait, .milliseconds(500)))
		}
		return false
	}
}
