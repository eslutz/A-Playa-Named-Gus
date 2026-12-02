import Foundation

struct LiveTVGuideWindow: Equatable {
    let day: Date
    let start: Date
    let end: Date

    static func selectableDays(from now: Date, through end: Date?, calendar: Calendar) -> ClosedRange<Date> {
        let today = calendar.startOfDay(for: now)
        guard let end, end > today else { return today ... today }
        let endDay = calendar.startOfDay(for: end)
        let lastDay = end == endDay ? calendar.startOfDay(for: end.addingTimeInterval(-1)) : endDay
        return today ... max(today, lastDay)
    }

    init(day: Date, now: Date, calendar: Calendar) {
        let interval = calendar.dateInterval(of: .day, for: day) ?? .init(start: day, duration: 86400)
        self.day = interval.start
        if interval.contains(now) {
            let elapsed = now.timeIntervalSince(interval.start)
            start = interval.start.addingTimeInterval((elapsed / 1800).rounded(.down) * 1800)
            end = max(interval.end, start.addingTimeInterval(3 * 3600))
        } else {
            end = interval.end
            start = interval.start
        }
    }

    func overlaps(_ program: LiveTVGuideProgram) -> Bool {
        program.end > start && program.start < end
    }

    /// The pinned channel column covers the leading portion of the scroll viewport.
    func visibleTimeRange(offset: CGFloat, viewportWidth: CGFloat, channelWidth: CGFloat, halfHourWidth: CGFloat) -> Range<Date>? {
        guard viewportWidth > channelWidth, halfHourWidth > 0 else { return nil }
        let secondsPerPoint = 1800 / halfHourWidth
        let duration = min(end.timeIntervalSince(start), (viewportWidth - channelWidth) * secondsPerPoint)
        guard duration > 0 else { return nil }
        let startOffset = min(max(0, offset * secondsPerPoint), end.timeIntervalSince(start) - duration)
        let lower = start.addingTimeInterval(startOffset)
        return lower ..< min(end, lower.addingTimeInterval(duration))
    }
}

@MainActor
@Observable
final class LiveTVGuideStore {
    private(set) var window: LiveTVGuideWindow?
    private(set) var state: LoadState = .idle
    private(set) var programs: [LiveTVGuideProgram] = []
    private(set) var canRecord = false
    private(set) var recordingOutcomes: [String: ActionOutcome] = [:]
    private(set) var listingsEnd: Date?
    private var coverageGeneration = 0
    private var generation = 0

    func loadCoverage(after date: Date, session: SessionStore) async {
        guard let provider = session.mediaProvider as? any LiveTVGuideProviding else { return }
        coverageGeneration += 1
        let request = coverageGeneration
        do {
            let end = try await Self.listingsEnd(after: date, provider: provider)
            try Self.validate(session)
            guard coverageGeneration == request else { return }
            listingsEnd = end
        } catch {
            guard coverageGeneration == request, session.isActive else { return }
            // Keep the last verified range through a transient failure.
            GusError(from: error).handleIfUnauthorized(session: session)
        }
    }

    static func listingsEnd(after date: Date, provider: any LiveTVGuideProviding) async throws -> Date? {
        guard let latest = try await provider.latestLiveTVProgram(after: date) else { return nil }
        // An earlier-starting airing can end later, including across midnight.
        let tail = try await collect(matching: { $0.end > latest.end }) { offset, limit in
            try await provider.liveTVPrograms(from: latest.end, until: nil, channelID: nil, offset: offset, limit: limit)
        }
        let end = tail.map(\.end).max() ?? latest.end
        return end > date ? end : nil
    }

    func load(_ window: LiveTVGuideWindow, session: SessionStore) async {
        generation += 1
        let request = generation
        if self.window != window {
            programs = []
        }
        self.window = window
        state = .loading
        guard let provider = session.mediaProvider as? any LiveTVGuideProviding else {
            state = .loaded
            return
        }
        do {
            let collected = try await Self.collect(window) { offset, limit in
                try await provider.liveTVPrograms(from: window.start, until: window.end, channelID: nil, offset: offset, limit: limit)
            }
            try Self.validate(session)
            guard generation == request else { return }
            programs = collected
            state = .loaded
        } catch {
            guard generation == request, session.isActive else { return }
            let failure = GusError(from: error)
            state = failure.isCancellation ? (programs.isEmpty ? .idle : .loaded) : .failed(failure.localizedDescription)
            failure.handleIfUnauthorized(session: session)
        }
    }

