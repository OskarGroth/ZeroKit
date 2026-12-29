import CoreGraphics
import Foundation
import Metal
import QuartzCore
@_spi(ZeroKitGPU) import ZeroKitCore
import simd

/// Lab 13 — 36,500-Event / 12-Calendar / 365-Day Continuous Metal Calendar
///
/// Built to match the real-world 36,500-event / 12-calendar / 365-day workload
/// (100 events/day including full-day, multi-hour, overnight split, and multilingual CJK/Arabic/Latin events)
/// with ZERO cell recycling, ZERO `UIHostingConfiguration`, ZERO `UICollectionView`/`NSCollectionView`
/// host split, and **0 MB** pre-rendered event-block bitmap caches:
/// - Flat per-day buckets give O(visibleDays) culling + early vertical cutoff across all 365 days.
/// - Pure-POD O(C·L) sweep-line overlap lane layout with Apple/Google Calendar right-lane span
///   expansion, sticky scrolled titles on tall/full-day blocks, and computed overnight continuations.
/// - Perceptually uniform log2 zoom (`1D ↔ 3D ↔ 7D ↔ 14D` + cursor-anchored trackpad pinch),
///   smooth animated fade/scale + overlap-lane reflow when toggling the 12 calendar pills,
///   live drag-to-reschedule, and frame-matched 5s Stress Test telemetry (`step + buildScene + encode`).
@MainActor
public final class Calendar36kLab {
    public struct CalendarSource: Sendable {
        public let index: Int
        public let name: String
        public let symbol: String
        public let colorDark: SIMD4<Float>
        public let colorLight: SIMD4<Float>
    }

    public struct CalendarEvent: Sendable {
        public let id: Int
        public let calendarIndex: Int
        public var dayIndex: Int          // 0..<365 (2026)
        public var startMinute: Int       // 0..<1440
        public var durationMinutes: Int   // 20...1440 (may cross midnight into dayIndex + 1)
        public let title: String
        public var isOvernight: Bool {
            (startMinute + durationMinutes) > 1440 && (dayIndex + 1) < Calendar36kLab.totalDays
        }
    }

    public struct PlacedSegment: Sendable {
        public let eventID: Int
        public let calendarIndex: Int
        public let dayIndex: Int
        public let startMinute: Int
        public let endMinute: Int         // clipped to 0...1440 for this day
        public let isContinuation: Bool   // second half of an overnight event
        public let continuesNextDay: Bool // first half of an overnight event
        public let laneIndex: Int
        public let laneSpan: Int          // expands into adjacent unoccupied lanes
        public let laneCount: Int
        /// Normalized horizontal layout `[0, 1]` inside the day column (pan/zoom invariant!)
        public var normX: Float { Float(laneIndex) / Float(max(1, laneCount)) }
        public var normW: Float { Float(laneSpan) / Float(max(1, laneCount)) }
    }

    public struct StressSummary: Sendable {
        public let frames: Int
        public let cpuP50Ms: Double
        public let cpuP95Ms: Double
        public let cpuMaxMs: Double
        public let gpuP50Ms: Double
        public let gpuP95Ms: Double
        public let gpuMaxMs: Double
        public let overBudgetCount: Int
        public let avgFPS: Double
    }

    private struct RawSeg {
        let eventID: Int32
        let calIdx: UInt8
        let startMin: Int16
        let endMin: Int16
        let flags: UInt8 // bit 0 = isContinuation, bit 1 = continuesNextDay
    }

    private struct LaneSpring {
        var x: Spring1D
        var w: Spring1D
    }

    private struct ExitingSegment {
        let seg: PlacedSegment
        let normX: Float
        let normW: Float
    }

    nonisolated public static let totalDays = 365
    nonisolated public static let eventsPerDay = 100
    nonisolated public static let totalEventCount = totalDays * eventsPerDay // 36,500
    public static let todayDayIndex = 130 // Mon May 11, 2026
    public static let nowMinuteOfDay: Float = 10.0 * 60.0 + 38.0 // 10:38 AM

    public static let calendars: [CalendarSource] = [
        CalendarSource(index: 0,  name: "Engineering", symbol: "chevron.left.forwardslash.chevron.right",
                       colorDark: SIMD4(0.14, 0.56, 1.00, 1), colorLight: SIMD4(0.00, 0.44, 0.94, 1)),
        CalendarSource(index: 1,  name: "Design",      symbol: "paintbrush.pointed.fill",
                       colorDark: SIMD4(0.75, 0.36, 0.96, 1), colorLight: SIMD4(0.58, 0.20, 0.84, 1)),
        CalendarSource(index: 2,  name: "Product",     symbol: "sparkles",
                       colorDark: SIMD4(1.00, 0.62, 0.08, 1), colorLight: SIMD4(0.86, 0.47, 0.00, 1)),
        CalendarSource(index: 3,  name: "Leadership",  symbol: "person.2.fill",
                       colorDark: SIMD4(1.00, 0.30, 0.26, 1), colorLight: SIMD4(0.86, 0.16, 0.14, 1)),
        CalendarSource(index: 4,  name: "Customers",   symbol: "video.fill",
                       colorDark: SIMD4(0.20, 0.82, 0.36, 1), colorLight: SIMD4(0.11, 0.62, 0.24, 1)),
        CalendarSource(index: 5,  name: "Infra",       symbol: "server.rack",
                       colorDark: SIMD4(0.20, 0.70, 0.94, 1), colorLight: SIMD4(0.05, 0.52, 0.78, 1)),
        CalendarSource(index: 6,  name: "Personal",    symbol: "heart.fill",
                       colorDark: SIMD4(1.00, 0.24, 0.42, 1), colorLight: SIMD4(0.86, 0.12, 0.30, 1)),
        CalendarSource(index: 7,  name: "Focus",       symbol: "bolt.fill",
                       colorDark: SIMD4(0.42, 0.40, 0.96, 1), colorLight: SIMD4(0.32, 0.29, 0.82, 1)),
        CalendarSource(index: 8,  name: "Hiring",      symbol: "person.badge.plus",
                       colorDark: SIMD4(0.22, 0.78, 0.84, 1), colorLight: SIMD4(0.06, 0.58, 0.65, 1)),
        CalendarSource(index: 9,  name: "Finance",     symbol: "chart.bar.fill",
                       colorDark: SIMD4(0.95, 0.78, 0.12, 1), colorLight: SIMD4(0.72, 0.54, 0.00, 1)),
        CalendarSource(index: 10, name: "Travel",      symbol: "airplane",
                       colorDark: SIMD4(0.32, 0.86, 0.68, 1), colorLight: SIMD4(0.08, 0.62, 0.46, 1)),
        CalendarSource(index: 11, name: "Research",    symbol: "atom",
                       colorDark: SIMD4(1.00, 0.44, 0.38, 1), colorLight: SIMD4(0.84, 0.28, 0.22, 1)),
    ]

    // MARK: - Precomputed Zero-Allocation Formatting Tables

    private static let timeStrings: [String] = {
        var arr: [String] = []
        arr.reserveCapacity(1441)
        for m in 0...1440 {
            let mm = m % 1440
            let h = mm / 60
            let min = mm % 60
            let h12 = (h % 12 == 0) ? 12 : (h % 12)
            let suf = h < 12 ? "a" : "p"
            if min == 0 {
                arr.append("\(h12)\(suf)")
            } else if min < 10 {
                arr.append("\(h12):0\(min)\(suf)")
            } else {
                arr.append("\(h12):\(min)\(suf)")
            }
        }
        return arr
    }()

    private static let hourLabels: [String] = (0...24).map { h in
        if h == 0 || h == 24 { return "12 AM" }
        if h == 12 { return "12 PM" }
        return h < 12 ? "\(h) AM" : "\(h - 12) PM"
    }

    private static let calPillIDs: [String] = (0..<12).map { "lab13_cal_\($0)" }
    private static let calPillLabels: [String] = calendars.map { "\($0.name) Calendar" }

    private struct DayHeaderMeta {
        let weekday: String
        let weekdayMonth: String
        let domStr: String
        let domInt: Int
        let monthShort: String
        let isWeekend: Bool
    }

    private static let weekdayShort = ["MON", "TUE", "WED", "THU", "FRI", "SAT", "SUN"]
    private static let monthShort = ["Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"]
    private static let monthLengths = [31, 28, 31, 30, 31, 30, 31, 31, 30, 31, 30, 31]

    private static let dayHeaders: [DayHeaderMeta] = {
        var out: [DayHeaderMeta] = []
        out.reserveCapacity(totalDays)
        var m = 0, dom = 1
        for day in 0..<totalDays {
            let wd = (day + 3) % 7 // Jan 1, 2026 = Thu
            let wdStr = weekdayShort[wd]
            let mStr = monthShort[m]
            out.append(DayHeaderMeta(
                weekday: wdStr,
                weekdayMonth: "\(wdStr) · \(mStr)",
                domStr: "\(dom)",
                domInt: dom,
                monthShort: mStr,
                isWeekend: wd >= 5
            ))
            dom += 1
            if dom > monthLengths[m] {
                dom = 1
                m = min(11, m + 1)
            }
        }
        return out
    }()

    // MARK: - Data & Layout State

    public private(set) var events: [CalendarEvent] = []
    private var calendarEventCounts: [Int] = Array(repeating: 0, count: 12)
    /// Per-day index of every event touching `day` (including overnight continuations from `day - 1`).
    private var dayBuckets: [[Int]] = []
    /// Direct 365-slot O(1) cached overlap layouts per day (zero Dictionary hashing).
    private var dayLayoutCache: ContiguousArray<[PlacedSegment]?> = ContiguousArray(repeating: nil, count: totalDays)
    private var dataGenerated = false

    // Reusable scratch buffers for zero-allocation cold-day overlap layout
    private var scratchRawSegs: [RawSeg] = []
    private var scratchLaneEnds: [Int16] = []
    private var scratchAssignedLanes: [Int] = []
    private var scratchLaneSegs: [[Int]] = []
    private var rangeStringCache: [Int: String] = [:]

    public var enabledCalendarsMask: UInt16 = 0x0FFF // All 12 enabled
    public var selectedEventID: Int?
    public var lastVisibleEventCount: Int = 0
    public var lastRenderedCardCount: Int = 0
    public var lastLayoutRebuildCount: Int = 0

    // MARK: - Animated Calendar Filter Springs (Fade/Scale + Day-Normalized Lane Reflow!)

    private var calendarAlphaSprings: [Spring1D] = (0..<12).map { _ in
        Spring1D.apple(response: 0.24, dampingFraction: 0.88, initial: 1.0)
    }
    /// Smoothly animates surviving visible cards' normalized `[0, 1]` `(normX, normW)` during calendar toggle reflow.
    /// Automatically cleared once all springs settle -> zero steady-state memory or CPU cost!
    private var laneSprings: [Int: LaneSpring] = [:]
    /// Snapshot of visible segments belonging to calendars animating out (`alpha -> 0`), rendered shrinking behind survivors.
    private var exitingByDay: [Int: [ExitingSegment]] = [:]
    private var lastVisibleDayRange: ClosedRange<Int> = 130...136

    // MARK: - Continuous 2D Viewport & Zoom Springs

    public var scrollX = ScrollAxisState() // horizontal across 365 days
    public var scrollY = ScrollAxisState() // vertical across 24 hours
    /// Perceptually uniform log2(visibleDays) spring (`0.0` = 1D ... `log2(14)` = 14D)
    private var logDaysSpring = Spring1D.apple(response: 0.30, dampingFraction: 0.88, initial: log2f(7.0))
    /// Smoothly interpolated hour row height (46pt ... 104pt)
    public var hourHeightSpring = Spring1D.apple(response: 0.28, dampingFraction: 0.86, initial: 76.0)
    public var maxPinchDays: Float = 14.0
    public var currentVisibleDays: Float { max(1.0, min(14.0, exp2f(logDaysSpring.position))) }
    public var targetVisibleDays: Float { max(1.0, min(14.0, exp2f(logDaysSpring.target))) }
    public var gridViewportRect: CGRect { lastGridViewport }
    public var inspectorRect: CGRect { lastInspectorRectPt }

    public func calendarAlpha(at index: Int) -> Float {
        guard index >= 0 && index < calendarAlphaSprings.count else { return 1.0 }
        return max(0, min(1, calendarAlphaSprings[index].position))
    }

    public var activeEventTotalCount: Int {
        ensureDataLoaded()
        var total = 0
        for i in 0..<12 where ((enabledCalendarsMask >> UInt16(i)) & 1) != 0 {
            total += calendarEventCounts[i]
        }
        return total
    }

    public func configureForMobile(defaultVisibleDays: Float = 3.0, defaultHourHeight: Float = 66.0) {
        maxPinchDays = 7.0
        let clamped = max(1.0, min(maxPinchDays, defaultVisibleDays))
        logDaysSpring.snap(to: log2f(clamped))
        hourHeightSpring.snap(to: defaultHourHeight)
    }

    public func selectDemoMiddayEvent() {
        ensureDataLoaded()
        let segs = layoutSegments(forDay: Self.todayDayIndex)
        if let pick = segs.first(where: { $0.startMinute >= 9 * 60 && $0.startMinute <= 11 * 60 + 30 && ($0.endMinute - $0.startMinute) >= 45 && ($0.endMinute - $0.startMinute) < 600 }) {
            selectedEventID = pick.eventID
        } else if let first = segs.first {
            selectedEventID = first.eventID
        }
    }

    private var hasInitializedScroll = false
    private var lastGridViewport: CGRect = .zero
    private var lastInspectorRectPt: CGRect = .zero
    private var lastDayWidthPt: CGFloat = 140
    private var lastHourHeightPt: CGFloat = 76
    private var lastTimeGutterW: CGFloat = 58
    private var lastHeaderH: CGFloat = 54
    private var lastRenderedSegments: [(PlacedSegment, CGRect)] = []
    private var isZoomAnchoring = false
    private var zoomAnchorDay: Float = Float(Calendar36kLab.todayDayIndex) + 3.5
    private var zoomAnchorFrac: Float = 0.5
    private var isAnimatingToTargetX = false
    private var targetScrollXSpring = Spring1D.apple(response: 0.34, dampingFraction: 0.88, initial: 0)
    private var isAnimatingToTargetY = false
    private var targetScrollYSpring = Spring1D.apple(response: 0.34, dampingFraction: 0.88, initial: 0)

    // MARK: - Live Drag-to-Reschedule State

    public private(set) var draggingEventID: Int?
    private var dragGrabOffsetMin: Float = 0
    private var dragPointerPt: CGPoint = .zero
    private var dragMovedEnough = false
    private var dragStartPt: CGPoint = .zero

    // MARK: - Built-in 5s Stress Test (Frame-Matched Full App Work Telemetry)

    public private(set) var isStressTestRunning: Bool = false
    private var stressStartTime: CFTimeInterval = 0
    private var stressElapsed: Double = 0
    private var stressDuration: Double = 5.0
    private var stressCPUSamples: [Double] = []
    private var stressGPUSamples: [Double] = []
    private var stressOverBudget: Int = 0
    private var cachedStressBannerText: String = ""
    private var lastStressBannerDeciSec: Int = -1
    public private(set) var lastStressSummary: StressSummary?

    private var hasActiveCalendarTransitions: Bool {
        if !laneSprings.isEmpty || !exitingByDay.isEmpty { return true }
        for s in calendarAlphaSprings where !s.isSettled { return true }
        return false
    }

    public var isAnimating: Bool {
        abs(scrollX.velocity) > 0.5
            || abs(scrollY.velocity) > 0.5
            || !logDaysSpring.isSettled
            || !hourHeightSpring.isSettled
            || isAnimatingToTargetX
            || isAnimatingToTargetY
            || hasActiveCalendarTransitions
            || isStressTestRunning
    }

    public init() {}

    // MARK: - Lazy Deterministic 36,500-Event Generation (~3 ms)

