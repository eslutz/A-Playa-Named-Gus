import SwiftUI

struct LiveTVGuideView: View {
    @Environment(\.dynamicTypeSize) private var textSize
    @Environment(\.scenePhase) private var scenePhase
    @StoredContentPolicy private var policy
    @SceneStorage("gus.liveTV.guide.scheduleList") private var prefersScheduleList = false
    let store: LiveTVStore
    @Binding var day: Date?
    @Binding var reset: Int
    let play: (ItemRef) -> Void

    #if os(tvOS)
        @State private var jump: LiveTVEnd?
        @FocusState private var focusedProgram: String?
        @AccessibilityFocusState private var accessibleProgram: String?
        @State private var focusTime: Date?
    #endif
    @State private var refreshingSchedule = false
    @State private var now = Date.now
    @State private var selection: LiveTVGuideProgram?
    @State private var playbackAfterDismissal: ItemRef?
    #if os(visionOS)
        @State private var viewport: GuideViewport?
    #endif
    #if os(tvOS)
        private var wrappingEnabled: Bool {
            isGuideVisible && scenePhase == .active && selection == nil && store.session.isActive && guideState == .loaded
        }

        @FocusState private var dateFocused: Bool
        @State private var isGuideVisible = false
    #endif

    private var allowsScheduleList: Bool {
        #if os(iOS)
            DeviceIdentity.usesIPhonePresentation
        #else
            false
        #endif
    }

    private var calendar: Calendar {
        .autoupdatingCurrent
    }

    private var selectableDays: ClosedRange<Date> {
        LiveTVGuideWindow.selectableDays(from: now, through: store.guide.listingsEnd, calendar: calendar)
    }

    private var selectedDay: Date {
        let range = selectableDays
        if let day = day.map({ calendar.startOfDay(for: $0) }), range.contains(day) {
            return day
        }
        return range.lowerBound
    }

    #if os(tvOS)
        private var days: [Date] {
            let range = selectableDays
            var days = [range.lowerBound]
            var date = range.lowerBound
            while let interval = calendar.dateInterval(of: .day, for: date), interval.end <= range.upperBound {
                date = interval.end
                days.append(date)
            }
            return days
        }
    #endif

    private var rows: [LiveTVGuideRow] {
        let programs = store.guide.programs.filter {
            policy.admits(MediaItem(officialRating: $0.rating, type: .liveProgram))
        }
        let groups = Dictionary(grouping: programs, by: \.channelID)
        return store.channels.compactMap { channel in
            guard let id = channel.id, policy.admits(channel), let airings = groups[id] else { return nil }
            return LiveTVGuideRow(id: id, channel: channel, programs: airings.sorted {
                ($0.start, $0.end, $0.id) < ($1.start, $1.end, $1.id)
            })
        }
    }

    private var guideState: LoadState {
        let state = store.guide.state
        guard state == .loaded, !store.guide.programs.isEmpty, store.channels.isEmpty else { return state }
        return store.sectionState(.channels)
    }

    var body: some View {
        GeometryReader { geometry in
            guide(layout: gridLayout(width: geometry.size.width))
        }
    }

