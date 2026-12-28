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

	mutating func record(at now: ContinuousClock.Instant) {
		times = (times + [now]).suffix(count)
	}
}