    public func ensureDataLoaded() {
        guard !dataGenerated else { return }
        dataGenerated = true

        var rng: UInt64 = 0x5A3B_91C7_4E2F_8D01
        @inline(__always)
        func nextU64() -> UInt64 {
            rng &+= 0x9E37_79B9_7F4A_7C15
            var z = rng
            z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
            z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
            return z ^ (z >> 31)
        }
        @inline(__always)
        func nextInt(_ bound: Int) -> Int {
            Int(nextU64() % UInt64(max(1, bound)))
        }

        // Rich realistic titles including accented Latin, CJK, and Arabic (matching Banana's multilingual fixture!)
        let titlesByCal: [[String]] = [
            ["Metal Shader Review", "Compositor Profiling", "PR Triage", "Atlas Memory Audit", "Zero-Copy Decode Sync", "Core Layout RFC", "Frame Pacing Clinic", "Build Pipeline Fix"],
            ["Liquid Glass Critique", "デザインレビュー", "Icon Grid Polish", "Typography Spec", "Motion Curves Review", "Dark Mode Contrast", "مراجعة التصميم", "Component Audit"],
            ["Q2 Roadmap Review", "Launch Checklist", "Beta Feedback Debrief", "Pricing Experiment", "Activation Funnel", "Release Readiness", "Customer Discovery", "Weekly Demo"],
            ["Staff Sync", "Exec Weekly", "Org Planning", "Quarterly OKRs", "Board Prep", "Architecture Council", "Strategy Offsite", "All-Hands Dry Run"],
            ["Enterprise Onboarding", "顧客ミーティング", "Design Partner Call", "Renewal Check-in", "Live Bug Triage", "Workflow Deep Dive", "Account Review", "Migration Planning"],
            ["Cluster Failover Drill", "GPU CI Runner Tuning", "Telemetry Alerting", "CDN Edge Rollout", "Latency Postmortem", "DB Sharding Check", "Security Patch Window", "Backup Verify"],
            ["Café w/ Maja", "Morning Run", "Dentist Appt", "Pick Up Groceries", "Gym Strength", "Dinner Reservation", "Call Family", "Evening Walk"],
            ["Deep Work: Renderer", "Write Architecture Doc", "Benchmark Analysis", "Zero-Inbox Block", "Refactor Text Engine", "Spec Writing", "Reading Block", "Prototype Sprint"],
            ["Frontend Loop: Final", "Graphics Eng Screen", "Debrief: Staff iOS", "Portfolio Review", "Hiring Manager Sync", "Offer Calibration", "System Design Panel", "Candidate Chat"],
            ["Monthly Close", "Cloud Spend Review", "Runway Forecast", "Vendor Renewal", "Tax Prep Sync", "Payroll Sign-off", "Budget Allocation", "Invoice Audit"],
            ["Flight ARN -> SFO", "Hotel Check-in", "Train to Downtown", "Airport Transfer", "Lounge Stopover", "Rental Car Pickup", "Red-Eye Connection", "Gate Boarding"],
            ["SDF Anti-Aliasing Study", "Paper Club: 3DGS", "Glyph Hinting Notes", "Spring Physics Lab", "GPU Culling Paper", "Colorimetry Notes", "Cache Hierarchy Test", "Shader Math Session"],
        ]

        let fullDayTitles = [
            "All-Day Engineering Offsite",
            "Design Sprint · Full Day",
            "On-Call Primary Rotation",
            "WWDC Lab Sessions",
            "Customer Summit (All Day)",
            "Tokyo Partner Visit · 終日",
            "Release Freeze Window",
            "Travel Day · Stockholm -> SF",
            "Focus Day · No Meetings",
            "Quarterly Planning Retreat"
        ]

        let overnightDurations = [75, 90, 120, 150]
        let longDurations = [120, 150, 180, 240, 300, 360, 480]
        let stdDurations = [20, 25, 30, 30, 35, 45, 50, 60]

        events.reserveCapacity(Self.totalEventCount)
        dayBuckets = Array(repeating: [], count: Self.totalDays)
        calendarEventCounts = Array(repeating: 0, count: 12)
        for d in 0..<Self.totalDays {
            dayBuckets[d].reserveCapacity(Self.eventsPerDay + 10)
        }

        var eventID = 0
        for day in 0..<Self.totalDays {
            for slot in 0..<Self.eventsPerDay {
                let calIdx = (slot + day * 3 + nextInt(5)) % Self.calendars.count
                let titles = titlesByCal[calIdx]
                var title = titles[nextInt(titles.count)]

                // Authentic 100 events/day mix (36,500 total across 365 days):
                // - 2 full-day (24h: 00:00–24:00) or 10h–14h blocks per day (matching Banana's long columns!)
                // - 8 multi-hour blocks (2h–8h) per day (offsites, deep work, travel, shifts)
                // - 6 overnight events/day crossing midnight (22:45–23:45 for 75–150 min)
                // - 84 timed meetings/blocks (20–60 min) stratified cleanly across 24h
                let startMin: Int
                let duration: Int
                if slot < 2 {
                    if slot == 0 {
                        startMin = 0
                        duration = 1440 // Full 24h day block
                        title = fullDayTitles[(day + nextInt(fullDayTitles.count)) % fullDayTitles.count]
                    } else {
                        startMin = (6 + nextInt(5)) * 60 // 6:00 AM .. 10:00 AM
                        duration = (8 + nextInt(5)) * 60 // 8h .. 12h long shift/block
                    }
                } else if slot < 10 {
                    startMin = (7 + nextInt(12)) * 60 + nextInt(2) * 30
                    duration = longDurations[nextInt(longDurations.count)]
                } else if slot < 16 && day < Self.totalDays - 1 {
                    startMin = (22 * 60 + 45) + ((slot - 10) % 5) * 15
                    duration = overnightDurations[nextInt(overnightDurations.count)]
                } else {
                    let band = slot - 16 // 0..<84
                    let baseSlot: Int
                    if band < 42 {
                        baseSlot = 32 + ((band * 46) / 42) // 08:00..19:30
                    } else if band < 64 {
                        baseSlot = ((band - 42) * 32) / 22 // 00:00..07:45
                    } else {
                        baseSlot = 78 + (((band - 64) * 16) / 20) // 19:30..23:15
                    }
                    let jitterSlot = max(0, min(93, baseSlot + (nextInt(3) - 1)))
                    startMin = jitterSlot * 15
                    duration = stdDurations[nextInt(stdDurations.count)]
                }

                let clampedDur = (day == Self.totalDays - 1) ? min(duration, max(20, 1440 - startMin)) : duration
                let ev = CalendarEvent(
                    id: eventID,
                    calendarIndex: calIdx,
                    dayIndex: day,
                    startMinute: startMin,
                    durationMinutes: clampedDur,
                    title: title
                )
                events.append(ev)
                calendarEventCounts[calIdx] += 1
                dayBuckets[day].append(eventID)
                if ev.isOvernight {
                    dayBuckets[day + 1].append(eventID)
                }
                eventID += 1
            }
        }
    }

    /// Centralized event rescheduling/resizing keeping `dayBuckets`, computed `isOvernight`, and layouts 100% consistent!
    private func updateEventTiming(eventID eid: Int, newDay: Int, newStartMinute: Int, newDurationMinutes: Int) {
        guard eid >= 0 && eid < events.count else { return }
        let oldDay = events[eid].dayIndex
        let oldOvernight = events[eid].isOvernight

        let targetDay = max(0, min(Self.totalDays - 1, newDay))
        let clampedStart = max(0, min(1440 - 20, newStartMinute))
        let maxDur = (targetDay == Self.totalDays - 1) ? max(20, 1440 - clampedStart) : 1440
        let clampedDur = max(20, min(maxDur, newDurationMinutes))

        let newOvernight = (clampedStart + clampedDur > 1440) && (targetDay + 1 < Self.totalDays)
        if oldDay == targetDay && events[eid].startMinute == clampedStart && events[eid].durationMinutes == clampedDur {
            return
        }

        // Remove from old day buckets if day changed or overnight continuation dropped
        if targetDay != oldDay {
            dayBuckets[oldDay].removeAll { $0 == eid }
            if oldOvernight && oldDay + 1 < Self.totalDays {
                dayBuckets[oldDay + 1].removeAll { $0 == eid }
            }
            dayBuckets[targetDay].append(eid)
        } else if oldOvernight && !newOvernight && oldDay + 1 < Self.totalDays {
            dayBuckets[oldDay + 1].removeAll { $0 == eid }
        }

        events[eid].dayIndex = targetDay
        events[eid].startMinute = clampedStart
        events[eid].durationMinutes = clampedDur

        if newOvernight && (!oldOvernight || targetDay != oldDay) {
            if !dayBuckets[targetDay + 1].contains(eid) {
                dayBuckets[targetDay + 1].append(eid)
            }
        }

        invalidateDayLayout(oldDay)
        if oldDay + 1 < Self.totalDays { invalidateDayLayout(oldDay + 1) }
        invalidateDayLayout(targetDay)
        if targetDay + 1 < Self.totalDays { invalidateDayLayout(targetDay + 1) }
    }

    // MARK: - Per-Day Pure-POD O(C·L) Overlap Lane Layout

    private func layoutSegments(forDay day: Int) -> [PlacedSegment] {
        guard day >= 0 && day < Self.totalDays else { return [] }
        if let cached = dayLayoutCache[day] { return cached }
        lastLayoutRebuildCount += 1

        let bucket = dayBuckets[day]
        scratchRawSegs.removeAll(keepingCapacity: true)
        if scratchRawSegs.capacity < bucket.count { scratchRawSegs.reserveCapacity(bucket.count) }
        let mask = enabledCalendarsMask

        for eid in bucket {
            let ev = events[eid]
            guard ((mask >> UInt16(ev.calendarIndex)) & 1) != 0 else { continue }
            if ev.dayIndex == day {
                let rawEnd = ev.startMinute + ev.durationMinutes
                let clippedEnd = min(1440, rawEnd)
                if clippedEnd > ev.startMinute {
                    let flags: UInt8 = rawEnd > 1440 ? 2 : 0
                    scratchRawSegs.append(RawSeg(
                        eventID: Int32(ev.id),
                        calIdx: UInt8(ev.calendarIndex),
                        startMin: Int16(ev.startMinute),
                        endMin: Int16(clippedEnd),
                        flags: flags
                    ))
                }
            } else if ev.dayIndex == day - 1 && ev.isOvernight {
                let overflowEnd = min(1440, (ev.startMinute + ev.durationMinutes) - 1440)
                if overflowEnd > 0 {
                    scratchRawSegs.append(RawSeg(
                        eventID: Int32(ev.id),
                        calIdx: UInt8(ev.calendarIndex),
                        startMin: 0,
                        endMin: Int16(overflowEnd),
                        flags: 1
                    ))
                }
            }
        }

        scratchRawSegs.sort { a, b in
            if a.startMin != b.startMin { return a.startMin < b.startMin }
            if a.endMin != b.endMin { return a.endMin > b.endMin }
            return a.eventID < b.eventID
        }

        var placed: [PlacedSegment] = []
        placed.reserveCapacity(scratchRawSegs.count)

        let total = scratchRawSegs.count
        var idx = 0
        while idx < total {
            var clusterEnd = scratchRawSegs[idx].endMin
            var j = idx + 1
            while j < total && scratchRawSegs[j].startMin < clusterEnd {
                if scratchRawSegs[j].endMin > clusterEnd { clusterEnd = scratchRawSegs[j].endMin }
                j += 1
            }

            scratchLaneEnds.removeAll(keepingCapacity: true)
            scratchAssignedLanes.removeAll(keepingCapacity: true)
            let clusterLen = j - idx
            if scratchAssignedLanes.capacity < clusterLen { scratchAssignedLanes.reserveCapacity(clusterLen) }

            for k in idx..<j {
                let s = scratchRawSegs[k]
                var chosen = -1
                for l in 0..<scratchLaneEnds.count {
                    if scratchLaneEnds[l] <= s.startMin {
                        chosen = l
                        scratchLaneEnds[l] = s.endMin
                        break
                    }
                }
                if chosen < 0 {
                    chosen = scratchLaneEnds.count
                    scratchLaneEnds.append(s.endMin)
                    if scratchLaneSegs.count <= chosen {
                        scratchLaneSegs.append([])
                    } else {
                        scratchLaneSegs[chosen].removeAll(keepingCapacity: true)
                    }
                }
                scratchAssignedLanes.append(chosen)
                scratchLaneSegs[chosen].append(k)
            }

            let totalLanes = max(1, scratchLaneEnds.count)
            // O(C·L) right-lane expansion using sorted per-lane interval lists + binary search!
            for k in idx..<j {
                let s = scratchRawSegs[k]
                let myLane = scratchAssignedLanes[k - idx]
                var span = 1
                while myLane + span < totalLanes {
                    let laneList = scratchLaneSegs[myLane + span]
                    // Binary search first interval in laneList with endMin > s.startMin (intervals in one lane are disjoint & sorted!)
                    var lo = 0, hi = laneList.count
                    while lo < hi {
                        let mid = (lo + hi) >> 1
                        if scratchRawSegs[laneList[mid]].endMin <= s.startMin {
                            lo = mid + 1
                        } else {
                            hi = mid
                        }
                    }
                    if lo < laneList.count && scratchRawSegs[laneList[lo]].startMin < s.endMin {
                        break
                    }
                    span += 1
                }
                placed.append(PlacedSegment(
                    eventID: Int(s.eventID),
                    calendarIndex: Int(s.calIdx),
                    dayIndex: day,
                    startMinute: Int(s.startMin),
                    endMinute: Int(s.endMin),
                    isContinuation: (s.flags & 1) != 0,
                    continuesNextDay: (s.flags & 2) != 0,
                    laneIndex: myLane,
                    laneSpan: span,
                    laneCount: totalLanes
                ))
            }
            for l in 0..<totalLanes {
                scratchLaneSegs[l].removeAll(keepingCapacity: true)
            }
            idx = j
        }

        dayLayoutCache[day] = placed
        return placed
    }

    private func invalidateDayLayout(_ day: Int) {
        if day >= 0 && day < Self.totalDays {
            dayLayoutCache[day] = nil
        }
    }

    public func invalidateAllLayouts() {
        for i in 0..<Self.totalDays {
            dayLayoutCache[i] = nil
        }
    }

    // MARK: - Smooth Calendar Filter Toggle Transitions

    @inline(__always)
    private static func segKey(day: Int, eventID: Int) -> Int {
        (day << 20) | (eventID & 0xFFFFF)
    }

    private func applyCalendarMaskWithAnimation(_ newMask: UInt16) {
        let oldMask = enabledCalendarsMask
        guard newMask != oldMask else { return }

        // 1. Capture pre-toggle normalized positions for visible days BEFORE mutating mask!
        var prevPositions: [Int: (Float, Float)] = [:]
        prevPositions.reserveCapacity(512)
        for day in lastVisibleDayRange {
            let oldSegs = layoutSegments(forDay: day)
            var dayExiting: [ExitingSegment] = exitingByDay[day] ?? []
            for seg in oldSegs {
                let key = Self.segKey(day: day, eventID: seg.eventID)
                let curX = laneSprings[key]?.x.position ?? seg.normX
                let curW = laneSprings[key]?.w.position ?? seg.normW
                let calBit = UInt16(1) << UInt16(seg.calendarIndex)
                if (newMask & calBit) == 0 {
                    // Calendar turning OFF: animate shrinking & fading out from its current position!
                    dayExiting.append(ExitingSegment(seg: seg, normX: curX, normW: curW))
                    laneSprings.removeValue(forKey: key)
                } else {
                    prevPositions[key] = (curX, curW)
                }
            }
            // If a calendar was previously exiting and just got re-enabled, remove it from exitingByDay!
            dayExiting.removeAll { ((newMask >> UInt16($0.seg.calendarIndex)) & 1) != 0 }
            if dayExiting.isEmpty {
                exitingByDay.removeValue(forKey: day)
            } else {
                exitingByDay[day] = dayExiting
            }
        }
        // Clean up re-enabled calendars across ALL retained offscreen days too (prevents stuck exitingByDay / suppressed hits!)
        for day in Array(exitingByDay.keys) where !lastVisibleDayRange.contains(day) {
            if var list = exitingByDay[day] {
                list.removeAll { ((newMask >> UInt16($0.seg.calendarIndex)) & 1) != 0 }
                if list.isEmpty {
                    exitingByDay.removeValue(forKey: day)
                } else {
                    exitingByDay[day] = list
                }
            }
        }

        // 2. Apply new mask, drive per-calendar alpha/scale springs, and invalidate cached day layouts!
        enabledCalendarsMask = newMask
        for i in 0..<12 {
            let isOn = ((newMask >> UInt16(i)) & 1) != 0
            calendarAlphaSprings[i].target = isOn ? 1.0 : 0.0
        }
        invalidateAllLayouts()

        // 3. Seed lane-reflow springs for visible surviving cards whose normalized `(normX, normW)` changed!
        for day in lastVisibleDayRange {
            let newSegs = layoutSegments(forDay: day)
            for seg in newSegs {
                let key = Self.segKey(day: day, eventID: seg.eventID)
                if let (oldX, oldW) = prevPositions[key] {
                    if abs(oldX - seg.normX) > 0.002 || abs(oldW - seg.normW) > 0.002 {
                        if var existing = laneSprings[key] {
                            existing.x.target = seg.normX
                            existing.w.target = seg.normW
                            laneSprings[key] = existing
                        } else {
                            var sx = Spring1D.apple(response: 0.28, dampingFraction: 0.86, initial: oldX)
                            sx.target = seg.normX
                            var sw = Spring1D.apple(response: 0.28, dampingFraction: 0.86, initial: oldW)
                            sw.target = seg.normW
                            laneSprings[key] = LaneSpring(x: sx, w: sw)
                        }
                    }
                }
            }
        }
    }

    // MARK: - Stress Test & Navigation API