    private func guide(layout: LiveTVGuideGridLayout?) -> some View {
        let timelineFits = layout != nil
        return VStack(spacing: ContentSpacing.group) {
            ViewThatFits(in: .horizontal) {
                HStack {
                    dayPicker
                    timeControl(timelineFits: timelineFits)
                    #if !os(tvOS)
                        Spacer(minLength: 0)
                    #endif
                    if timelineFits && allowsScheduleList {
                        layoutPicker
                    }
                    #if os(tvOS)
                        Spacer(minLength: 0)
                    #endif
                }
                VStack {
                    dayPicker
                    HStack {
                        timeControl(timelineFits: timelineFits)
                        if timelineFits && allowsScheduleList {
                            layoutPicker
                        }
                    }
                }
            }
            .padding(.horizontal)

            let rows = rows
            LoadingStateView(
                state: guideState, isEmpty: rows.isEmpty, emptyTitle: LiveTVSection.guide.emptyTitle,
                emptySymbol: "calendar", retryAction: { Task { await refresh() } }, preservesContent: true,
                showsRefreshIndicator: !refreshingSchedule
            ) {
                if let window = store.guide.window, window.day == selectedDay {
                    Group {
                        if let layout, !(allowsScheduleList && prefersScheduleList) {
                            LiveTVGuideGrid(rows: rows, window: window, now: now, layout: layout, provider: store.session.mediaProvider) { program, channel in
                                airingButton(program, channel, layout: layout, rows: rows)
                            }
                            #if os(tvOS)
                            .modifier(wrapping(rows, timeline: true))
                            .onExitCommand { dateFocused = true }
                            #endif
                        } else {
                            scheduleList(rows)
                        }
                    }
                    .id(LoadID(day: selectedDay, reset: reset))
                }
            }
        }
        #if os(visionOS)
        .onPreferenceChange(GuideViewportKey.self) { viewport = $0 }
        #endif
        .toolbar {
            #if os(visionOS)
                if shouldJumpToNow {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button("Jump to Now", action: jumpToNow)
                            .accessibilityIdentifier("LiveTV.guide.now")
                    }
                }
            #endif
            #if os(macOS)
                ToolbarItem(placement: .primaryAction) { refreshButton }
            #else
                ToolbarItem(placement: .topBarTrailing) { refreshButton }
            #endif
        }
        #if os(tvOS)
        .onAppear { isGuideVisible = true }
        .onDisappear { isGuideVisible = false }
        #endif
        .task(id: LoadID(day: selectedDay, reset: reset)) {
            #if os(tvOS)
                focusTime = nil
                jump = nil
            #endif
            let date = selectedDay
            if store.guide.window?.day != date || store.guide.state == .idle || reset != 0 {
                await load(day: date)
            }
        }
        .task(id: CoverageID(day: selectableDays.lowerBound, isActive: scenePhase == .active)) {
            guard scenePhase == .active else { return }
            await store.guide.loadCoverage(after: .now, session: store.session)
        }
        .task(id: scenePhase) {
            guard scenePhase == .active else { return }
            now = .now
            await store.guide.loadRecordingPermission(session: store.session)
            while !Task.isCancelled {
                do { try await Task.sleep(for: .seconds(30)) } catch { return }
                now = .now
            }
        }
        .gusTVTask(item: $selection, onDismiss: {
            if let reference = playbackAfterDismissal {
                playbackAfterDismissal = nil
                play(reference)
            }
        }) { program in
            if let channel = store.channels.first(where: { $0.id == program.channelID }) {
                LiveTVAiringView(program: program, channel: channel, store: store) { reference in
                    playbackAfterDismissal = reference
                    selection = nil
                }
            }
        }
    }

    private struct CoverageID: Equatable {
        let day: Date
        let isActive: Bool
    }

    private struct LoadID: Equatable, Hashable {
        let day: Date
        let reset: Int
    }

    private func gridLayout(width: CGFloat) -> LiveTVGuideGridLayout? {
        guard allowsScheduleList else { return width >= 700 ? .wide : .compact }
        guard !textSize.isAccessibilitySize else { return nil }
        if width >= 700 {
            return .wide
        }
        #if os(iOS)
            if width >= 300 {
                return .compact
            }
        #endif
        return nil
    }

    private var daySelection: Binding<Date> {
        Binding(
            get: { selectedDay },
            set: { day = calendar.startOfDay(for: $0) }
        )
    }

    @ViewBuilder
    private var dayPicker: some View {
        #if os(tvOS)
            // SwiftUI DatePicker is unavailable on tvOS. Use the system selection
            // indicator so the date labels all have the same alignment.
            Menu {
                Picker("Guide Date", selection: daySelection) {
                    ForEach(days, id: \.self) { date in
                        Text(date, format: .dateTime.weekday(.wide).month().day()).tag(date)
                    }
                }
            } label: {
                Label(selectedDay.formatted(.dateTime.weekday(.abbreviated).month().day()), systemImage: "calendar")
            }
            .focused($dateFocused)
            .accessibilityLabel("Guide Date")
            .accessibilityValue(selectedDay.formatted(date: .complete, time: .omitted))
            .accessibilityIdentifier("LiveTV.guide.date")
        #else
            DatePicker("Guide Date", selection: daySelection, in: selectableDays, displayedComponents: .date)
                .datePickerStyle(.compact)
                .labelsHidden()
                .accessibilityIdentifier("LiveTV.guide.date")
        #endif
    }

    @ViewBuilder
    private func timeControl(timelineFits: Bool) -> some View {
        #if os(visionOS)
            if let window = store.guide.window, window.day == selectedDay {
                let timeText = timelineFits ? viewport?.timeText : (window.start ..< window.end).formatted(.interval.hour().minute())
                if let timeText {
                    Text(timeText)
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                        .fixedSize(horizontal: true, vertical: false)
                        .accessibilityIdentifier("LiveTV.guide.timeRange")
                }
            }
        #else
            Button("Now", action: jumpToNow)
                .accessibilityIdentifier("LiveTV.guide.now")
        #endif
    }

    #if os(visionOS)
        private var shouldJumpToNow: Bool {
            if selectedDay != calendar.startOfDay(for: now) {
                return true
            }
            return viewport?.containsNow == false
        }
    #endif

    private func jumpToNow() {
        now = .now
        day = nil
        reset += 1
    }

    private var layoutPicker: some View {
        Picker("Guide Layout", selection: $prefersScheduleList) {
            Label("Timeline", systemImage: "rectangle.split.3x1")
                .labelStyle(.iconOnly)
                .tag(false)
            Label("Schedule List", systemImage: "list.bullet")
                .labelStyle(.iconOnly)
                .tag(true)
        }
        .pickerStyle(.segmented)
        .labelsHidden()
        .fixedSize()
        .accessibilityIdentifier("LiveTV.guide.layout")
    }

    private var refreshButton: some View {
        Button("Refresh", systemImage: "arrow.clockwise") { Task { await refresh() } }
            .labelStyle(.iconOnly)
            .accessibilityIdentifier("LiveTV.guide.refresh")
    }

    private func load(day: Date) async {
        let window = LiveTVGuideWindow(day: day, now: now, calendar: calendar)
        await store.guide.load(window, session: store.session)
    }

    private func refreshSchedule() async {
        guard !refreshingSchedule else { return }
        refreshingSchedule = true
        defer { refreshingSchedule = false }
        await refresh()
    }

    private func refresh() async {
        // Keep the current viewport and its time origin on a refresh.
        let date = selectedDay
        let window = store.guide.window.flatMap { $0.day == date ? $0 : nil }
            ?? LiveTVGuideWindow(day: date, now: now, calendar: calendar)
        async let guide: Void = store.guide.load(window, session: store.session)
        async let channels: Void = store.reload(.channels)
        async let timers: Void = store.reload(.scheduled)
        async let permission: Void = store.guide.loadRecordingPermission(session: store.session)
        async let coverage: Void = store.guide.loadCoverage(after: .now, session: store.session)
        _ = await(guide, channels, timers, permission, coverage)
    }

    #if os(tvOS)
        private func wrapping(_ rows: [LiveTVGuideRow], timeline: Bool) -> LiveTVChannelWrapping {
            LiveTVChannelWrapping(ids: rows.map(\.id), jump: $jump, timeline: timeline, enabled: wrappingEnabled) { end in
                guard let row = end == .first ? rows.first : rows.last else { return }
                let target = timeline ? LiveTVGuideProgram.nearest(to: focusTime ?? now, in: row.programs)
                    : (end == .first ? row.programs.first : row.programs.last)
                focusedProgram = target?.id
                accessibleProgram = target?.id
            }
        }

    #endif
    private func scheduleList(_ rows: [LiveTVGuideRow]) -> some View {
        #if os(tvOS)
            ScrollView {
                LazyVStack(alignment: .leading, spacing: ContentSpacing.group, pinnedViews: [.sectionHeaders]) {
                    ForEach(rows) { row in
                        scheduleSection(row, rows: rows).id(row.id)
                    }
                }
                .scrollTargetLayout()
                .padding(.horizontal)
            }
            .modifier(wrapping(rows, timeline: false))
            .focusSection()
            .onExitCommand { dateFocused = true }
            .accessibilityIdentifier("LiveTV.guide.list")
        #else
            List(rows) { row in scheduleSection(row, rows: rows) }
                .listStyle(.plain)
                .refreshable { await refreshSchedule() }
                .accessibilityIdentifier("LiveTV.guide.list")
        #endif
    }

    private func scheduleSection(_ row: LiveTVGuideRow, rows: [LiveTVGuideRow]) -> some View {
        Section {
            ForEach(row.programs) { program in
                airingButton(program, row.channel.displayTitle, layout: nil, rows: rows)
            }
        } header: {
            LiveTVGuideChannelLabel(
                name: row.channel.displayTitle, number: row.channel.channelNumber,
                artwork: store.session.mediaProvider.artworkURLs(for: row.channel, request: .init(role: .square, maxWidth: 160)),
                compact: false
            )
        }
    }

    private func airingButton(_ program: LiveTVGuideProgram, _ channel: String, layout: LiveTVGuideGridLayout?, rows: [LiveTVGuideRow]) -> some View {
        let inGrid = layout != nil
        let compact = layout == .compact
        let scheduled = store.hasScheduled(program)
        let live = program.start <= now && now < program.end
        return Button {
            selection = program
        } label: {
            VStack(alignment: .leading, spacing: compact ? 2 : ContentSpacing.caption) {
                HStack(spacing: 4) {
                    if compact, scheduled {
                        Image(systemName: "record.circle")
                    }
                    Text(program.name)
                        .lineLimit(inGrid ? 1 : nil)
                }
                .font(compact ? .subheadline.weight(live ? .semibold : .medium) : .headline)
                HStack(spacing: ContentSpacing.group) {
                    Text(program.timeText)
                    if scheduled, !compact {
                        Image(systemName: "record.circle")
                    } else if live, !inGrid {
                        Text("On Now")
                    }
                }
                .font(compact ? .caption : .subheadline)
                .foregroundStyle(.secondary)
                .lineLimit(inGrid ? 1 : nil)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(inGrid ? ContentSpacing.group : 0)
            .frame(maxHeight: compact ? .infinity : nil, alignment: .topLeading)
            .background {
                if compact, live {
                    RoundedRectangle(cornerRadius: 8).fill(Color.accentColor.opacity(0.24))
                } else if inGrid {
                    RoundedRectangle(cornerRadius: 8).fill(.quaternary)
                }
            }
            .clipped()
            .contentShape(.rect)
        }
        #if !os(tvOS)
        .buttonStyle(.plain)
        #endif
        .accessibilityLabel(Text(program.name))
        .accessibilityValue(accessibilityValue(program, channel: channel, scheduled: scheduled, live: live))
        .accessibilityIdentifier("LiveTV.guide.airing." + program.id)
        #if os(tvOS)
            .focused($focusedProgram, equals: program.id)
            .accessibilityFocused($accessibleProgram, equals: program.id)
            .onChange(of: focusedProgram == program.id || accessibleProgram == program.id) { _, focused in
                if focused, jump == nil {
                    focusTime = max(program.start, store.guide.window?.start ?? program.start)
                }
            }
            .modifier(LiveTVRowNavigation(
                first: inGrid ? rows.first?.id == program.channelID : rows.first?.programs.first?.id == program.id,
                last: inGrid ? rows.last?.id == program.channelID : rows.last?.programs.last?.id == program.id,
                jump: $jump, isFocused: focusedProgram == program.id
            ))
        #endif
    }

    private func accessibilityValue(_ program: LiveTVGuideProgram, channel: String, scheduled: Bool, live: Bool) -> Text {
        if scheduled {
            Text("\(channel), \(program.timeText), Scheduled")
        } else if live {
            Text("\(channel), \(program.timeText), On Now")
        } else {
            Text("\(channel), \(program.timeText)")
        }
    }
}

