/// Pauses for study actions and resumes only when the app itself paused playback
/// and no other reason to stay paused remains.
struct PauseCoordinator {
    enum Reason: Hashable { case lookup, review, waiting }

    private var reasons: Set<Reason> = []
    private var resumeAfter = false

    var isHolding: Bool { !reasons.isEmpty }

    /// Returns true when playback should be paused now.
    mutating func hold(_ reason: Reason, playing: Bool) -> Bool {
        if reasons.isEmpty { resumeAfter = playing }
        reasons.insert(reason)
        return playing
    }

    /// Returns true when playback should resume now.
    mutating func release(_ reason: Reason) -> Bool {
        guard reasons.remove(reason) != nil, reasons.isEmpty else { return false }
        defer { resumeAfter = false }
        return resumeAfter
    }

    func holds(_ reason: Reason) -> Bool { reasons.contains(reason) }

    /// Forgets a reason without resuming, for when the user takes control.
    mutating func drop(_ reason: Reason) {
        reasons.remove(reason)
        if reasons.isEmpty { resumeAfter = false }
    }

    mutating func reset() {
        reasons = []
        resumeAfter = false
    }
}