    public func startStressTest(now: CFTimeInterval) {
        ensureDataLoaded()
        // Enforce deterministic full 12-calendar benchmark configuration!
        if enabledCalendarsMask != 0x0FFF {
            enabledCalendarsMask = 0x0FFF
            invalidateAllLayouts()
        }
        for i in 0..<12 { calendarAlphaSprings[i].snap(to: 1.0) }
        laneSprings.removeAll(keepingCapacity: false)
        exitingByDay.removeAll(keepingCapacity: false)
        selectedEventID = nil

        isStressTestRunning = true
        stressStartTime = now
        stressElapsed = 0
        stressCPUSamples.removeAll(keepingCapacity: true)
        stressCPUSamples.reserveCapacity(720)
        stressGPUSamples.removeAll(keepingCapacity: true)
        stressGPUSamples.reserveCapacity(720)
        stressOverBudget = 0
        lastStressBannerDeciSec = -1
        cachedStressBannerText = "Stress 5.0s · 0 frames · 0 > 8.3ms · 0 MB cache"
        lastStressSummary = nil
        isAnimatingToTargetX = false
        isAnimatingToTargetY = false
        isZoomAnchoring = false
    }

    public func stopStressTest() {
        guard isStressTestRunning else { return }
        isStressTestRunning = false
        if !stressCPUSamples.isEmpty {
            let sortedCPU = stressCPUSamples.sorted()
            let sortedGPU = stressGPUSamples.sorted()
            func pct(_ arr: [Double], _ p: Double) -> Double {
                guard !arr.isEmpty else { return 0 }
                let idx = min(arr.count - 1, max(0, Int(Double(arr.count - 1) * p)))
                return arr[idx]
            }
            let fps = stressElapsed > 0.05 ? Double(stressCPUSamples.count) / stressElapsed : 120.0
            lastStressSummary = StressSummary(
                frames: stressCPUSamples.count,
                cpuP50Ms: pct(sortedCPU, 0.50),
                cpuP95Ms: pct(sortedCPU, 0.95),
                cpuMaxMs: sortedCPU.last ?? 0,
                gpuP50Ms: pct(sortedGPU, 0.50),
                gpuP95Ms: pct(sortedGPU, 0.95),
                gpuMaxMs: sortedGPU.last ?? 0,
                overBudgetCount: stressOverBudget,
                avgFPS: fps
            )
        }
    }

    public func recordStressFrame(cpuMs: Double, gpuMs: Double?) {
        guard isStressTestRunning else { return }
        stressCPUSamples.append(cpuMs)
        if let gpuMs, gpuMs.isFinite && gpuMs > 0 {
            stressGPUSamples.append(gpuMs)
            if max(cpuMs, gpuMs) > 8.33 {
                stressOverBudget += 1
            }
        } else if cpuMs > 8.33 {
            stressOverBudget += 1
        }
    }

    public func recordStressGPUFrame(gpuMs: Double) {
        guard isStressTestRunning, gpuMs.isFinite, gpuMs > 0 else { return }
        stressGPUSamples.append(gpuMs)
        if gpuMs > 8.33 {
            stressOverBudget += 1
        }
    }

    public func setVisibleDaysPreset(_ days: Float) {
        isStressTestRunning = false
        isAnimatingToTargetX = false
        let clamped = max(1.0, min(14.0, days))
        if !isZoomAnchoring {
            zoomAnchorFrac = 0.5
            zoomAnchorDay = currentDayAt(viewportFrac: 0.5)
        }
        isZoomAnchoring = true
        logDaysSpring.target = log2f(clamped)
    }

    public func jumpToToday() {
        isStressTestRunning = false
        isZoomAnchoring = false
        // Settle any in-flight preset zoom before computing absolute day-width target so Today always lands on May 11!
        if !logDaysSpring.isSettled {
            logDaysSpring.snap(to: logDaysSpring.position)
        }
        let vpW = max(80.0, Float(lastGridViewport.width))
        let dayW = vpW / currentVisibleDays
        scrollX.updateExtents(content: Float(Self.totalDays) * dayW, viewport: vpW)
        let targetX = max(0, min(scrollX.maxOffset, Float(Self.todayDayIndex) * dayW))
        let targetY = max(0, min(scrollY.maxOffset, 8.0 * Float(hourHeightSpring.position)))
        targetScrollXSpring.position = scrollX.offset
        targetScrollXSpring.velocity = 0
        targetScrollXSpring.target = targetX
        isAnimatingToTargetX = true
        targetScrollYSpring.position = scrollY.offset
        targetScrollYSpring.velocity = 0
        targetScrollYSpring.target = targetY
        isAnimatingToTargetY = true
    }

    public func currentDayAt(viewportFrac: Float) -> Float {
        let vpW = max(80.0, Float(lastGridViewport.width))
        let dayW = vpW / currentVisibleDays
        return (scrollX.offset + vpW * viewportFrac) / max(1.0, dayW)
    }

    private func applyZoomAnchor() {
        guard lastGridViewport.width > 40 else { return }
        let vpW = Float(lastGridViewport.width)
        let newDayW = vpW / currentVisibleDays
        let newTotalW = Float(Self.totalDays) * newDayW
        scrollX.updateExtents(content: newTotalW, viewport: vpW)
        scrollX.snapTo(max(0, min(scrollX.maxOffset, zoomAnchorDay * newDayW - vpW * zoomAnchorFrac)))
        lastDayWidthPt = CGFloat(newDayW)
    }

    // MARK: - Step & Input

    @discardableResult
    public func step(dt: Float, now: CFTimeInterval) -> Bool {
        ensureDataLoaded()
        var active = false

        if isStressTestRunning {
            stressElapsed = now - stressStartTime
            if stressElapsed >= stressDuration {
                stopStressTest()
                return true
            }
            let t = Float(stressElapsed / stressDuration) // 0...1
            let zoomWave: Float
            if t < 0.35 {
                zoomWave = 7.0 + (14.0 - 7.0) * (t / 0.35)
            } else if t < 0.72 {
                zoomWave = 14.0 + (3.0 - 14.0) * ((t - 0.35) / 0.37)
            } else {
                zoomWave = 3.0 + (7.0 - 3.0) * ((t - 0.72) / 0.28)
            }
            logDaysSpring.snap(to: log2f(zoomWave))
            let vpW = Float(lastGridViewport.width > 40 ? lastGridViewport.width : 1080)
            let dayW = max(30.0, vpW / zoomWave)
            let totalW = Float(Self.totalDays) * dayW
            scrollX.updateExtents(content: totalW, viewport: vpW)
            let panDays = Float(Self.todayDayIndex) + sinf(t * .pi * 2.0) * 62.0 + t * 48.0
            scrollX.snapTo(max(0, min(scrollX.maxOffset, panDays * dayW)))

            let hourH = Float(hourHeightSpring.position)
            let vpH = Float(lastGridViewport.height > 40 ? lastGridViewport.height : 560)
            scrollY.updateExtents(content: 24.0 * hourH, viewport: vpH)
            let nextY = max(0, min(scrollY.maxOffset, (7.5 + sinf(t * .pi * 4.0) * 5.2) * hourH))
            scrollY.snapTo(nextY)
            return true
        }

        // Step per-calendar fade/scale springs & prune finished exiting segments
        var anyCalAnimating = false
        for i in 0..<12 {
            if !calendarAlphaSprings[i].isSettled {
                calendarAlphaSprings[i].step(dt: dt)
                anyCalAnimating = true
            }
        }
        if !exitingByDay.isEmpty {
            var emptyDays: [Int] = []
            for (day, list) in exitingByDay {
                let kept = list.filter {
                    let isOn = ((enabledCalendarsMask >> UInt16($0.seg.calendarIndex)) & 1) != 0
                    return !isOn && calendarAlphaSprings[$0.seg.calendarIndex].position > 0.01
                }
                if kept.isEmpty {
                    emptyDays.append(day)
                } else if kept.count != list.count {
                    exitingByDay[day] = kept
                }
            }
            for d in emptyDays { exitingByDay.removeValue(forKey: d) }
            if !exitingByDay.isEmpty { anyCalAnimating = true }
        }
        if !laneSprings.isEmpty {
            var settledKeys: [Int] = []
            for key in laneSprings.keys {
                if var sp = laneSprings[key] {
                    sp.x.step(dt: dt)
                    sp.w.step(dt: dt)
                    if sp.x.isSettled && sp.w.isSettled {
                        settledKeys.append(key)
                    } else {
                        laneSprings[key] = sp
                    }
                }
            }
            for k in settledKeys { laneSprings.removeValue(forKey: k) }
            if !laneSprings.isEmpty { anyCalAnimating = true }
        }
        if anyCalAnimating { active = true }

        if !logDaysSpring.isSettled {
            logDaysSpring.step(dt: dt)
            if isZoomAnchoring { applyZoomAnchor() }
            if logDaysSpring.isSettled { isZoomAnchoring = false }
            active = true
        } else if isZoomAnchoring {
            applyZoomAnchor()
            isZoomAnchoring = false
        }

        if !hourHeightSpring.isSettled {
            hourHeightSpring.step(dt: dt)
            active = true
        }

        if isAnimatingToTargetX {
            targetScrollXSpring.step(dt: dt)
            scrollX.snapTo(targetScrollXSpring.position)
            if targetScrollXSpring.isSettled { isAnimatingToTargetX = false }
            active = true
        } else if !isZoomAnchoring && scrollX.step(dt: dt) {
            active = true
        }

        if isAnimatingToTargetY {
            targetScrollYSpring.step(dt: dt)
            scrollY.snapTo(targetScrollYSpring.position)
            if targetScrollYSpring.isSettled { isAnimatingToTargetY = false }
            active = true
        } else if scrollY.step(dt: dt) {
            active = true
        }

        return active
    }

    public func handleScrollY(deltaY: Float, isPrecise: Bool, began: Bool, ended: Bool) {
        isStressTestRunning = false
        isAnimatingToTargetY = false
        scrollY.applyDelta(deltaY, isPreciseTrackpad: isPrecise, isGestureBegan: began, isGestureEnded: ended)
    }

    public func handleScrollYInput(
        deltaY: Float,
        isTouchMayBegin: Bool,
        isTouchActive: Bool,
        isTouchEnded: Bool,
        isMomentum: Bool,
        isMomentumEnded: Bool,
        isDiscrete: Bool,
        now: CFAbsoluteTime
    ) {
        isStressTestRunning = false
        isAnimatingToTargetY = false
        scrollY.applyScrollInput(
            delta: deltaY,
            isTouchActive: isTouchActive,
            isTouchEnded: isTouchEnded,
            isMomentum: isMomentum,
            isMomentumEnded: isMomentumEnded,
            isDiscrete: isDiscrete,
            isTouchMayBegin: isTouchMayBegin,
            allowBounce: true,
            now: now
        )
    }

    public func handleScrollX(deltaX: Float, isPrecise: Bool, began: Bool, ended: Bool) {
        isStressTestRunning = false
        isAnimatingToTargetX = false
        isZoomAnchoring = false
        scrollX.applyDelta(deltaX, isPreciseTrackpad: isPrecise, isGestureBegan: began, isGestureEnded: ended)
    }

    public func handleScrollXInput(
        deltaX: Float,
        isTouchMayBegin: Bool,
        isTouchActive: Bool,
        isTouchEnded: Bool,
        isMomentum: Bool,
        isMomentumEnded: Bool,
        isDiscrete: Bool,
        now: CFAbsoluteTime
    ) {
        isStressTestRunning = false
        isAnimatingToTargetX = false
        isZoomAnchoring = false
        scrollX.applyScrollInput(
            delta: deltaX,
            isTouchActive: isTouchActive,
            isTouchEnded: isTouchEnded,
            isMomentum: isMomentum,
            isMomentumEnded: isMomentumEnded,
            isDiscrete: isDiscrete,
            isTouchMayBegin: isTouchMayBegin,
            allowBounce: true,
            now: now
        )
    }

    public func handleTouchPan2D(
        deltaX: Float,
        deltaY: Float,
        began: Bool,
        ended: Bool,
        releaseVelX: Float = 0,
        releaseVelY: Float = 0
    ) {
        isStressTestRunning = false
        isAnimatingToTargetX = false
        isAnimatingToTargetY = false
        isZoomAnchoring = false
        if began {
            // Interrupt any in-flight preset zoom immediately so dayW & horizontal extents stay in sync!
            if !logDaysSpring.isSettled {
                logDaysSpring.snap(to: logDaysSpring.position)
                if lastGridViewport.width > 40 {
                    let vpW = Float(lastGridViewport.width)
                    let curDayW = vpW / currentVisibleDays
                    scrollX.updateExtents(content: Float(Self.totalDays) * curDayW, viewport: vpW)
                }
            }
            // Touching moving content immediately arrests stale fling momentum
            scrollX.velocity = 0
            scrollY.velocity = 0
        }
        scrollX.applyDelta(deltaX, isPreciseTrackpad: true, isGestureBegan: began, isGestureEnded: ended)
        scrollY.applyDelta(deltaY, isPreciseTrackpad: true, isGestureBegan: began, isGestureEnded: ended)
        if ended {
            scrollX.velocity = abs(releaseVelX) > 60 ? releaseVelX : 0
            scrollY.velocity = abs(releaseVelY) > 60 ? releaseVelY : 0
        }
    }

    public func handlePinch(delta: Float, pointerPt: CGPoint? = nil) {
        isStressTestRunning = false
        isAnimatingToTargetX = false
        isZoomAnchoring = false
        let frac: Float
        if let pt = pointerPt, lastGridViewport.width > 40 {
            frac = max(0.0, min(1.0, Float((pt.x - lastGridViewport.minX) / lastGridViewport.width)))
        } else {
            frac = 0.5
        }
        let anchorDay = currentDayAt(viewportFrac: frac)
        let nextLog = max(0.0, min(log2f(maxPinchDays), logDaysSpring.position - delta * 1.55))
        logDaysSpring.snap(to: nextLog)
        zoomAnchorDay = anchorDay
        zoomAnchorFrac = frac
        applyZoomAnchor()
    }

    @discardableResult
    public func handleAction(id: String, now: CFTimeInterval = CACurrentMediaTime()) -> Bool {
        ensureDataLoaded()
        switch id {
        case "lab13_preset_1d":  setVisibleDaysPreset(1.0); return true
        case "lab13_preset_3d":  setVisibleDaysPreset(3.0); return true
        case "lab13_preset_7d":  setVisibleDaysPreset(7.0); return true
        case "lab13_preset_14d": setVisibleDaysPreset(14.0); return true
        case "lab13_today":      jumpToToday(); return true
        case "lab13_stress":
            if isStressTestRunning { stopStressTest() } else { startStressTest(now: now) }
            return true
        case "lab13_cal_all":
            let nextMask: UInt16 = (enabledCalendarsMask == 0x0FFF) ? 0x0001 : 0x0FFF
            applyCalendarMaskWithAnimation(nextMask)
            return true
        case "lab13_insp_extend":
            if let eid = selectedEventID, eid >= 0 && eid < events.count {
                let ev = events[eid]
                updateEventTiming(eventID: eid, newDay: ev.dayIndex, newStartMinute: ev.startMinute, newDurationMinutes: min(1440, ev.durationMinutes + 30))
            }
            return true
        case "lab13_insp_close":
            selectedEventID = nil
            return true
        default:
            if id.hasPrefix("lab13_cal_") {
                if let idx = Int(id.dropFirst("lab13_cal_".count)), idx >= 0 && idx < Self.calendars.count {
                    var nextMask = enabledCalendarsMask ^ (UInt16(1) << UInt16(idx))
                    if nextMask == 0 { nextMask = UInt16(1) << UInt16(idx) }
                    applyCalendarMaskWithAnimation(nextMask)
                    return true
                }
            }
            if id.hasPrefix("lab13_ev_") {
                if let eid = Int(id.dropFirst("lab13_ev_".count)), eid >= 0 && eid < events.count {
                    selectedEventID = eid
                    return true
                }
            }
            if id.hasPrefix("lab13_day_focus_") {
                if let day = Int(id.dropFirst("lab13_day_focus_".count)), day >= 0 && day < Self.totalDays {
                    isStressTestRunning = false
                    isAnimatingToTargetX = false
                    zoomAnchorDay = Float(day) + 0.5
                    zoomAnchorFrac = 0.5
                    isZoomAnchoring = true
                    logDaysSpring.target = log2f(1.0)
                    return true
                }
            }
            if id == "lab13_insp_bg" {
                return true
            }
            return false
        }
    }

    public func handlePointerDown(pointPt: CGPoint) -> Bool {
        ensureDataLoaded()
        guard lastGridViewport.contains(pointPt) else { return false }
        if !lastInspectorRectPt.isEmpty && lastInspectorRectPt.contains(pointPt) {
            return false
        }
        for (seg, r) in lastRenderedSegments.reversed() {
            if r.contains(pointPt) {
                selectedEventID = seg.eventID
                draggingEventID = seg.eventID
                dragStartPt = pointPt
                dragPointerPt = pointPt
                dragMovedEnough = false
                let pointerMin = Float((pointPt.y - lastGridViewport.minY + CGFloat(scrollY.offset)) / lastHourHeightPt) * 60.0
                dragGrabOffsetMin = pointerMin - Float(seg.startMinute)
                return true
            }
        }
        selectedEventID = nil
        return false
    }