private struct LiveTVGuideRow: Identifiable {
    let id: String
    let channel: MediaItem
    let programs: [LiveTVGuideProgram]

    var lanes: [[LiveTVGuideProgram]] {
        var lanes: [[LiveTVGuideProgram]] = []
        for program in programs {
            if let index = lanes.firstIndex(where: { ($0.last?.end ?? .distantPast) <= program.start }) {
                lanes[index].append(program)
            } else {
                lanes.append([program])
            }
        }
        return lanes
    }
}

private enum LiveTVGuideGridLayout {
    case compact
    case wide
}

private struct GuideScrollPosition: Equatable {
    let offset: CGFloat
    let viewportWidth: CGFloat
}

#if os(visionOS)
    private struct GuideViewport: Equatable {
        let timeText: String
        let containsNow: Bool
    }

    private struct GuideViewportKey: PreferenceKey {
        static let defaultValue: GuideViewport? = nil
        static func reduce(value: inout GuideViewport?, nextValue: () -> GuideViewport?) {
            value = nextValue() ?? value
        }
    }
#endif

private struct LiveTVGuideGrid<AiringButton: View>: View {
    let rows: [LiveTVGuideRow]
    let window: LiveTVGuideWindow
    let now: Date
    let layout: LiveTVGuideGridLayout
    let provider: any MediaProviderSession
    @ViewBuilder let rowButton: (LiveTVGuideProgram, String) -> AiringButton
    @State private var scrollPosition = GuideScrollPosition(offset: 0, viewportWidth: 0)
    #if os(visionOS)
        private var viewport: GuideViewport? {
            guard let range = window.visibleTimeRange(
                offset: scrollPosition.offset, viewportWidth: scrollPosition.viewportWidth,
                channelWidth: channelWidth, halfHourWidth: halfHourWidth
            ) else { return nil }
            return GuideViewport(timeText: range.formatted(.interval.hour().minute()), containsNow: range.contains(now))
        }
    #endif
    @ScaledMetric(relativeTo: .subheadline) private var compactLaneHeight: CGFloat = 62
    @ScaledMetric(relativeTo: .caption) private var compactHeaderHeight: CGFloat = 32

