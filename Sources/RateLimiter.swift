import Foundation

/// Serialises outbound requests and enforces a minimum gap between them.
///
/// TVmaze publishes a limit of roughly 20 calls per 10 seconds per IP and
/// answers with HTTP 429 beyond it, so two calls a second is the ceiling and
/// the default gap sits under it. The limiter is global: the protection would
/// be worthless if a grid of 24 episodes could bypass it with 24 concurrent
/// lookups.
///
/// Waits are **chained** rather than handed predicted time slots. Predicting
/// slots looks correct but is not: each caller then sleeps independently, and
/// `Task.sleep` drift means later callers can wake early relative to earlier
/// ones — measured gaps collapsed to a third of the interval in testing.
/// Chaining starts each wait only once the previous has actually finished, so
/// the interval is measured, never estimated.
actor RateLimiter {
    private let minimumInterval: TimeInterval
    private var lastRelease = Date.distantPast
    private var tail: Task<Void, Never>?

    init(minimumInterval: TimeInterval) {
        self.minimumInterval = minimumInterval
    }

    /// Returns once the caller may issue its request.
    func wait() async {
        let previous = tail
        let current = Task { [weak self] in
            await previous?.value
            await self?.pause()
        }
        tail = current
        await current.value
    }

    private func pause() async {
        let delay = minimumInterval - Date().timeIntervalSince(lastRelease)
        if delay > 0 {
            try? await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000))
        }
        // Stamped after sleeping, so overshoot never compounds into a short gap.
        lastRelease = Date()
    }

    /// Pushes the next release out, after a 429 or similar.
    func backOff(_ seconds: TimeInterval) {
        lastRelease = max(lastRelease, Date().addingTimeInterval(seconds - minimumInterval))
    }
}

enum Limiters {
    /// Metadata APIs: the ones that will actually ban you.
    static let api = RateLimiter(minimumInterval: 0.65)
    /// Image CDNs: static files, far more tolerant, but still paced.
    static let images = RateLimiter(minimumInterval: 0.2)
}