    public func handlePointerDrag(pointPt: CGPoint) {
        guard let eid = draggingEventID, eid >= 0 && eid < events.count else { return }
        dragPointerPt = pointPt
        if !dragMovedEnough {
            let d = hypot(pointPt.x - dragStartPt.x, pointPt.y - dragStartPt.y)
            if d < 5.0 { return }
            dragMovedEnough = true
        }
        let relX = Float(pointPt.x - lastGridViewport.minX) + scrollX.offset
        let targetDay = max(0, min(Self.totalDays - 1, Int(floorf(relX / max(16.0, Float(lastDayWidthPt))))))
        let relYMin = Float((pointPt.y - lastGridViewport.minY + CGFloat(scrollY.offset)) / lastHourHeightPt) * 60.0 - dragGrabOffsetMin
        let snappedMin = max(0, min(1440 - 30, Int(roundf(relYMin / 15.0)) * 15))
        updateEventTiming(eventID: eid, newDay: targetDay, newStartMinute: snappedMin, newDurationMinutes: events[eid].durationMinutes)
    }

    public func handlePointerUp() {
        draggingEventID = nil
        dragMovedEnough = false
    }

    // MARK: - Scene Builder

    public func buildScene(
        ctx: RenderContext,
        toolbarRightMinX: CGFloat,
        toolbarRect: CGRect,
        bodyRect: CGRect,
        hoveredID: String?,
        pointerPt: CGPoint?
    ) {
        ensureDataLoaded()
        let pad: CGFloat = 18
        let isLight = ctx.isLightMode

        // Parse hovered event ID once per frame (zero heap String interpolations inside the card loop!)
        var hoveredEventID: Int? = nil
        if let hid = hoveredID, hid.hasPrefix("lab13_ev_") {
            hoveredEventID = Int(hid.dropFirst("lab13_ev_".count))
        }

        // MARK: 1. Row 1 Right Toolbar Controls (View Presets 1D/3D/7D/14D + Today + 5s Stress Test)
        var rx = toolbarRect.maxX
        let stressLabel = isStressTestRunning ? "Stop" : "Start 5s Test"
        let stressW = ceil(CGFloat(ctx.atlas.measureWidth(text: stressLabel, role: .semibold, sizePt: 11))) + 44
        let stressR = CGRect(x: rx - stressW, y: toolbarRect.minY + 4, width: stressW, height: 30)
        drawRecipeButton(
            ctx: ctx,
            id: "lab13_stress",
            rect: stressR,
            label: stressLabel,
            symbol: isStressTestRunning ? "stop.fill" : "play.fill",
            style: isStressTestRunning ? .accent : .glass,
            isSelected: isStressTestRunning,
            isHovered: hoveredID == "lab13_stress",
            fontSizePt: 11,
            radiusPt: 15,
            layer: .glassChrome,
            zOrder: 60
        )
        rx = stressR.minX - 6

        let todayW: CGFloat = 60
        let todayR = CGRect(x: rx - todayW, y: toolbarRect.minY + 4, width: todayW, height: 30)
        drawRecipeButton(
            ctx: ctx,
            id: "lab13_today",
            rect: todayR,
            label: "Today",
            style: .glass,
            isHovered: hoveredID == "lab13_today",
            fontSizePt: 11,
            radiusPt: 15,
            layer: .glassChrome,
            zOrder: 60
        )
        rx = todayR.minX - 8

        let presets: [(String, String, Float)] = [
            ("lab13_preset_14d", "14D", 14.0),
            ("lab13_preset_7d",  "7D",  7.0),
            ("lab13_preset_3d",  "3D",  3.0),
            ("lab13_preset_1d",  "1D",  1.0),
        ]
        for (pid, lbl, daysVal) in presets {
            let pw: CGFloat = 38
            if rx - pw < toolbarRightMinX + 6 { break }
            let pr = CGRect(x: rx - pw, y: toolbarRect.minY + 4, width: pw, height: 30)
            let isSel = abs(targetVisibleDays - daysVal) < 0.45
            drawRecipeButton(
                ctx: ctx,
                id: pid,
                rect: pr,
                label: lbl,
                style: isSel ? .primary : .glass,
                isSelected: isSel,
                isHovered: hoveredID == pid,
                role: .tab,
                groupID: "lab13_zoom",
                fontSizePt: 11,
                radiusPt: 15,
                layer: .glassChrome,
                zOrder: 60
            )
            rx = pr.minX - 4
        }

        // MARK: 2. 12-Calendar Filter Strip + Live Workload Telemetry
        let filterBarR = CGRect(x: bodyRect.minX + pad, y: bodyRect.minY, width: max(120, bodyRect.width - pad * 2), height: 30)
        let enabledCount = enabledCalendarsMask.nonzeroBitCount
        var fx = filterBarR.minX

        let allLbl = enabledCount == 12 ? "12 Calendars" : "\(enabledCount)/12 On"
        let allW = ceil(CGFloat(ctx.atlas.measureWidth(text: allLbl, role: .semibold, sizePt: 10.5))) + 18
        let allR = CGRect(x: fx, y: filterBarR.minY + 3, width: allW, height: 24)
        drawRecipeButton(
            ctx: ctx,
            id: "lab13_cal_all",
            rect: allR,
            label: allLbl,
            style: enabledCount == 12 ? .subtle : .accent,
            isSelected: enabledCount == 12,
            isHovered: hoveredID == "lab13_cal_all",
            fontSizePt: 10.5,
            radiusPt: 12,
            layer: .glassChrome,
            zOrder: 58
        )
        fx = allR.maxX + 6

        // Right-side summary telemetry pill (throttled to 10 Hz during stress test to avoid per-frame text shaping churn!)
        let summaryStr: String
        let summaryColor: SIMD4<Float>
        if isStressTestRunning {
            let deci = Int(stressElapsed * 10.0)
            if deci != lastStressBannerDeciSec {
                lastStressBannerDeciSec = deci
                let rem = max(0, stressDuration - stressElapsed)
                cachedStressBannerText = String(format: "Stress %.1fs · %d frames · %d > 8.3ms · 0 MB cache", rem, stressCPUSamples.count, stressOverBudget)
            }
            summaryStr = cachedStressBannerText
            summaryColor = ctx.palette.accent
        } else if let s = lastStressSummary {
            summaryStr = String(format: "%.0f FPS · App p50 %.2f / p95 %.2f / max %.2f ms · %d > 8.3ms · 0 MB cache",
                                s.avgFPS, s.cpuP50Ms, s.cpuP95Ms, s.cpuMaxMs, s.overBudgetCount)
            summaryColor = s.overBudgetCount == 0 ? ctx.palette.good : ctx.palette.warn
        } else {
            var activeTotal = 0
            for i in 0..<12 where ((enabledCalendarsMask >> UInt16(i)) & 1) != 0 {
                activeTotal += calendarEventCounts[i]
            }
            summaryStr = "\(Self.formatInt(activeTotal)) events · 365 days · 0 MB block cache"
            summaryColor = ctx.palette.textSecondary
        }
        let sumW = ceil(CGFloat(ctx.atlas.measureWidth(text: summaryStr, role: .monoMedium, sizePt: 10.5))) + 20
        let sumR = CGRect(x: filterBarR.maxX - sumW, y: filterBarR.minY + 3, width: sumW, height: 24)
        ctx.addRect(
            sumR,
            radiusPt: 12,
            fill: isLight ? SIMD4(0, 0, 0, 0.045) : SIMD4(1, 1, 1, 0.06),
            border: isLight ? SIMD4(0, 0, 0, 0.09) : SIMD4(1, 1, 1, 0.12),
            borderWidthPt: 0.75,
            layer: .glassChrome
        )
        ctx.drawText(summaryStr, xPt: Float(sumR.minX + 10), yPt: Float(sumR.midY - 6.0), role: .monoMedium, sizePt: 10.5, color: summaryColor, clipPt: sumR, layer: .glassChrome)

        let maxPillX = sumR.minX - 10
        for cal in Self.calendars {
            let isOn = ((enabledCalendarsMask >> UInt16(cal.index)) & 1) != 0
            let col = isLight ? cal.colorLight : cal.colorDark
            let pillID = Self.calPillIDs[cal.index]
            let tw = ceil(CGFloat(ctx.atlas.measureWidth(text: cal.name, role: .medium, sizePt: 10.5)))
            let pw = tw + 24
            if fx + pw > maxPillX { break }
            let pr = CGRect(x: fx, y: filterBarR.minY + 3, width: pw, height: 24)
            let vis = max(0, min(1, calendarAlphaSprings[cal.index].position))
            let onFill = SIMD4<Float>(col.x, col.y, col.z, isLight ? 0.15 : 0.22)
            let offFill = isLight ? SIMD4<Float>(0, 0, 0, 0.035) : SIMD4<Float>(1, 1, 1, 0.04)
            let fill = offFill + (onFill - offFill) * vis
            let onBord = SIMD4<Float>(col.x, col.y, col.z, hoveredID == pillID ? 0.75 : 0.45)
            let offBord = isLight ? SIMD4<Float>(0, 0, 0, 0.09) : SIMD4<Float>(1, 1, 1, 0.10)
            let bord = offBord + (onBord - offBord) * vis
            ctx.addRect(pr, radiusPt: 12, fill: fill, border: bord, borderWidthPt: 0.75, layer: .glassChrome)
            ctx.addRect(
                CGRect(x: pr.minX + 7, y: pr.midY - 3.5, width: 7, height: 7),
                radiusPt: 3.5,
                fill: SIMD4(col.x, col.y, col.z, 0.28 + 0.72 * vis),
                layer: .glassChrome
            )
            ctx.drawText(
                cal.name,
                xPt: Float(pr.minX + 18),
                yPt: Float(pr.midY - 6.0),
                role: .medium,
                sizePt: 10.5,
                color: isOn ? ctx.palette.textPrimary : ctx.palette.textMuted,
                clipPt: pr,
                layer: .glassChrome
            )
            ctx.registerHit(HitRegion(
                id: pillID,
                rectPt: pr,
                zOrder: 58,
                role: .toggle,
                label: Self.calPillLabels[cal.index],
                value: isOn ? "on" : "off",
                groupID: "lab13_calendars",
                isSelected: isOn
            ))
            fx = pr.maxX + 5
        }

        // MARK: 3. Calendar Frame & Continuous 2D Grid Geometry
        let cardR = CGRect(
            x: bodyRect.minX + pad,
            y: filterBarR.maxY + 6,
            width: max(220, bodyRect.width - pad * 2),
            height: max(180, bodyRect.maxY - filterBarR.maxY - 12)
        )
        let cardRadius: Float = 14
        let cardBg = isLight ? SIMD4<Float>(0.985, 0.987, 0.992, 1) : SIMD4<Float>(0.088, 0.094, 0.110, 1)
        let headerBg = isLight ? SIMD4<Float>(0.955, 0.960, 0.972, 1) : SIMD4<Float>(0.112, 0.118, 0.138, 1)
        let gridLine = isLight ? SIMD4<Float>(0, 0, 0, 0.075) : SIMD4<Float>(1, 1, 1, 0.075)
        let halfLine = isLight ? SIMD4<Float>(0, 0, 0, 0.035) : SIMD4<Float>(1, 1, 1, 0.032)
        let dayDiv = isLight ? SIMD4<Float>(0, 0, 0, 0.09) : SIMD4<Float>(1, 1, 1, 0.085)

        // Hollow opaque occluder skips ~3.1M hidden Gaussian erf fragments behind opaque `cardR`!
        ctx.addSoftShadow(cardR, radiusPt: cardRadius, sigmaPt: 16, offsetYPt: 6, color: SIMD4(0, 0, 0, isLight ? 0.09 : 0.34), occluderOpaque: true, layer: .cards)
        ctx.addRect(cardR, radiusPt: cardRadius, fill: cardBg, border: ctx.palette.border, borderWidthPt: 1.0, layer: .cards)

        let gutterW: CGFloat = 58
        let headerH: CGFloat = 52
        let sbThick: CGFloat = 11
        let gridViewport = CGRect(
            x: cardR.minX + gutterW,
            y: cardR.minY + headerH,
            width: max(80, cardR.width - gutterW - sbThick),
            height: max(80, cardR.height - headerH - sbThick)
        )
        lastTimeGutterW = gutterW
        lastHeaderH = headerH

        let visDays = currentVisibleDays
        let prevVpW = lastGridViewport.width
        let dayW = gridViewport.width / CGFloat(visDays)
        let hourH = CGFloat(hourHeightSpring.position)
        let totalW = CGFloat(Self.totalDays) * dayW
        let totalH = 24.0 * hourH

        if hasInitializedScroll && prevVpW > 40 && abs(prevVpW - gridViewport.width) > 0.5 {
            let oldDayW = prevVpW / CGFloat(visDays)
            let centerDay = (CGFloat(scrollX.offset) + prevVpW * 0.5) / max(1.0, oldDayW)
            scrollX.updateExtents(content: Float(totalW), viewport: Float(gridViewport.width))
            scrollX.snapTo(max(0, min(scrollX.maxOffset, Float(centerDay * dayW - gridViewport.width * 0.5))))
        } else {
            scrollX.updateExtents(content: Float(totalW), viewport: Float(gridViewport.width))
        }
        scrollY.updateExtents(content: Float(totalH), viewport: Float(gridViewport.height))
        lastGridViewport = gridViewport
        lastDayWidthPt = dayW
        lastHourHeightPt = hourH

        if !hasInitializedScroll {
            hasInitializedScroll = true
            let initX = max(0, min(scrollX.maxOffset, Float(Self.todayDayIndex) * Float(dayW)))
            let initY = max(0, min(scrollY.maxOffset, 7.75 * Float(hourH)))
            scrollX.snapTo(initX)
            scrollY.snapTo(initY)
        }

        ctx.registerScrollZone(id: "lab13_cal_hscroll", rectPt: cardR, isHorizontal: true)

        let offX = CGFloat(scrollX.offset)
        let offY = CGFloat(scrollY.offset)

        // Exact bounded visible day range (no extra offscreen day examined!)
        let firstDay = max(0, Int(floor(offX / dayW)))
        let lastDay = max(firstDay, min(Self.totalDays - 1, Int(floor((offX + gridViewport.width - 0.01) / dayW))))
        lastVisibleDayRange = firstDay...lastDay
        let firstHour = max(0, Int(floor(offY / hourH)))
        let lastHour = min(24, Int(ceil((offY + gridViewport.height) / hourH)))

        // MARK: 4. Sticky Top Header Background & Day Columns
        let headerBarR = CGRect(x: cardR.minX + 1, y: cardR.minY + 1, width: cardR.width - 2, height: headerH - 1)
        ctx.addRect(headerBarR, radiusPt: 0, fill: headerBg, clipPt: cardR.insetBy(dx: 1, dy: 1), layer: .cards)
        ctx.addRect(CGRect(x: cardR.minX, y: cardR.minY + headerH - 1, width: cardR.width, height: 1), fill: dayDiv, layer: .cards)
        ctx.addRect(CGRect(x: cardR.minX + gutterW - 1, y: cardR.minY, width: 1, height: cardR.height - sbThick), fill: dayDiv, layer: .cards)

        let leadMeta = Self.dayHeaders[firstDay]
        ctx.drawText(leadMeta.monthShort, xPt: Float(cardR.minX + 10), yPt: Float(cardR.minY + 12), role: .bold, sizePt: 12, color: ctx.palette.textPrimary, clipPt: headerBarR, layer: .cards)
        ctx.drawText("2026", xPt: Float(cardR.minX + 10), yPt: Float(cardR.minY + 29), role: .monoMedium, sizePt: 10, color: ctx.palette.textMuted, clipPt: headerBarR, layer: .cards)

        let headerClip = CGRect(x: gridViewport.minX, y: cardR.minY, width: gridViewport.width, height: headerH)
        let weekendBg = isLight ? SIMD4<Float>(0, 0, 0, 0.022) : SIMD4<Float>(1, 1, 1, 0.018)
        let todayColBg = SIMD4<Float>(ctx.palette.accent.x, ctx.palette.accent.y, ctx.palette.accent.z, isLight ? 0.04 : 0.055)
        let dayNumSz: CGFloat = dayW < 78 ? 12.5 : 14.0
        let dayNumY = Float(cardR.minY + (dayW < 78 ? 27.5 : 26.5))

        for day in firstDay...lastDay {
            let x = gridViewport.minX + CGFloat(day) * dayW - offX
            let colR = CGRect(x: x, y: gridViewport.minY, width: dayW, height: gridViewport.height)
            let isToday = (day == Self.todayDayIndex)
            let meta = Self.dayHeaders[day]

            if isToday {
                ctx.addRect(colR, fill: todayColBg, clipPt: gridViewport, layer: .cards)
            } else if meta.isWeekend {
                ctx.addRect(colR, fill: weekendBg, clipPt: gridViewport, layer: .cards)
            }
            ctx.addRect(CGRect(x: round(x), y: cardR.minY + 6, width: 1, height: cardR.height - sbThick - 6), fill: dayDiv, clipPt: CGRect(x: gridViewport.minX, y: cardR.minY, width: gridViewport.width, height: cardR.height - sbThick), layer: .cards)

            let showMonthTag = (meta.domInt == 1 || day == firstDay) && dayW >= 72
            let topLbl = showMonthTag ? meta.weekdayMonth : meta.weekday
            let topW = Float(ctx.atlas.measureWidth(text: topLbl, role: .semibold, sizePt: 10))
            let midX = Float(x + dayW * 0.5)
            ctx.drawText(topLbl, xPt: midX - topW * 0.5, yPt: Float(cardR.minY + 7), role: .semibold, sizePt: 10, color: isToday ? ctx.palette.accent : ctx.palette.textMuted, clipPt: headerClip, layer: .cards)

            let numW = Float(ctx.atlas.measureWidth(text: meta.domStr, role: .bold, sizePt: dayNumSz))
            if isToday {
                let pillSz: CGFloat = 24
                ctx.addRect(CGRect(x: x + dayW * 0.5 - pillSz * 0.5, y: cardR.minY + 23, width: pillSz, height: pillSz), radiusPt: Float(pillSz * 0.5), fill: ctx.palette.accent, clipPt: headerClip, layer: .cards)
                ctx.drawText(meta.domStr, xPt: midX - numW * 0.5, yPt: dayNumY, role: .bold, sizePt: dayNumSz, color: SIMD4(1, 1, 1, 1), clipPt: headerClip, layer: .cards)
            } else {
                ctx.drawText(meta.domStr, xPt: midX - numW * 0.5, yPt: dayNumY, role: .bold, sizePt: dayNumSz, color: meta.isWeekend ? ctx.palette.textSecondary : ctx.palette.textPrimary, clipPt: headerClip, layer: .cards)
            }
        }

        // MARK: 5. Horizontal Hour & Half-Hour Gridlines + Sticky Left Time Gutter
        let gutterClip = CGRect(x: cardR.minX, y: gridViewport.minY, width: gutterW - 1, height: gridViewport.height)
        for h in firstHour...lastHour {
            let y = gridViewport.minY + CGFloat(h) * hourH - offY
            if h < 24 {
                ctx.addRect(CGRect(x: gridViewport.minX, y: round(y), width: gridViewport.width, height: 1), fill: gridLine, clipPt: gridViewport, layer: .cards)
                if hourH >= 48 {
                    ctx.addRect(CGRect(x: gridViewport.minX, y: round(y + hourH * 0.5), width: gridViewport.width, height: 1), fill: halfLine, clipPt: gridViewport, layer: .cards)
                }
            }
            if h > 0 && h < 24 {
                let lbl = Self.hourLabels[h]
                let lw = Float(ctx.atlas.measureWidth(text: lbl, role: .monoMedium, sizePt: 10))
                ctx.drawText(lbl, xPt: Float(cardR.minX + gutterW - 8) - lw, yPt: Float(y - 6.5), role: .monoMedium, sizePt: 10, color: ctx.palette.textMuted, clipPt: gutterClip, layer: .cards)
            }
        }

        // MARK: 6. Direct GPU Instanced Event Cards (0 MB Bitmap Cache, Sticky Tall Titles, Animated Toggle Reflow!)
        lastRenderedSegments.removeAll(keepingCapacity: true)
        var visTotal = 0
        var renderedCards = 0
        let visMinStart = max(0, Int(floor(offY / hourH * 60.0)) - 10)
        let visMinEnd = min(1440, Int(ceil((offY + gridViewport.height) / hourH * 60.0)) + 10)
        let padT = max(0.0, min(1.0, (dayW - 70.0) / 70.0))
        let innerPadX: CGFloat = 1.5 + 1.5 * padT
        let laneGap: CGFloat = 1.25 + 1.25 * padT
        let emitPerCardHitRegions = !isAnimating && !isStressTestRunning
        let hasLaneSprings = !laneSprings.isEmpty

        var draggedOverlay: (PlacedSegment, CGRect, CalendarEvent)? = nil

        for day in firstDay...lastDay {
            let colMinX = gridViewport.minX + CGFloat(day) * dayW - offX + innerPadX
            let usableW = max(8.0, dayW - innerPadX * 2)

            // Draw any calendars currently animating OUT behind the expanding surviving cards!
            if let exiting = exitingByDay[day] {
                for exItem in exiting {
                    let seg = exItem.seg
                    if seg.startMinute > visMinEnd || seg.endMinute < visMinStart { continue }
                    let vis = max(0, min(1, calendarAlphaSprings[seg.calendarIndex].position))
                    guard vis > 0.01 else { continue }
                    let ev = events[seg.eventID]
                    let ex = colMinX + CGFloat(exItem.normX) * usableW
                    let ew = max(4.0, CGFloat(exItem.normW) * usableW - laneGap)
                    let ey = gridViewport.minY + CGFloat(seg.startMinute) / 60.0 * hourH - offY
                    let eh = max(16.0, CGFloat(seg.endMinute - seg.startMinute) / 60.0 * hourH - 2.0)
                    let rawR = CGRect(x: ex, y: ey, width: ew, height: eh)
                    let scale = CGFloat(0.88 + 0.12 * vis)
                    let er = CGRect(
                        x: rawR.midX - rawR.width * scale * 0.5,
                        y: rawR.midY - rawR.height * scale * 0.5,
                        width: rawR.width * scale,
                        height: rawR.height * scale
                    )
                    if er.maxY < gridViewport.minY || er.minY > gridViewport.maxY || er.maxX < gridViewport.minX || er.minX > gridViewport.maxX {
                        continue
                    }
                    drawEventCard(
                        ctx: ctx, seg: seg, ev: ev, rect: er, clip: gridViewport,
                        isSelected: false, isHovered: false, isDragging: false,
                        isLight: isLight, cardOpacity: vis, registerHit: false
                    )
                }
            }

            let segs = layoutSegments(forDay: day)
            visTotal += segs.count

            for seg in segs {
                if seg.startMinute > visMinEnd { break } // Chronologically sorted early cutoff!
                if seg.endMinute < visMinStart { continue }
                let ev = events[seg.eventID]
                let vis = max(0, min(1, calendarAlphaSprings[seg.calendarIndex].position))
                guard vis > 0.01 else { continue }

                var normX = seg.normX
                var normW = seg.normW
                if hasLaneSprings, let sp = laneSprings[Self.segKey(day: day, eventID: seg.eventID)] {
                    normX = sp.x.position
                    normW = sp.w.position
                }

                let isRightEdge = (seg.laneIndex + seg.laneSpan >= seg.laneCount)
                let ex = colMinX + CGFloat(normX) * usableW
                let ew = max(5.0, CGFloat(normW) * usableW - (isRightEdge ? 0 : laneGap))
                let ey = gridViewport.minY + CGFloat(seg.startMinute) / 60.0 * hourH - offY
                let eh = max(16.0, CGFloat(seg.endMinute - seg.startMinute) / 60.0 * hourH - 2.0)
                var er = CGRect(x: ex, y: ey, width: ew, height: eh)

                if vis < 0.995 {
                    let scale = CGFloat(0.88 + 0.12 * vis)
                    er = CGRect(
                        x: er.midX - er.width * scale * 0.5,
                        y: er.midY - er.height * scale * 0.5,
                        width: er.width * scale,
                        height: er.height * scale
                    )
                }

                if er.maxY < gridViewport.minY || er.minY > gridViewport.maxY || er.maxX < gridViewport.minX || er.minX > gridViewport.maxX {
                    continue
                }

                lastRenderedSegments.append((seg, er))
                renderedCards += 1

                if draggingEventID == seg.eventID && dragMovedEnough {
                    draggedOverlay = (seg, er, ev)
                    continue
                }
                drawEventCard(
                    ctx: ctx, seg: seg, ev: ev, rect: er, clip: gridViewport,
                    isSelected: selectedEventID == seg.eventID,
                    isHovered: hoveredEventID == seg.eventID,
                    isDragging: false,
                    isLight: isLight,
                    cardOpacity: vis,
                    registerHit: emitPerCardHitRegions
                )
            }
        }
        lastVisibleEventCount = visTotal
        lastRenderedCardCount = renderedCards

        if !emitPerCardHitRegions {
            ctx.registerHit(HitRegion(id: "lab13_grid_surface", rectPt: gridViewport, zOrder: 18, role: .scrollArea, label: "36,500-Event Calendar Timeline"))
        }

        if let (seg, er, ev) = draggedOverlay {
            ctx.addSoftShadow(er, radiusPt: 6, sigmaPt: 10, offsetYPt: 4, color: SIMD4(0, 0, 0, isLight ? 0.22 : 0.55), clipPt: gridViewport, layer: .cardOverlays)
            drawEventCard(
                ctx: ctx, seg: seg, ev: ev, rect: er, clip: gridViewport,
                isSelected: true, isHovered: true, isDragging: true,
                isLight: isLight, cardOpacity: 1.0, registerHit: false
            )
        }

        // MARK: 7. Live Current-Time Hairline & Glowing Dot on Today
        let nowY = gridViewport.minY + CGFloat(Self.nowMinuteOfDay) / 60.0 * hourH - offY
        if nowY >= gridViewport.minY - 8 && nowY <= gridViewport.maxY + 8 {
            let nowRed = SIMD4<Float>(1.0, 0.27, 0.23, 1.0)
            ctx.addRect(CGRect(x: gridViewport.minX, y: round(nowY), width: gridViewport.width, height: 1.5), fill: SIMD4(nowRed.x, nowRed.y, nowRed.z, 0.72), clipPt: gridViewport, layer: .cardOverlays)
            if Self.todayDayIndex >= firstDay && Self.todayDayIndex <= lastDay {
                let todayX = gridViewport.minX + CGFloat(Self.todayDayIndex) * dayW - offX
                ctx.addRect(CGRect(x: todayX - 3.5, y: round(nowY) - 3.5, width: 8, height: 8), radiusPt: 4, fill: nowRed, clipPt: gridViewport, layer: .cardOverlays)
            }
            let nowPill = CGRect(x: cardR.minX + 6, y: round(nowY) - 8, width: gutterW - 11, height: 16)
            ctx.addRect(nowPill, radiusPt: 8, fill: nowRed, clipPt: gutterClip, layer: .cardOverlays)
            let nowTxt = "10:38"
            let nw = Float(ctx.atlas.measureWidth(text: nowTxt, role: .monoMedium, sizePt: 9.5))
            ctx.drawText(nowTxt, xPt: Float(nowPill.midX) - nw * 0.5, yPt: Float(nowPill.midY - 5.5), role: .monoMedium, sizePt: 9.5, color: SIMD4(1, 1, 1, 1), clipPt: gutterClip, layer: .cardOverlays)
        }

        // MARK: 8. Floating Selected-Event Liquid Glass Inspector Pill (bottom-right of calendar canvas)
        lastInspectorRectPt = .zero
        if let eid = selectedEventID, eid >= 0 && eid < events.count {
            let ev = events[eid]
            let cal = Self.calendars[ev.calendarIndex]
            let col = isLight ? cal.colorLight : cal.colorDark
            let inspW: CGFloat = min(350, gridViewport.width - 24)
            let inspH: CGFloat = 56
            let inspR = CGRect(x: gridViewport.maxX - inspW - 12, y: gridViewport.maxY - inspH - 12, width: inspW, height: inspH)
            lastInspectorRectPt = inspR
            ctx.addSoftShadow(inspR, radiusPt: 14, sigmaPt: 12, offsetYPt: 4, color: SIMD4(0, 0, 0, isLight ? 0.14 : 0.42), layer: .overlay)
            ctx.addLiquidGlass(inspR, radiusPt: 14, layer: .overlay)
            ctx.addRect(CGRect(x: inspR.minX + 10, y: inspR.minY + 12, width: 3.5, height: inspH - 24), radiusPt: 1.75, fill: col, layer: .overlay)

            let meta = Self.dayHeaders[ev.dayIndex]
            let endMinMod = (ev.startMinute + ev.durationMinutes) % 1440
            let timeStr = ev.durationMinutes >= 1440
                ? "\(meta.monthShort) \(meta.domStr) · All Day (24h)"
                : "\(meta.monthShort) \(meta.domStr) · \(Self.timeStrings[ev.startMinute])-\(Self.timeStrings[endMinMod])\(ev.isOvernight ? " (+1d)" : "")"
            ctx.drawText(ev.title, xPt: Float(inspR.minX + 20), yPt: Float(inspR.minY + 11), role: .semibold, sizePt: 12.5, color: ctx.palette.textPrimary, maxWidthPt: inspW - 122, clipPt: inspR, layer: .overlay)
            ctx.drawText("\(cal.name) · \(timeStr)", xPt: Float(inspR.minX + 20), yPt: Float(inspR.minY + 30), role: .monoMedium, sizePt: 10, color: ctx.palette.textSecondary, maxWidthPt: inspW - 122, clipPt: inspR, layer: .overlay)

            let extR = CGRect(x: inspR.maxX - 88, y: inspR.midY - 13, width: 52, height: 26)
            drawRecipeButton(ctx: ctx, id: "lab13_insp_extend", rect: extR, label: "+30m", style: .subtle, isHovered: hoveredID == "lab13_insp_extend", fontSizePt: 10.5, radiusPt: 13, layer: .overlay, zOrder: 90)
            let clsR = CGRect(x: inspR.maxX - 32, y: inspR.midY - 11, width: 22, height: 22)
            drawRecipeButton(ctx: ctx, id: "lab13_insp_close", rect: clsR, label: "", symbol: "xmark", style: .subtle, isHovered: hoveredID == "lab13_insp_close", accessibilityLabel: "Close Event Inspector", fontSizePt: 10, radiusPt: 11, layer: .overlay, zOrder: 90)
        }

        // MARK: 9. Crisp Vertical & Horizontal Scrollbars (scrub all 24h & all 365 days!)
        drawRecipeScrollbar(
            ctx: ctx,
            id: "sb_lab13_y",
            trackRect: CGRect(x: cardR.maxX - sbThick + 1, y: gridViewport.minY + 4, width: sbThick - 3, height: max(24, gridViewport.height - 8)),
            contentExtent: Float(totalH),
            viewportExtent: Float(gridViewport.height),
            scrollOffset: scrollY.offset,
            isHorizontal: false,
            isHovered: hoveredID == "sb_lab13_y",
            layer: .glassChrome
        )
        drawRecipeScrollbar(
            ctx: ctx,
            id: "sb_lab13_x",
            trackRect: CGRect(x: gridViewport.minX + 4, y: cardR.maxY - sbThick + 1, width: max(24, gridViewport.width - 8), height: sbThick - 3),
            contentExtent: Float(totalW),
            viewportExtent: Float(gridViewport.width),
            scrollOffset: scrollX.offset,
            isHorizontal: true,
            isHovered: hoveredID == "sb_lab13_x",
            layer: .glassChrome
        )
    }