    #if os(tvOS)
        private let wideChannelWidth: CGFloat = 260
        private let wideHalfHourWidth: CGFloat = 220
        @ScaledMetric(relativeTo: .subheadline) private var wideLaneHeight: CGFloat = 104
    #elseif os(visionOS)
        private let wideChannelWidth: CGFloat = 248
        private let wideHalfHourWidth: CGFloat = 150
        @ScaledMetric(relativeTo: .subheadline) private var wideLaneHeight: CGFloat = 76
    #else
        private let wideChannelWidth: CGFloat = 160
        private let wideHalfHourWidth: CGFloat = 140
        @ScaledMetric(relativeTo: .subheadline) private var wideLaneHeight: CGFloat = 66
    #endif

    private var channelWidth: CGFloat {
        layout == .compact ? 80 : wideChannelWidth
    }

    private var halfHourWidth: CGFloat {
        layout == .compact ? 112 : wideHalfHourWidth
    }

    private var laneHeight: CGFloat {
        layout == .compact ? compactLaneHeight : wideLaneHeight
    }

    private var headerHeight: CGFloat {
        layout == .compact ? compactHeaderHeight : laneHeight
    }

    private var timelineWidth: CGFloat {
        distance(to: window.end)
    }

    var body: some View {
        ScrollView([.horizontal, .vertical]) {
            LazyVStack(alignment: .leading, spacing: 1, pinnedViews: [.sectionHeaders]) {
                Section {
                    ForEach(rows) { row in
                        let lanes = row.lanes
                        HStack(alignment: .top, spacing: 0) {
                            pinnedChannel(height: CGFloat(lanes.count) * laneHeight) {
                                channelLabel(row.channel)
                            }
                            .accessibilityIdentifier("LiveTV.guide.channel." + row.id)
                            VStack(spacing: 0) {
                                ForEach(lanes.indices, id: \.self) { index in
                                    lane(lanes[index], channel: row.channel.displayTitle)
                                }
                            }
                        }
                        .id(row.id)
                    }
                } header: {
                    HStack(spacing: 0) {
                        pinnedChannel(height: headerHeight) {
                            Text("Channels").font(layout == .compact ? .caption.weight(.semibold) : .headline)
                        }
                        timeHeader
                    }
                    .background(.background)
                    .accessibilityHidden(true)
                }
            }
            #if os(tvOS)
            .scrollTargetLayout()
            #endif
        }
        .onScrollGeometryChange(for: GuideScrollPosition.self) { geometry in
            GuideScrollPosition(offset: max(0, geometry.contentOffset.x + geometry.contentInsets.leading), viewportWidth: geometry.visibleRect.width)
        } action: { _, position in
            scrollPosition = position
        }
        #if os(visionOS)
        .preference(key: GuideViewportKey.self, value: viewport)
        #endif
        #if os(tvOS)
        .focusSection()
        #endif
        .accessibilityIdentifier("LiveTV.guide.grid")
    }