    func loadRecordingPermission(session: SessionStore) async {
        guard let provider = session.mediaProvider as? any LiveTVGuideProviding else { return }
        do {
            let permitted = try await provider.canManageRecordings()
            try Self.validate(session)
            canRecord = permitted
        } catch {
            let failure = GusError(from: error)
            if !failure.isCancellation {
                canRecord = false
                failure.handleIfUnauthorized(session: session)
            }
        }
    }

    func review(_ program: LiveTVGuideProgram, session: SessionStore) async throws -> LiveTVRecordingScheduler.Review {
        let scheduler = try scheduler(session)
        return try await scheduler.review(program)
    }

    func record(_ program: LiveTVGuideProgram, retry: Bool, session: SessionStore) async throws {
        guard recordingOutcomes[program.id] != .pending else { return }
        let scheduler = try scheduler(session)
        let previous = recordingOutcomes[program.id]
        recordingOutcomes[program.id] = .pending
        do {
            let outcome = try await scheduler.schedule(program) { requiresRetry in
                if requiresRetry, !retry {
                    throw GusError.server(String(localized: "The previous recording request is unconfirmed. Review it before trying again."))
                }
            }
            try Self.validate(session)
            recordingOutcomes[program.id] = outcome
        } catch {
            recordingOutcomes[program.id] = previous
            throw error
        }
    }

    func reconcile(timers: [LiveTVTimer]) {
        for program in programs {
            let confirmed = LiveTVRecordingScheduler.hasMatchingTimer(for: program, in: timers)
            switch recordingOutcomes[program.id] {
            case .confirmed where !confirmed: recordingOutcomes[program.id] = nil
            case .accepted where confirmed, .uncertain where confirmed: recordingOutcomes[program.id] = .confirmed
            default: break
            }
        }
    }

    private func scheduler(_ session: SessionStore) throws -> LiveTVRecordingScheduler {
        guard canRecord, let provider = session.mediaProvider as? any LiveTVGuideProviding else { throw GusError.forbidden }
        return LiveTVRecordingScheduler(session: session, guide: provider) { try Self.validate(session) }
    }

    private static func validate(_ session: SessionStore) throws {
        try Task.checkCancellation()
        guard session.isActive else { throw GusError.cancelled }
        guard !ContentRatingGate.storedPolicy().awaitingRequiredRange else { throw GusError.forbidden }
    }

    static func collect(_ window: LiveTVGuideWindow, page: (Int, Int) async throws -> LiveTVGuidePage) async throws -> [LiveTVGuideProgram] {
        try await collect(matching: window.overlaps, page: page)
    }

    private static func collect(matching includes: (LiveTVGuideProgram) -> Bool, page: (Int, Int) async throws -> LiveTVGuidePage) async throws -> [LiveTVGuideProgram] {
        let limit = 200
        var offset = 0
        var total: Int?
        var seenPages = Set<[String]>()
        var seen = Set<String>()
        var programs: [LiveTVGuideProgram] = []
        while true {
            try Task.checkCancellation()
            let result = try await page(offset, limit)
            try Task.checkCancellation()
            total = result.total ?? total
            if result.rawCount == 0 {
                guard total.map({ offset >= $0 }) ?? true else {
                    throw GusError.server(String(localized: "The server returned an incomplete program guide."))
                }
                return programs
            }
            let ids = (result.rawIDs ?? result.programs.map { Optional($0.id) }).compactMap { $0 }
            if !ids.isEmpty, !seenPages.insert(ids).inserted {
                throw GusError.server(String(localized: "The server did not advance to the next page. Try again."))
            }
            programs += result.programs.filter { includes($0) && seen.insert($0.id).inserted }
            offset += result.rawCount
            if total.map({ offset >= $0 }) ?? (result.rawCount < limit) {
                return programs
            }
            if ids.isEmpty, total == nil {
                throw GusError.server(String(localized: "The server returned an incomplete program guide."))
            }
        }
    }
}