    private func cachedRangeString(startMin: Int, endMin: Int, isCont: Bool, contNext: Bool, isFullDay: Bool) -> String {
        if isFullDay { return "All Day" }
        let key = (startMin << 13) | (endMin << 2) | (isCont ? 1 : 0) | (contNext ? 2 : 0)
        if let s = rangeStringCache[key] { return s }
        let res: String
        if isCont {
            res = "..\(Self.timeStrings[endMin])"
        } else if contNext {
            res = "\(Self.timeStrings[startMin])+1d"
        } else {
            res = "\(Self.timeStrings[startMin])-\(Self.timeStrings[endMin])"
        }
        if rangeStringCache.count < 2048 {
            rangeStringCache[key] = res
        }
        return res
    }

    private func drawEventCard(
        ctx: RenderContext,
        seg: PlacedSegment,
        ev: CalendarEvent,
        rect er: CGRect,
        clip: CGRect,
        isSelected: Bool,
        isHovered: Bool,
        isDragging: Bool,
        isLight: Bool,
        cardOpacity: Float,
        registerHit: Bool
    ) {
        let cal = Self.calendars[seg.calendarIndex]
        let col = isLight ? cal.colorLight : cal.colorDark
        let targetLayer: RenderLayer = isDragging ? .cardOverlays : .cards
        let radius: Float = er.width >= 26 ? 5.0 : 3.0

        let fillAlpha: Float = (isSelected ? (isLight ? 0.28 : 0.36) : (isHovered ? (isLight ? 0.22 : 0.28) : (isLight ? 0.14 : 0.19))) * cardOpacity
        let bordAlpha: Float = (isSelected ? 0.95 : (isHovered ? 0.65 : 0.36)) * cardOpacity
        let fillCol = SIMD4<Float>(col.x, col.y, col.z, fillAlpha)
        let bordCol = SIMD4<Float>(col.x, col.y, col.z, bordAlpha)

        ctx.addRect(er, radiusPt: radius, fill: fillCol, border: bordCol, borderWidthPt: isSelected ? 1.5 : 0.75, clipPt: clip, layer: targetLayer)

        // Crisp unrounded left colored accent stripe (hits GPU fast path!)
        let barW: CGFloat = er.width >= 22 ? 3.0 : 2.0
        ctx.addRect(
            CGRect(x: er.minX + 1.5, y: er.minY + 2.5, width: barW, height: max(4.0, er.height - 5.0)),
            radiusPt: 0,
            fill: SIMD4(col.x, col.y, col.z, cardOpacity),
            clipPt: clip,
            layer: targetLayer
        )

        let cardClip = er.insetBy(dx: 1, dy: 1).intersection(clip)
        if !cardClip.isNull && er.width >= 24 && cardClip.height >= 13 {
            // Sticky top title for tall multi-hour / full-day blocks scrolled partway above the viewport!
            let stickyMinY: CGFloat
            if er.minY < clip.minY && er.height >= 44 {
                stickyMinY = min(er.maxY - 28.0, clip.minY + 3.0)
            } else {
                stickyMinY = er.minY + 3.0
            }

            let textCol = isLight
                ? SIMD4<Float>(col.x * 0.36, col.y * 0.36, col.z * 0.36, 0.98 * cardOpacity)
                : SIMD4<Float>(min(1, col.x * 0.28 + 0.74), min(1, col.y * 0.28 + 0.74), min(1, col.z * 0.28 + 0.74), 0.98 * cardOpacity)
            var tx = er.minX + barW + 4.5
            let maxTextW = er.maxX - tx - 3.0

            if er.width >= 64 && cardClip.height >= 20 {
                let sym = seg.isContinuation ? "moon.fill" : cal.symbol
                ctx.drawSymbol(sym, centerXPt: Float(tx + 4.5), centerYPt: Float(stickyMinY + 6.5), pointSize: 8.5, role: .semibold, color: SIMD4(col.x, col.y, col.z, cardOpacity), clipPt: cardClip, layer: targetLayer)
                tx += 12.5
            }

            let titleW = max(0, er.maxX - tx - 3.0)
            if titleW >= 14 {
                let titleSz: CGFloat = er.width >= 52 ? 10.5 : 9.0
                ctx.drawText(ev.title, xPt: Float(tx), yPt: Float(stickyMinY), role: .semibold, sizePt: titleSz, color: textCol, maxWidthPt: titleW, clipPt: cardClip, layer: targetLayer)
            }

            if (er.maxY - stickyMinY) >= 26 && maxTextW >= 32 {
                let subTxt = cachedRangeString(
                    startMin: seg.startMinute,
                    endMin: seg.endMinute,
                    isCont: seg.isContinuation,
                    contNext: seg.continuesNextDay,
                    isFullDay: ev.durationMinutes >= 1440
                )
                ctx.drawText(subTxt, xPt: Float(er.minX + barW + 4.5), yPt: Float(stickyMinY + 13.5), role: .monoMedium, sizePt: 9.0, color: SIMD4(textCol.x, textCol.y, textCol.z, 0.74 * cardOpacity), maxWidthPt: maxTextW, clipPt: cardClip, layer: targetLayer)
            }
        }

        if registerHit {
            ctx.registerHit(HitRegion(
                id: "lab13_ev_\(seg.eventID)",
                rectPt: er,
                clipRectPt: clip,
                zOrder: isDragging ? 85 : 22,
                role: .button,
                label: "\(ev.title), \(cal.name), \(Self.timeStrings[seg.startMinute])",
                groupID: "lab13_events",
                isSelected: isSelected
            ))
        }
    }