    private var timeHeader: some View {
        let slots = Int((window.end.timeIntervalSince(window.start) / 1800).rounded(.up))
        return HStack(spacing: 0) {
            ForEach(0 ..< slots, id: \.self) { offset in
                let date = window.start.addingTimeInterval(Double(offset) * 1800)
                Text(date, format: .dateTime.hour().minute())
                    .font((layout == .compact ? Font.caption : .subheadline).monospacedDigit())
                    .lineLimit(1)
                    .padding(.leading, ContentSpacing.group)
                    .frame(width: min(halfHourWidth, timelineWidth - distance(to: date)), alignment: .leading)
            }
        }
        .frame(height: headerHeight)
    }

    private func pinnedChannel(height: CGFloat, @ViewBuilder label: () -> some View) -> some View {
        label()
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: layout == .compact ? .center : .leading)
            .padding(.horizontal, layout == .compact ? 3 : ContentSpacing.group)
            .frame(width: channelWidth, height: height)
            .background(.background)
            .offset(x: scrollPosition.offset)
            .zIndex(1)
    }

    private func channelLabel(_ channel: MediaItem) -> some View {
        LiveTVGuideChannelLabel(
            name: channel.displayTitle, number: channel.channelNumber,
            artwork: provider.artworkURLs(for: channel, request: .init(role: .square, maxWidth: 160)),
            compact: layout == .compact
        )
    }

    private func lane(_ programs: [LiveTVGuideProgram], channel: String) -> some View {
        ZStack(alignment: .topLeading) {
            ForEach(programs) { program in
                let start = distance(to: max(window.start, program.start))
                let end = distance(to: min(window.end, program.end))
                rowButton(program, channel)
                    .frame(width: max(1, end - start - 2), height: laneHeight - 2)
                    .offset(x: start)
            }
            if window.start <= now, now < window.end {
                Rectangle()
                    .fill(.tint)
                    .frame(width: layout == .compact ? 2 : 1, height: laneHeight)
                    .offset(x: distance(to: now))
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
        }
        .frame(width: timelineWidth, height: laneHeight, alignment: .topLeading)
    }

    private func distance(to date: Date) -> CGFloat {
        CGFloat(date.timeIntervalSince(window.start) / 1800) * halfHourWidth
    }
}

private struct LiveTVGuideChannelLabel: View {
    let name: String
    let number: String?
    let artwork: [URL]
    let compact: Bool
    @State private var failedArtwork: [URL]?

    private var showsArtwork: Bool {
        !artwork.isEmpty && artwork != failedArtwork
    }

    var body: some View {
        Group {
            if compact {
                VStack(spacing: 2) {
                    logo
                    if let number {
                        Text(number)
                            .font(.caption.weight(.semibold).monospacedDigit())
                    }
                    if number == nil || !showsArtwork {
                        Text(name)
                            .font(.caption.weight(.semibold))
                            .multilineTextAlignment(.center)
                            .lineLimit(number == nil && !showsArtwork ? 2 : 1)
                    }
                }
                .padding(.horizontal, 3)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(.quaternary, in: .rect(cornerRadius: 8))
                .padding(.bottom, 2)
            } else {
                HStack(spacing: ContentSpacing.caption) {
                    if let number {
                        Text(number)
                            .monospacedDigit()
                            .fixedSize()
                    }
                    logo.frame(maxWidth: 44)
                    Text(name).lineLimit(2)
                }
                .font(.headline)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text([number, name].compactMap { $0 }.joined(separator: ", ")))
    }

    @ViewBuilder
    private var logo: some View {
        if showsArtwork {
            AsyncPoster(url: artwork.first, contentMode: .fit, placeholderSymbol: "tv", fallbackURLs: Array(artwork.dropFirst())) {
                failedArtwork = artwork
            }
            .frame(height: 25)
            .clipped()
            .accessibilityHidden(true)
        }
    }
}

private struct LiveTVAiringView: View {
    @Environment(\.dismiss) private var dismiss
    @StoredContentPolicy private var policy
    let program: LiveTVGuideProgram
    let channel: MediaItem
    let store: LiveTVStore
    let play: (ItemRef) -> Void

    @State private var confirmation: Confirmation?
    @State private var isReviewing = false
    @State private var error: String?
    @State private var now = Date.now

    private struct Confirmation {
        let retry: Bool
    }

    private var isAdmitted: Bool {
        policy.admits(MediaItem(officialRating: program.rating, type: .liveProgram)) && policy.admits(channel)
    }

    private var confirmationTitle: LocalizedStringKey {
        confirmation?.retry == true ? "Retry Recording Request?" : "Record Program?"
    }