    private static func formatInt(_ n: Int) -> String {
        if n >= 1000 {
            return String(format: "%d,%03d", n / 1000, n % 1000)
        }
        return "\(n)"
    }

    // MARK: - Mobile 6-Era Touch-Native Scene Builder (iOS Portrait & Landscape)

    public typealias MobileButtonDrawer = (
        _ ctx: RenderContext,
        _ id: String,
        _ rect: CGRect,
        _ label: String,
        _ symbol: String?,
        _ isActive: Bool,
        _ isHovered: Bool,
        _ fontSizePt: CGFloat,
        _ radiusPt: Float,
        _ clipPt: CGRect?,
        _ layer: RenderLayer,
        _ zOrder: Int
    ) -> Void

    /// Generic visual theme for compact mobile rendering (defaults to modern Liquid Glass Light/Dark).
    public struct MobileTheme: Sendable {
        public var cardIsLight: Bool
        public var isMonochrome: Bool
        public var useContinuousCorners: Bool
        public var useGlassInspector: Bool
        public var hardShadow: Bool
        public var whiteBevelShadow: Bool
        public var softShadow: Bool
        public var cardBg: SIMD4<Float>
        public var headerBg: SIMD4<Float>
        public var headerBotBg: SIMD4<Float>?
        public var cardBorder: SIMD4<Float>
        public var cardRadius: Float
        public var cardBorderW: Float

        public init(
            cardIsLight: Bool,
            isMonochrome: Bool = false,
            useContinuousCorners: Bool = true,
            useGlassInspector: Bool = true,
            hardShadow: Bool = false,
            whiteBevelShadow: Bool = false,
            softShadow: Bool = true,
            cardBg: SIMD4<Float>,
            headerBg: SIMD4<Float>,
            headerBotBg: SIMD4<Float>? = nil,
            cardBorder: SIMD4<Float>,
            cardRadius: Float = 14,
            cardBorderW: Float = 0.75
        ) {
            self.cardIsLight = cardIsLight
            self.isMonochrome = isMonochrome
            self.useContinuousCorners = useContinuousCorners
            self.useGlassInspector = useGlassInspector
            self.hardShadow = hardShadow
            self.whiteBevelShadow = whiteBevelShadow
            self.softShadow = softShadow
            self.cardBg = cardBg
            self.headerBg = headerBg
            self.headerBotBg = headerBotBg
            self.cardBorder = cardBorder
            self.cardRadius = cardRadius
            self.cardBorderW = cardBorderW
        }

        public static func modern(isLightMode: Bool) -> MobileTheme {
            MobileTheme(
                cardIsLight: isLightMode,
                cardBg: isLightMode ? SIMD4(0.990, 0.992, 0.996, 1.0) : SIMD4(0.088, 0.094, 0.110, 1.0),
                headerBg: isLightMode ? SIMD4(0.955, 0.960, 0.972, 1.0) : SIMD4(0.118, 0.125, 0.146, 1.0),
                headerBotBg: nil,
                cardBorder: isLightMode ? SIMD4(0, 0, 0, 0.10) : SIMD4(1, 1, 1, 0.11),
                cardRadius: 14,
                cardBorderW: 0.75
            )
        }
    }