    var body: some View {
        NavigationStack {
            List {
                if isAdmitted {
                    Section {
                        Text(channel.displayTitle)
                        Text(program.start, format: .dateTime.weekday(.wide).month().day())
                        Text(program.timeText)
                    }
                    actions
                } else {
                    RestrictedContentView()
                }
            }
            .navigationTitle(isAdmitted ? program.name : String(localized: "Restricted Content"))
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    GusCloseButton { dismiss() }
                }
            }
            .task {
                while !Task.isCancelled {
                    now = .now
                    do { try await Task.sleep(for: .seconds(15)) } catch { return }
                }
            }
            .onChange(of: isAdmitted) { _, allowed in
                if !allowed {
                    confirmation = nil
                }
            }
            .alert(confirmationTitle, isPresented: Binding(
                get: { confirmation != nil },
                set: {
                    if !$0 {
                        confirmation = nil
                    }
                }
            ), presenting: confirmation) { confirmation in
                Button(confirmation.retry ? "Send Again" : "Record") {
                    Task { await record(retry: confirmation.retry) }
                }
                Button("Cancel", role: .cancel) {}
            } message: { confirmation in
                if confirmation.retry {
                    Text("The DVR currently lists no timer for \(program.name) on \(channel.displayTitle) at \(startText). The previous request is still unconfirmed.")
                } else {
                    Text("Record \(program.name) on \(channel.displayTitle) at \(startText)?")
                }
            }
        }
    }

    private var actions: some View {
        Section {
            if program.start <= now, now < program.end {
                Button("Watch Live", systemImage: "play.fill") {
                    tune()
                }
                .accessibilityIdentifier("LiveTV.guide.watch")
                #if os(iOS)
                    VideoPlaybackSetupButton(item: channel) { selection in
                        tune(selection.applying(to: PlaybackRequest(item: channel)))
                    }
                #endif
            }
            if store.hasScheduled(program) {
                Label("Scheduled", systemImage: "checkmark.circle")
            } else if program.end > now, store.guide.canRecord {
                recordingControls
            }
            if let error {
                Text(error).foregroundStyle(.secondary)
            }
        }
    }

    @ViewBuilder private var recordingControls: some View {
        let outcome = store.guide.recordingOutcomes[program.id]
        if outcome == .accepted || outcome == .uncertain {
            Text(outcome == .accepted
                ? "Recording request accepted. Check the schedule to confirm."
                : "Recording request unconfirmed. Check the schedule before trying again.")
                .foregroundStyle(.secondary)
        }
        if isReviewing || outcome == .pending {
            ProgressView()
        } else {
            Button(outcome == .accepted || outcome == .uncertain ? "Check Recording" : "Record", systemImage: "record.circle") {
                Task { await review() }
            }
            .accessibilityIdentifier("LiveTV.guide.record")
        }
    }

    private var startText: String {
        program.start.formatted(date: .abbreviated, time: .shortened)
    }

    private func tune(_ request: PlaybackRequest? = nil) {
        guard store.session.isActive, program.admitted, ContentRatingGate.admitsStored(channel),
              program.start <= .now, program.end > .now else { return }
        play(ItemRef(item: channel, serverID: store.session.server.id, userID: store.session.user.id, playbackRequest: request))
    }

    private func review() async {
        guard !isReviewing else { return }
        isReviewing = true
        error = nil
        defer { isReviewing = false }
        do {
            let result = try await store.guide.review(program, session: store.session)
            guard isAdmitted else { return }
            switch result {
            case .ready: confirmation = Confirmation(retry: false)
            case .unconfirmed: confirmation = Confirmation(retry: true)
            case .scheduled: await store.reload(.scheduled, superseding: true)
            }
        } catch {
            show(error)
        }
    }

    private func record(retry: Bool) async {
        error = nil
        do {
            try await store.guide.record(program, retry: retry, session: store.session)
            await store.reload(.scheduled, superseding: true)
        } catch {
            show(error)
        }
    }

    private func show(_ thrown: Error) {
        let failure = GusError(from: thrown)
        guard store.session.isActive, !failure.isCancellation else { return }
        failure.handleIfUnauthorized(session: store.session)
        error = failure.localizedDescription
    }
}

private extension LiveTVGuideProgram {
    var timeText: String {
        (start ..< end).formatted(.interval.hour().minute())
    }
}