    public func buildMobileScene(
        ctx: RenderContext,
        gridCardRect cardR: CGRect,
        theme: MobileTheme? = nil,
        pressedID: String?,
        drawButton: MobileButtonDrawer? = nil
    ) {
        ensureDataLoaded()

        let th = theme ?? .modern(isLightMode: ctx.isLightMode)
        let isMono = th.isMonochrome
        let cardIsLight = th.cardIsLight
        let cardBg = th.cardBg
        let headerBg = th.headerBg
        let headerBotBg = th.headerBotBg
        let cardBorder = th.cardBorder
        let cardRadius = th.cardRadius
        let cardBorderW = th.cardBorderW

        let primaryInk: SIMD4<Float> = isMono
            ? SIMD4(0, 0, 0, 1)
            : (cardIsLight ? SIMD4(0.06, 0.07, 0.10, 0.98) : SIMD4(0.95, 0.96, 0.99, 0.98))
        let secondaryInk: SIMD4<Float> = isMono
            ? SIMD4(0, 0, 0, 0.88)
            : (cardIsLight ? SIMD4(0.26, 0.29, 0.36, 0.96) : SIMD4(0.76, 0.80, 0.88, 0.96))
        let mutedInk: SIMD4<Float> = isMono
            ? SIMD4(0, 0, 0, 0.84)
            : (cardIsLight ? SIMD4(0.30, 0.33, 0.40, 0.96) : SIMD4(0.74, 0.78, 0.85, 0.96))
        let accentCol: SIMD4<Float> = isMono
            ? SIMD4(0, 0, 0, 1)
            : (cardIsLight ? SIMD4(0.0, 0.36, 0.82, 1.0) : SIMD4(0.32, 0.72, 1.0, 1.0))

        let gridLine: SIMD4<Float> = isMono
            ? SIMD4(0, 0, 0, 0.22)
            : (cardIsLight ? SIMD4(0, 0, 0, 0.08) : SIMD4(1, 1, 1, 0.08))
        let halfLine: SIMD4<Float> = isMono
            ? SIMD4(0, 0, 0, 0.10)
            : (cardIsLight ? SIMD4(0, 0, 0, 0.038) : SIMD4(1, 1, 1, 0.036))
        let dayDiv: SIMD4<Float> = isMono
            ? SIMD4(0, 0, 0, 0.55)
            : (cardIsLight ? SIMD4(0, 0, 0, 0.11) : SIMD4(1, 1, 1, 0.10))

        // Card Container
        if th.hardShadow {
            ctx.addRect(cardR.offsetBy(dx: 2, dy: 2), radiusPt: 0, fill: SIMD4(0, 0, 0, 0.88), layer: .cards, bypassStyleTransform: true)
        } else if th.whiteBevelShadow {
            ctx.addRect(cardR.offsetBy(dx: 0, dy: 1.0), radiusPt: cardRadius, fill: SIMD4(1, 1, 1, 0.65), layer: .cards, bypassStyleTransform: true)
        } else if th.softShadow {
            ctx.addSoftShadow(cardR, radiusPt: cardRadius, sigmaPt: 14, offsetYPt: 5, color: SIMD4(0, 0, 0, cardIsLight ? 0.09 : 0.34), occluderOpaque: true, layer: .cards)
        }
        ctx.addRect(cardR, radiusPt: cardRadius, fill: cardBg, border: cardBorder, borderWidthPt: cardBorderW, continuous: th.useContinuousCorners, layer: .cards, bypassStyleTransform: true)

        let gutterW: CGFloat = 46
        let headerH: CGFloat = min(46, max(28, cardR.height * 0.35))
        let gridViewport = CGRect(
            x: cardR.minX + gutterW,
            y: cardR.minY + headerH,
            width: max(40, cardR.width - gutterW - 2),
            height: max(20, cardR.height - headerH - 2)
        )
        lastTimeGutterW = gutterW
        lastHeaderH = headerH

        let visDays = currentVisibleDays
        let prevVpW = lastGridViewport.width
        let dayW = gridViewport.width / CGFloat(visDays)
        let hourH = CGFloat(hourHeightSpring.position)
        let totalW = CGFloat(Self.totalDays) * dayW
        let totalH = 24.0 * hourH

        if hasInitializedScroll && prevVpW > 40 && abs(prevVpW - gridViewport.width) > 0.5 {
            let oldDayW = prevVpW / CGFloat(visDays)
            let centerDay = (CGFloat(scrollX.offset) + prevVpW * 0.5) / max(1.0, oldDayW)
            scrollX.updateExtents(content: Float(totalW), viewport: Float(gridViewport.width))
            scrollX.snapTo(max(0, min(scrollX.maxOffset, Float(centerDay * dayW - gridViewport.width * 0.5))))
        } else {
            scrollX.updateExtents(content: Float(totalW), viewport: Float(gridViewport.width))
        }
        scrollY.updateExtents(content: Float(totalH), viewport: Float(gridViewport.height))
        lastGridViewport = gridViewport
        lastDayWidthPt = dayW
        lastHourHeightPt = hourH

        if !hasInitializedScroll {
            hasInitializedScroll = true
            let initX = max(0, min(scrollX.maxOffset, Float(Self.todayDayIndex) * Float(dayW)))
            let initY = max(0, min(scrollY.maxOffset, 7.65 * Float(hourH)))
            scrollX.snapTo(initX)
            scrollY.snapTo(initY)
        }

        let offX = CGFloat(scrollX.offset)
        let offY = CGFloat(scrollY.offset)
        let safeDayW = max(1.0, dayW)
        let safeHourH = max(1.0, hourH)
        let firstDay = max(0, min(Self.totalDays - 1, Int(floor(offX / safeDayW))))
        let lastDay = max(firstDay, min(Self.totalDays - 1, Int(floor((offX + gridViewport.width - 0.01) / safeDayW))))
        lastVisibleDayRange = firstDay...lastDay
        let firstHour = max(0, min(23, Int(floor(offY / safeHourH))))
        let lastHour = max(firstHour, min(24, Int(ceil((offY + gridViewport.height) / safeHourH))))

        // Sticky Top Header & Left Gutter Divider
        let innerClip = cardR.insetBy(dx: 1, dy: 1)
        let headerBarR = CGRect(x: cardR.minX + 1, y: cardR.minY + 1, width: cardR.width - 2, height: headerH - 1)
        ctx.addRect(headerBarR, radiusPt: 0, fill: headerBg, fillBottom: headerBotBg, clipPt: innerClip, layer: .cards, bypassStyleTransform: true)
        ctx.addRect(CGRect(x: cardR.minX, y: cardR.minY + headerH - 1, width: cardR.width, height: isMono ? 1.25 : 1.0), fill: isMono ? SIMD4(0, 0, 0, 1) : dayDiv, layer: .cards, bypassStyleTransform: true)
        ctx.addRect(CGRect(x: cardR.minX + gutterW - 1, y: cardR.minY, width: isMono ? 1.25 : 1.0, height: cardR.height), fill: isMono ? SIMD4(0, 0, 0, 1) : dayDiv, layer: .cards, bypassStyleTransform: true)

        let leadMeta = Self.dayHeaders[firstDay]
        let isCompactHead = headerH < 40
        ctx.drawText(leadMeta.monthShort, xPt: Float(cardR.minX + 7), yPt: Float(cardR.minY + (isCompactHead ? 3.5 : 9)), role: .bold, sizePt: isCompactHead ? 10.0 : 11.5, color: primaryInk, clipPt: headerBarR, layer: .cards)
        ctx.drawText("2026", xPt: Float(cardR.minX + 7), yPt: Float(cardR.minY + (isCompactHead ? 16.0 : 25)), role: .monoMedium, sizePt: isCompactHead ? 8.5 : 9.5, color: mutedInk, clipPt: headerBarR, layer: .cards)

        let headerClip = CGRect(x: gridViewport.minX, y: cardR.minY, width: gridViewport.width, height: headerH)
        let weekendBg = isMono
            ? SIMD4<Float>(0, 0, 0, 0.04)
            : (cardIsLight ? SIMD4<Float>(0, 0, 0, 0.024) : SIMD4<Float>(1, 1, 1, 0.020))
        let todayColBg = isMono
            ? SIMD4<Float>(0, 0, 0, 0.03)
            : SIMD4<Float>(accentCol.x, accentCol.y, accentCol.z, cardIsLight ? 0.045 : 0.060)
        let topLblSz: CGFloat = isCompactHead ? 8.5 : 9.5
        let topLblY: CGFloat = cardR.minY + (isCompactHead ? 2.5 : 6.0)
        let pillSz: CGFloat = isCompactHead ? max(14, min(17, headerH - 14)) : (dayW < 54 ? 20 : 22)
        let pillY: CGFloat = isCompactHead ? (cardR.minY + headerH - pillSz - 2.0) : (cardR.minY + 20.0)
        let dayNumSz: CGFloat = isCompactHead ? 10.5 : (dayW < 56 ? 11.5 : 13.5)
        let dayNumY = Float(isCompactHead ? (pillY + (pillSz - dayNumSz) * 0.5 - 1.0) : (cardR.minY + (dayW < 56 ? 24.5 : 23.5)))

        for day in firstDay...lastDay {
            let x = gridViewport.minX + CGFloat(day) * dayW - offX
            let colR = CGRect(x: x, y: gridViewport.minY, width: dayW, height: gridViewport.height)
            let isToday = (day == Self.todayDayIndex)
            let meta = Self.dayHeaders[day]

            if isToday {
                ctx.addRect(colR, fill: todayColBg, clipPt: gridViewport, layer: .cards, bypassStyleTransform: true)
            } else if meta.isWeekend {
                ctx.addRect(colR, fill: weekendBg, clipPt: gridViewport, layer: .cards, bypassStyleTransform: true)
            }
            ctx.addRect(CGRect(x: round(x), y: cardR.minY + 4, width: 1, height: cardR.height - 6), fill: dayDiv, clipPt: CGRect(x: gridViewport.minX, y: cardR.minY, width: gridViewport.width, height: cardR.height), layer: .cards, bypassStyleTransform: true)

            let topLbl = dayW < 54 ? String(meta.weekday.prefix(1)) : ((meta.domInt == 1 || day == firstDay) && dayW >= 78 ? meta.weekdayMonth : meta.weekday)
            let topW = Float(ctx.atlas.measureWidth(text: topLbl, role: .semibold, sizePt: topLblSz))
            let midX = Float(x + dayW * 0.5)
            ctx.drawText(topLbl, xPt: midX - topW * 0.5, yPt: Float(topLblY), role: .semibold, sizePt: topLblSz, color: isToday ? accentCol : mutedInk, clipPt: headerClip, layer: .cards)

            let numW = Float(ctx.atlas.measureWidth(text: meta.domStr, role: .bold, sizePt: dayNumSz))
            if isToday {
                let todayPillFill = isMono ? SIMD4<Float>(0, 0, 0, 1) : SIMD4<Float>(0.0, 0.35, 0.80, 1.0)
                ctx.addRect(CGRect(x: x + dayW * 0.5 - pillSz * 0.5, y: pillY, width: pillSz, height: pillSz), radiusPt: isMono ? 0 : Float(pillSz * 0.5), fill: todayPillFill, clipPt: headerClip, layer: .cards, bypassStyleTransform: true)
                ctx.drawText(meta.domStr, xPt: midX - numW * 0.5, yPt: dayNumY, role: .bold, sizePt: dayNumSz, color: SIMD4(1, 1, 1, 1), clipPt: headerClip, layer: .cards)
            } else {
                ctx.drawText(meta.domStr, xPt: midX - numW * 0.5, yPt: dayNumY, role: .bold, sizePt: dayNumSz, color: meta.isWeekend ? secondaryInk : primaryInk, clipPt: headerClip, layer: .cards)
            }
            if visDays > 1.5 {
                let dayHeadR = CGRect(x: x, y: cardR.minY, width: dayW, height: headerH).intersection(headerClip)
                if !dayHeadR.isNull && dayHeadR.width >= 16 {
                    ctx.registerHit(HitRegion(id: "lab13_day_focus_\(day)", rectPt: dayHeadR, clipRectPt: headerClip, zOrder: 40, role: .button, label: "Focus \(meta.weekday) \(meta.monthShort) \(meta.domStr)"))
                }
            }
        }

        // Hour & Half-Hour Gridlines + Left Time Gutter
        let gutterClip = CGRect(x: cardR.minX, y: gridViewport.minY, width: gutterW - 1, height: gridViewport.height)
        for h in firstHour...lastHour {
            let y = gridViewport.minY + CGFloat(h) * hourH - offY
            if h < 24 {
                ctx.addRect(CGRect(x: gridViewport.minX, y: round(y), width: gridViewport.width, height: 1), fill: gridLine, clipPt: gridViewport, layer: .cards, bypassStyleTransform: true)
                if hourH >= 48 {
                    ctx.addRect(CGRect(x: gridViewport.minX, y: round(y + hourH * 0.5), width: gridViewport.width, height: 1), fill: halfLine, clipPt: gridViewport, layer: .cards, bypassStyleTransform: true)
                }
            }
            if h > 0 && h < 24 {
                let lblY = y - 5.5
                if lblY >= gridViewport.minY + 1.5 && lblY + 11.0 <= gridViewport.maxY - 1.5 {
                    let lbl = Self.hourLabels[h]
                    let lw = Float(ctx.atlas.measureWidth(text: lbl, role: .monoMedium, sizePt: 9.0))
                    ctx.drawText(lbl, xPt: Float(cardR.minX + gutterW - 6) - lw, yPt: Float(lblY), role: .monoMedium, sizePt: 9.0, color: mutedInk, clipPt: gutterClip, layer: .cards)
                }
            }
        }

        // Draw current-time hairline strictly BENEATH event cards & text so event glyphs never lose contrast!
        let nowY = gridViewport.minY + CGFloat(Self.nowMinuteOfDay) / 60.0 * hourH - offY
        let nowCol = isMono ? SIMD4<Float>(0, 0, 0, 1) : SIMD4<Float>(0.78, 0.12, 0.12, 1.0)
        if nowY >= gridViewport.minY - 8 && nowY <= gridViewport.maxY + 8 {
            ctx.addRect(CGRect(x: gridViewport.minX, y: round(nowY), width: gridViewport.width, height: 1.5), fill: SIMD4(nowCol.x, nowCol.y, nowCol.z, isMono ? 0.85 : 0.72), clipPt: gridViewport, layer: .cards, bypassStyleTransform: true)
        }

        // Direct GPU Instanced Event Cards (36,500 Events · 0 MB Cache)
        lastRenderedSegments.removeAll(keepingCapacity: true)
        var visTotal = 0
        var renderedCards = 0
        let visMinStart = max(0, Int(floor(offY / hourH * 60.0)) - 10)
        let visMinEnd = min(1440, Int(ceil((offY + gridViewport.height) / hourH * 60.0)) + 10)
        let padT = max(0.0, min(1.0, (dayW - 56.0) / 60.0))
        let innerPadX: CGFloat = 1.25 + 1.25 * padT
        let laneGap: CGFloat = 1.0 + 1.0 * padT
        let emitPerCardHitRegions = !isAnimating && !isStressTestRunning
        let hasLaneSprings = !laneSprings.isEmpty

        for day in firstDay...lastDay {
            let colMinX = gridViewport.minX + CGFloat(day) * dayW - offX + innerPadX
            let usableW = max(8.0, dayW - innerPadX * 2)

            if let exiting = exitingByDay[day] {
                for exItem in exiting {
                    let seg = exItem.seg
                    if seg.startMinute > visMinEnd || seg.endMinute < visMinStart { continue }
                    let vis = max(0, min(1, calendarAlphaSprings[seg.calendarIndex].position))
                    guard vis > 0.01 else { continue }
                    let ev = events[seg.eventID]
                    let ex = colMinX + CGFloat(exItem.normX) * usableW
                    let exAllocW = max(1.0, CGFloat(exItem.normW) * usableW)
                    let exGap = min(laneGap, max(0, exAllocW - 1.5))
                    let ew = max(1.25, exAllocW - exGap)
                    let ey = gridViewport.minY + CGFloat(seg.startMinute) / 60.0 * hourH - offY
                    let eh = max(15.0, CGFloat(seg.endMinute - seg.startMinute) / 60.0 * hourH - 2.0)
                    let rawR = CGRect(x: ex, y: ey, width: ew, height: eh)
                    let sc = CGFloat(0.88 + 0.12 * vis)
                    let er = CGRect(x: rawR.midX - rawR.width * sc * 0.5, y: rawR.midY - rawR.height * sc * 0.5, width: rawR.width * sc, height: rawR.height * sc)
                    if er.maxY < gridViewport.minY || er.minY > gridViewport.maxY || er.maxX < gridViewport.minX || er.minX > gridViewport.maxX { continue }
                    drawMobileEventCard(ctx: ctx, seg: seg, ev: ev, rect: er, clip: gridViewport, isSelected: false, isMonochrome: isMono, cardIsLight: cardIsLight, cardOpacity: vis, registerHit: false)
                }
            }

            let segs = layoutSegments(forDay: day)
            visTotal += segs.count

            for seg in segs {
                if seg.startMinute > visMinEnd { break }
                if seg.endMinute < visMinStart { continue }
                let ev = events[seg.eventID]
                let vis = max(0, min(1, calendarAlphaSprings[seg.calendarIndex].position))
                guard vis > 0.01 else { continue }

                var normX = seg.normX
                var normW = seg.normW
                if hasLaneSprings, let sp = laneSprings[Self.segKey(day: day, eventID: seg.eventID)] {
                    normX = sp.x.position
                    normW = sp.w.position
                }

                let isRightEdge = (seg.laneIndex + seg.laneSpan >= seg.laneCount)
                let ex = colMinX + CGFloat(normX) * usableW
                let allocatedW = max(1.0, CGFloat(normW) * usableW)
                let effGap = isRightEdge ? 0 : min(laneGap, max(0, allocatedW - 1.5))
                let ew = max(1.25, allocatedW - effGap)
                let ey = gridViewport.minY + CGFloat(seg.startMinute) / 60.0 * hourH - offY
                let eh = max(15.0, CGFloat(seg.endMinute - seg.startMinute) / 60.0 * hourH - 2.0)
                var er = CGRect(x: ex, y: ey, width: ew, height: eh)

                if vis < 0.995 {
                    let sc = CGFloat(0.88 + 0.12 * vis)
                    er = CGRect(x: er.midX - er.width * sc * 0.5, y: er.midY - er.height * sc * 0.5, width: er.width * sc, height: er.height * sc)
                }

                if er.maxY < gridViewport.minY || er.minY > gridViewport.maxY || er.maxX < gridViewport.minX || er.minX > gridViewport.maxX { continue }

                lastRenderedSegments.append((seg, er))
                renderedCards += 1
                drawMobileEventCard(ctx: ctx, seg: seg, ev: ev, rect: er, clip: gridViewport, isSelected: selectedEventID == seg.eventID, isMonochrome: isMono, cardIsLight: cardIsLight, cardOpacity: vis, registerHit: emitPerCardHitRegions)
            }
        }
        lastVisibleEventCount = visTotal
        lastRenderedCardCount = renderedCards

        if !emitPerCardHitRegions {
            ctx.registerHit(HitRegion(id: "lab13_grid_surface", rectPt: gridViewport, zOrder: 18, role: .scrollArea, label: "36,500-Event Calendar Timeline"))
        }

        // Live Current-Time Gutter Badge & Today Column Edge Dot (hairline already drawn beneath events!)
        if nowY >= gridViewport.minY - 8 && nowY <= gridViewport.maxY + 8 {
            if Self.todayDayIndex >= firstDay && Self.todayDayIndex <= lastDay {
                let todayX = gridViewport.minX + CGFloat(Self.todayDayIndex) * dayW - offX
                ctx.addRect(CGRect(x: todayX - 3.5, y: round(nowY) - 3.5, width: 7, height: 7), radiusPt: isMono ? 0 : 3.5, fill: nowCol, clipPt: gridViewport, layer: .cardOverlays, bypassStyleTransform: true)
            }
            let nowPill = CGRect(x: cardR.minX + 3, y: round(nowY) - 8, width: gutterW - 7, height: 16)
            ctx.addRect(nowPill, radiusPt: isMono ? 0 : 8, fill: nowCol, clipPt: gutterClip, layer: .cardOverlays, bypassStyleTransform: true)
            let nowTxt = "10:38"
            let nw = Float(ctx.atlas.measureWidth(text: nowTxt, role: .monoMedium, sizePt: 8.5))
            ctx.drawText(nowTxt, xPt: Float(nowPill.midX) - nw * 0.5, yPt: Float(nowPill.midY - 5.0), role: .monoMedium, sizePt: 8.5, color: SIMD4(1, 1, 1, 1), clipPt: gutterClip, layer: .cardOverlays)
        }

        // Subtle Overlay Scroll Indicators (Vertical & Horizontal)
        let sbCol = isMono ? SIMD4<Float>(0, 0, 0, 0.65) : (cardIsLight ? SIMD4<Float>(0, 0, 0, 0.25) : SIMD4<Float>(1, 1, 1, 0.28))
        if scrollY.maxOffset > 1 {
            let trackH = max(24, gridViewport.height - 12)
            let thumbH = max(22, trackH * min(1, gridViewport.height / max(1, totalH)))
            let frac = CGFloat(max(0, min(1, scrollY.offset / max(1, scrollY.maxOffset))))
            ctx.addRect(CGRect(x: cardR.maxX - 4.5, y: gridViewport.minY + 6 + (trackH - thumbH) * frac, width: 2.5, height: thumbH), radiusPt: isMono ? 0 : 1.25, fill: sbCol, clipPt: gridViewport, layer: .cardOverlays, bypassStyleTransform: true)
        }
        if scrollX.maxOffset > 1 {
            let trackW = max(24, gridViewport.width - 12)
            let thumbW = max(22, trackW * min(1, gridViewport.width / max(1, totalW)))
            let frac = CGFloat(max(0, min(1, scrollX.offset / max(1, scrollX.maxOffset))))
            ctx.addRect(CGRect(x: gridViewport.minX + 6 + (trackW - thumbW) * frac, y: cardR.maxY - 4.5, width: thumbW, height: 2.5), radiusPt: isMono ? 0 : 1.25, fill: sbCol, clipPt: gridViewport, layer: .cardOverlays, bypassStyleTransform: true)
        }

        // Floating Event Inspector Pill (strictly inside gridViewport)
        lastInspectorRectPt = .zero
        if let eid = selectedEventID, eid >= 0 && eid < events.count, gridViewport.height >= 48 {
            let ev = events[eid]
            let cal = Self.calendars[ev.calendarIndex]
            let col = isMono ? SIMD4<Float>(0, 0, 0, 1) : (cardIsLight ? cal.colorLight : cal.colorDark)
            let inspW: CGFloat = min(336, max(120, gridViewport.width - 12))
            let inspH: CGFloat = min(58, max(38, gridViewport.height - 8))
            let inspY = max(gridViewport.minY + 4, gridViewport.maxY - inspH - 8)
            let inspR = CGRect(x: gridViewport.midX - inspW * 0.5, y: inspY, width: inspW, height: inspH)
            lastInspectorRectPt = inspR
            // Register full-surface consuming hit blocker above events (z=22) and below action buttons (z=90)!
            ctx.registerHit(HitRegion(id: "lab13_insp_bg", rectPt: inspR, zOrder: 85, role: .group, label: "Selected event: \(ev.title)", isInteractive: true))
            if isMono {
                ctx.addRect(inspR.offsetBy(dx: 2, dy: 2), radiusPt: 0, fill: SIMD4(0, 0, 0, 0.9), layer: .overlay, bypassStyleTransform: true)
                ctx.addRect(inspR, radiusPt: 0, fill: SIMD4(1, 1, 1, 1), border: SIMD4(0, 0, 0, 1), borderWidthPt: 1.5, layer: .overlay, bypassStyleTransform: true)
            } else if th.useGlassInspector {
                ctx.addSoftShadow(inspR, radiusPt: 14, sigmaPt: 12, offsetYPt: 4, color: SIMD4(0, 0, 0, cardIsLight ? 0.16 : 0.44), layer: .overlay)
                ctx.addLiquidGlass(inspR, radiusPt: 14, layer: .overlay)
                let scrim = cardIsLight ? SIMD4<Float>(0.98, 0.985, 0.995, 0.88) : SIMD4<Float>(0.08, 0.09, 0.115, 0.90)
                ctx.addRect(inspR.insetBy(dx: 1, dy: 1), radiusPt: 13, fill: scrim, continuous: true, layer: .overlay, bypassStyleTransform: true)
            } else {
                ctx.addSoftShadow(inspR, radiusPt: 10, sigmaPt: 10, offsetYPt: 4, color: SIMD4(0, 0, 0, cardIsLight ? 0.16 : 0.42), layer: .overlay)
                ctx.addRect(inspR, radiusPt: 10, fill: cardBg, border: cardBorder, borderWidthPt: max(1.0, cardBorderW), layer: .overlay, bypassStyleTransform: true)
            }
            ctx.addRect(CGRect(x: inspR.minX + 9, y: inspR.minY + 11, width: 3.5, height: inspH - 22), radiusPt: isMono ? 0 : 1.75, fill: col, layer: .overlay, bypassStyleTransform: true)

            let meta = Self.dayHeaders[ev.dayIndex]
            let endMinMod = (ev.startMinute + ev.durationMinutes) % 1440
            let timeStr = ev.durationMinutes >= 1440
                ? "\(meta.monthShort) \(meta.domStr) · All Day"
                : "\(meta.monthShort) \(meta.domStr) · \(Self.timeStrings[ev.startMinute])-\(Self.timeStrings[endMinMod])\(ev.isOvernight ? " (+1d)" : "")"
            ctx.drawText(ev.title, xPt: Float(inspR.minX + 18), yPt: Float(inspR.minY + 11), role: .semibold, sizePt: 12.0, color: primaryInk, maxWidthPt: max(60, inspW - 118), clipPt: inspR, layer: .overlay)
            ctx.drawText("\(cal.name) · \(timeStr)", xPt: Float(inspR.minX + 18), yPt: Float(inspR.minY + 31), role: .monoMedium, sizePt: 9.5, color: secondaryInk, maxWidthPt: max(60, inspW - 118), clipPt: inspR, layer: .overlay)

            let extR = CGRect(x: inspR.maxX - 94, y: inspR.midY - 15, width: 52, height: 30)
            let clsR = CGRect(x: inspR.maxX - 36, y: inspR.midY - 15, width: 30, height: 30)
            if let drawButton {
                drawButton(ctx, "lab13_insp_extend", extR, "+30m", nil, false, pressedID == "lab13_insp_extend", 10.5, 15, inspR, .overlay, 90)
                drawButton(ctx, "lab13_insp_close", clsR, "", "xmark", false, pressedID == "lab13_insp_close", 11.0, 15, inspR, .overlay, 90)
            } else {
                drawRecipeButton(ctx: ctx, id: "lab13_insp_extend", rect: extR, label: "+30m", style: .subtle, isHovered: pressedID == "lab13_insp_extend", fontSizePt: 10.5, radiusPt: 15, layer: .overlay, zOrder: 90)
                drawRecipeButton(ctx: ctx, id: "lab13_insp_close", rect: clsR, label: "", symbol: "xmark", style: .subtle, isHovered: pressedID == "lab13_insp_close", accessibilityLabel: "Close Event Inspector", fontSizePt: 11.0, radiusPt: 15, layer: .overlay, zOrder: 90)
            }
        }
    }

    private func drawMobileEventCard(
        ctx: RenderContext,
        seg: PlacedSegment,
        ev: CalendarEvent,
        rect er: CGRect,
        clip: CGRect,
        isSelected: Bool,
        isMonochrome: Bool,
        cardIsLight: Bool,
        cardOpacity: Float,
        registerHit: Bool
    ) {
        let cal = Self.calendars[seg.calendarIndex]
        let col = cardIsLight ? cal.colorLight : cal.colorDark
        let radius: Float = isMonochrome ? 0 : (er.width >= 26 ? 5.0 : 3.0)

        if isMonochrome {
            let fill = isSelected ? SIMD4<Float>(0, 0, 0, cardOpacity) : SIMD4<Float>(1, 1, 1, cardOpacity)
            let bord = SIMD4<Float>(0, 0, 0, cardOpacity)
            ctx.addRect(er, radiusPt: 0, fill: fill, border: bord, borderWidthPt: isSelected ? 1.5 : 1.0, clipPt: clip, layer: .cards, bypassStyleTransform: true)
            let barInset: CGFloat = min(1.0, er.width * 0.15)
            let barW: CGFloat = min(er.width >= 20 ? 3.0 : 2.0, max(0.5, er.width - barInset * 2))
            let stripeClip = er.intersection(clip)
            ctx.addRect(CGRect(x: er.minX + barInset, y: er.minY + 1, width: barW, height: max(3.0, er.height - 2.0)), radiusPt: 0, fill: isSelected ? SIMD4(1, 1, 1, cardOpacity) : SIMD4(0, 0, 0, cardOpacity), clipPt: stripeClip, layer: .cards, bypassStyleTransform: true)

            let cardClip = er.insetBy(dx: 1, dy: 1).intersection(clip)
            if !cardClip.isNull && er.width >= 22 && cardClip.height >= 12 {
                let stickyMinY: CGFloat = (er.minY < clip.minY && er.height >= 40) ? min(er.maxY - 26.0, clip.minY + 3.0) : (er.minY + 2.5)
                let ink = isSelected ? SIMD4<Float>(1, 1, 1, cardOpacity) : SIMD4<Float>(0, 0, 0, cardOpacity)
                let tx = er.minX + barW + 4.0
                let titleW = max(0, er.maxX - tx - 2.5)
                if titleW >= 12 {
                    ctx.drawText(ev.title, xPt: Float(tx), yPt: Float(stickyMinY), role: .semibold, sizePt: er.width >= 48 ? 10.0 : 8.5, color: ink, maxWidthPt: titleW, clipPt: cardClip, layer: .cards)
                }
                if (er.maxY - stickyMinY) >= 24 && titleW >= 28 {
                    let subTxt = cachedRangeString(startMin: seg.startMinute, endMin: seg.endMinute, isCont: seg.isContinuation, contNext: seg.continuesNextDay, isFullDay: ev.durationMinutes >= 1440)
                    ctx.drawText(subTxt, xPt: Float(tx), yPt: Float(stickyMinY + 12.5), role: .monoMedium, sizePt: 8.5, color: ink, maxWidthPt: titleW, clipPt: cardClip, layer: .cards)
                }
            }
        } else {
            let fillAlpha: Float = (isSelected ? (cardIsLight ? 0.28 : 0.38) : (cardIsLight ? 0.15 : 0.21)) * cardOpacity
            let bordAlpha: Float = (isSelected ? 0.95 : 0.42) * cardOpacity
            ctx.addRect(er, radiusPt: radius, fill: SIMD4(col.x, col.y, col.z, fillAlpha), border: SIMD4(col.x, col.y, col.z, bordAlpha), borderWidthPt: isSelected ? 1.5 : 0.75, clipPt: clip, layer: .cards, bypassStyleTransform: true)

            let barInset: CGFloat = min(1.5, er.width * 0.15)
            let barW: CGFloat = min(er.width >= 20 ? 3.0 : 2.0, max(0.5, er.width - barInset * 2))
            let stripeClip = er.intersection(clip)
            ctx.addRect(CGRect(x: er.minX + barInset, y: er.minY + 2.5, width: barW, height: max(4.0, er.height - 5.0)), radiusPt: 0, fill: SIMD4(col.x, col.y, col.z, cardOpacity), clipPt: stripeClip, layer: .cards, bypassStyleTransform: true)

            let cardClip = er.insetBy(dx: 1, dy: 1).intersection(clip)
            if !cardClip.isNull && er.width >= 22 && cardClip.height >= 12 {
                let stickyMinY: CGFloat = (er.minY < clip.minY && er.height >= 40) ? min(er.maxY - 26.0, clip.minY + 3.0) : (er.minY + 2.5)
                let textCol = cardIsLight
                    ? SIMD4<Float>(col.x * 0.34, col.y * 0.34, col.z * 0.34, 0.98 * cardOpacity)
                    : SIMD4<Float>(min(1, col.x * 0.25 + 0.76), min(1, col.y * 0.25 + 0.76), min(1, col.z * 0.25 + 0.76), 0.98 * cardOpacity)
                var tx = er.minX + barW + 4.0
                let maxTextW = er.maxX - tx - 2.5

                if er.width >= 60 && cardClip.height >= 19 {
                    let sym = seg.isContinuation ? "moon.fill" : cal.symbol
                    ctx.drawSymbol(sym, centerXPt: Float(tx + 4.0), centerYPt: Float(stickyMinY + 6.0), pointSize: 8.0, role: .semibold, color: SIMD4(col.x, col.y, col.z, cardOpacity), clipPt: cardClip, layer: .cards)
                    tx += 11.5
                }
                let titleW = max(0, er.maxX - tx - 2.5)
                if titleW >= 12 {
                    ctx.drawText(ev.title, xPt: Float(tx), yPt: Float(stickyMinY), role: .semibold, sizePt: er.width >= 48 ? 10.0 : 8.5, color: textCol, maxWidthPt: titleW, clipPt: cardClip, layer: .cards)
                }
                if (er.maxY - stickyMinY) >= 24 && maxTextW >= 28 {
                    let subTxt = cachedRangeString(startMin: seg.startMinute, endMin: seg.endMinute, isCont: seg.isContinuation, contNext: seg.continuesNextDay, isFullDay: ev.durationMinutes >= 1440)
                    ctx.drawText(subTxt, xPt: Float(er.minX + barW + 4.0), yPt: Float(stickyMinY + 12.5), role: .monoMedium, sizePt: 8.5, color: SIMD4(textCol.x, textCol.y, textCol.z, 0.80 * cardOpacity), maxWidthPt: maxTextW, clipPt: cardClip, layer: .cards)
                }
            }
        }

        if registerHit {
            ctx.registerHit(HitRegion(
                id: "lab13_ev_\(seg.eventID)",
                rectPt: er,
                clipRectPt: clip,
                zOrder: 22,
                role: .button,
                label: "\(ev.title), \(cal.name), \(Self.timeStrings[seg.startMinute])",
                groupID: "lab13_events",
                isSelected: isSelected
            ))
        }
    }

    // MARK: - Self-Contained Standalone UI Helpers (Zero Dependency on UIPrimitives.swift)

    private enum RecipeButtonStyle {
        case primary
        case subtle
        case glass
        case accent
    }

    private func drawRecipeButton(
        ctx: RenderContext,
        id: String,
        rect: CGRect,
        label: String,
        symbol: String? = nil,
        style: RecipeButtonStyle = .subtle,
        isSelected: Bool = false,
        isHovered: Bool = false,
        role: AXRole = .button,
        accessibilityLabel: String? = nil,
        groupID: String? = nil,
        fontSizePt: CGFloat = 12.5,
        radiusPt: Float? = nil,
        clipPt: CGRect? = nil,
        layer: RenderLayer = .baseChrome,
        zOrder: Int = 10
    ) {
        let radius = radiusPt ?? (style == .glass ? Float(rect.height * 0.5) : 8.0)
        let textColor: SIMD4<Float>
        var textVibrancy: GlyphVibrancy = .none
        let textRole: FontRole = (style == .glass) ? .semibold : .medium
        switch style {
        case .primary:
            let effLight = ctx.palette.isLight
            let base = effLight ? SIMD4<Float>(0.09, 0.10, 0.12, 0.96) : SIMD4<Float>(0.96, 0.97, 0.99, 0.96)
            let fill = isHovered ? ColorPalette.shiftOKLabLightness(base, deltaL: effLight ? 0.06 : -0.06) : base
            ctx.addRect(rect, radiusPt: radius, fill: fill, clipPt: clipPt, layer: layer)
            textColor = effLight ? SIMD4<Float>(0.98, 0.98, 0.99, 1) : SIMD4<Float>(0.05, 0.06, 0.08, 1)
        case .accent:
            let fill = isHovered ? ColorPalette.shiftOKLabLightness(ctx.palette.accent, deltaL: 0.05) : ctx.palette.accent
            ctx.addRect(rect, radiusPt: radius, fill: fill, clipPt: clipPt, layer: layer)
            textColor = SIMD4<Float>(1, 1, 1, 0.98)
        case .glass:
            let tint: SIMD4<Float>
            let glassBorder: SIMD4<Float>
            if isSelected {
                tint = SIMD4<Float>(ctx.palette.accent.x, ctx.palette.accent.y, ctx.palette.accent.z, ctx.isLightMode ? 0.24 : 0.30)
                glassBorder = SIMD4<Float>(ctx.palette.accent.x, ctx.palette.accent.y, ctx.palette.accent.z, 0.55)
            } else if ctx.isLightMode {
                tint = isHovered ? SIMD4<Float>(1, 1, 1, 0.20) : SIMD4<Float>(1, 1, 1, 0.08)
                glassBorder = SIMD4<Float>(0.08, 0.10, 0.14, 0.22)
            } else {
                tint = isHovered ? SIMD4<Float>(1, 1, 1, 0.14) : SIMD4<Float>(1, 1, 1, 0.06)
                glassBorder = ctx.palette.glassBorder
            }
            ctx.addLiquidGlass(rect, radiusPt: radius, tint: tint, border: glassBorder, borderWidthPt: 0.75, clipPt: clipPt, layer: layer)
            if isSelected {
                textColor = ctx.isLightMode ? SIMD4<Float>(0, 0, 0, 0.92) : SIMD4<Float>(1, 1, 1, 1)
            } else {
                let vp = GlyphVibrancy.glassPrimary(isLightMode: ctx.isLightMode)
                textColor = vp.color
                textVibrancy = vp.vibrancy
            }
        case .subtle:
            let baseFill: SIMD4<Float> = isSelected
                ? ctx.palette.accentSoft
                : (isHovered ? (ctx.palette.isLight ? SIMD4(0.06, 0.07, 0.10, 0.10) : SIMD4(1, 1, 1, 0.12)) : ctx.palette.surfaceSubtle)
            let border = isSelected ? SIMD4<Float>(ctx.palette.accent.x, ctx.palette.accent.y, ctx.palette.accent.z, 0.55) : ctx.palette.border
            ctx.addRect(rect, radiusPt: radius, fill: baseFill, border: border, borderWidthPt: 0.75, clipPt: clipPt, layer: layer)
            textColor = isSelected ? ctx.palette.accent : ctx.palette.textPrimary
        }

        let iconW: Float = symbol != nil ? Float(fontSizePt + 3) : 0
        let iconGap: Float = (symbol != nil && !label.isEmpty) ? 5.0 : 0
        let maxTextW = CGFloat(max(8, Float(rect.width) - 16 - iconW - iconGap))
        let fitted = label.isEmpty ? "" : ctx.atlas.truncateSingleLine(text: label, role: textRole, sizePt: fontSizePt, maxWidthPt: maxTextW)
        let textW = Float(ctx.atlas.measureWidth(text: fitted, role: textRole, sizePt: fontSizePt))
        let totalW = iconW + iconGap + textW
        let startX = Float(rect.minX) + (Float(rect.width) - totalW) * 0.5
        let midY = Float(rect.midY)

        if let sym = symbol {
            ctx.drawSymbol(sym, centerXPt: startX + iconW * 0.5, centerYPt: midY, pointSize: fontSizePt, role: textRole, color: textColor, clipPt: clipPt, layer: layer, vibrancy: textVibrancy)
        }
        if !fitted.isEmpty {
            ctx.drawText(fitted, xPt: startX + iconW + iconGap, yPt: midY - Float(fontSizePt) * 0.62, role: textRole, sizePt: fontSizePt, color: textColor, clipPt: clipPt, layer: layer, vibrancy: textVibrancy)
        }
        ctx.registerHit(HitRegion(
            id: id,
            rectPt: rect,
            clipRectPt: clipPt,
            zOrder: zOrder,
            role: role,
            label: accessibilityLabel ?? (label.isEmpty ? (symbol ?? id) : label),
            value: isSelected ? "selected" : "",
            groupID: groupID,
            isSelected: isSelected
        ))
    }

    private func drawRecipeScrollbar(
        ctx: RenderContext,
        id: String,
        trackRect: CGRect,
        contentExtent: Float,
        viewportExtent: Float,
        scrollOffset: Float,
        isHorizontal: Bool,
        isHovered: Bool,
        layer: RenderLayer
    ) {
        let maxOff = contentExtent - viewportExtent
        guard maxOff > 1, contentExtent > 1 else { return }
        let ratio = max(0.05, min(1.0, viewportExtent / contentExtent))
        let frac = max(0, min(1, scrollOffset / maxOff))
        let trackFill = ctx.isLightMode
            ? SIMD4<Float>(0.08, 0.10, 0.14, isHovered ? 0.10 : 0.04)
            : SIMD4<Float>(1.0, 1.0, 1.0, isHovered ? 0.10 : 0.04)
        let thumbColor = ctx.isLightMode
            ? SIMD4<Float>(0.10, 0.12, 0.18, isHovered ? 0.54 : 0.36)
            : SIMD4<Float>(1.0, 1.0, 1.0, isHovered ? 0.52 : 0.34)
        let thick: CGFloat = isHovered ? 9.0 : 7.0
        let thumbRect: CGRect
        let visualTrack: CGRect
        let hitRect: CGRect
        if isHorizontal {
            visualTrack = CGRect(x: trackRect.minX, y: trackRect.maxY - thick, width: trackRect.width, height: thick)
            let thumbW = max(34, Float(visualTrack.width) * ratio)
            let travel = max(0, Float(visualTrack.width) - thumbW)
            thumbRect = CGRect(x: visualTrack.minX + CGFloat(travel * frac), y: visualTrack.minY, width: CGFloat(thumbW), height: thick)
            hitRect = CGRect(x: visualTrack.minX - 2, y: visualTrack.maxY - 16, width: visualTrack.width + 4, height: 18)
        } else {
            visualTrack = CGRect(x: trackRect.maxX - thick, y: trackRect.minY, width: thick, height: trackRect.height)
            let thumbH = max(34, Float(visualTrack.height) * ratio)
            let travel = max(0, Float(visualTrack.height) - thumbH)
            thumbRect = CGRect(x: visualTrack.minX, y: visualTrack.minY + CGFloat(travel * frac), width: thick, height: CGFloat(thumbH))
            hitRect = CGRect(x: visualTrack.maxX - 16, y: visualTrack.minY - 2, width: 18, height: visualTrack.height + 4)
        }
        ctx.addRect(visualTrack, radiusPt: Float(thick * 0.5), fill: trackFill, layer: layer)
        ctx.addRect(thumbRect, radiusPt: Float(thick * 0.5), fill: thumbColor, border: SIMD4<Float>(1, 1, 1, isHovered ? 0.25 : 0.10), borderWidthPt: 0.5, layer: layer)
        ctx.registerScrollbar(ScrollbarGeometry(id: id, trackRectPt: visualTrack, thumbRectPt: thumbRect, hitRectPt: hitRect, maxOffset: maxOff, isHorizontal: isHorizontal))
        ctx.registerHit(HitRegion(id: id, rectPt: hitRect, zOrder: 160, role: .button, label: isHorizontal ? "Horizontal Scrollbar" : "Vertical Scrollbar"))
    }
}
