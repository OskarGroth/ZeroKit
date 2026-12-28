import CoreGraphics
import Foundation
import Metal
import simd

/// Live 120 Hz morphed geometry snapshot produced by `ZeroKitMorphGroup`.
/// Compatibility aliases for morph and hero transition types.
public typealias ZeroKitMorphedFrame = MorphedFrame
public typealias ZeroKitMorphGroup = MorphGroup
public typealias ZeroKitHeroTransition = HeroTransition

public struct MorphedFrame: Equatable, Sendable {
    public let rect: CGRect
    public let radiusPt: Float
    public let opacity: Float

    public init(rect: CGRect, radiusPt: Float, opacity: Float) {
        self.rect = rect
        self.radiusPt = radiusPt
        self.opacity = opacity
    }
}

/// First-class 120 Hz shared-element morphing controller.
///
/// Tracks named visual identities (`id: String`) across layout/route transitions with independent
/// critically-damped `Spring1D` channels for `(x, y, width, height, radius, opacity)` — delivering
/// silky 120 Hz card-to-lightbox, tab-pill, and inspector-drawer morphs with zero view-tree identity bugs.
public final class MorphGroup {
    private struct Track {
        var x: Spring1D
        var y: Spring1D
        var w: Spring1D
        var h: Spring1D
        var r: Spring1D
        var a: Spring1D
        var lastTouchedFrame: UInt64
    }

    public var response: Float {
        didSet {
            let clamped = response.isFinite ? max(0.05, min(10.0, response)) : max(0.05, min(10.0, oldValue))
            if response != clamped {
                response = clamped
            }
            if !isBatchRetuning && response != oldValue {
                retuneAllTracks()
            }
        }
    }
    public var dampingFraction: Float {
        didSet {
            let clamped = dampingFraction.isFinite ? max(0.2, min(2.0, dampingFraction)) : max(0.2, min(2.0, oldValue))
            if dampingFraction != clamped {
                dampingFraction = clamped
            }
            if !isBatchRetuning && dampingFraction != oldValue {
                retuneAllTracks()
            }
        }
    }
    private var isBatchRetuning: Bool = false
    private var tracks: [String: Track] = [:]
    private var frameCounter: UInt64 = 0

    public init(response: Float = 0.28, dampingFraction: Float = 0.88) {
        self.response = response.isFinite ? max(0.05, min(10.0, response)) : 0.28
        self.dampingFraction = dampingFraction.isFinite ? max(0.2, min(2.0, dampingFraction)) : 0.88
    }

    /// Atomically retunes `response` and `dampingFraction` on all existing and future tracks
    /// while preserving live position and velocity (ideal for asymmetric open/close springs).
    public func setTiming(response: Float, dampingFraction: Float) {
        let safeR = response.isFinite ? max(0.05, min(10.0, response)) : self.response
        let safeD = dampingFraction.isFinite ? max(0.2, min(2.0, dampingFraction)) : self.dampingFraction
        guard safeR != self.response || safeD != self.dampingFraction else { return }
        isBatchRetuning = true
        self.response = safeR
        self.dampingFraction = safeD
        isBatchRetuning = false
        retuneAllTracks()
    }

    private func retuneAllTracks() {
        for key in Array(tracks.keys) {
            guard var t = tracks[key] else { continue }
            t.x.retune(response: response, dampingFraction: dampingFraction)
            t.y.retune(response: response, dampingFraction: dampingFraction)
            t.w.retune(response: response, dampingFraction: dampingFraction)
            t.h.retune(response: response, dampingFraction: dampingFraction)
            t.r.retune(response: response, dampingFraction: dampingFraction)
            t.a.retune(response: response, dampingFraction: dampingFraction)
            tracks[key] = t
        }
    }

    /// Marks the beginning of a frame so stale unused IDs can be pruned cleanly.
    public func beginFrame() {
        frameCounter &+= 1
    }

    /// Resolves the live morphed geometry for `id`, smoothly springing toward `(targetRect, targetRadiusPt, targetOpacity)`.
    /// On the first frame `id` is seen, it snaps immediately (or seeds from `fromID` for cross-element handoff!).
    public func resolve(
        id: String,
        targetRect: CGRect,
        targetRadiusPt: Float = 12,
        targetOpacity: Float = 1.0,
        seedFrom fromID: String? = nil,
        reduceMotion: Bool = false
    ) -> ZeroKitMorphedFrame {
        let tx = Float(targetRect.origin.x)
        let ty = Float(targetRect.origin.y)
        let tw = Float(max(0, targetRect.width))
        let th = Float(max(0, targetRect.height))

        if var t = tracks[id] {
            t.x.target = tx
            t.y.target = ty
            t.w.target = tw
            t.h.target = th
            t.r.target = targetRadiusPt
            t.a.target = targetOpacity
            if reduceMotion {
                t.x.snap(to: tx)
                t.y.snap(to: ty)
                t.w.snap(to: tw)
                t.h.snap(to: th)
                t.r.snap(to: targetRadiusPt)
                t.a.snap(to: targetOpacity)
            }
            t.lastTouchedFrame = frameCounter
            tracks[id] = t
            return ZeroKitMorphedFrame(
                rect: CGRect(x: CGFloat(t.x.value), y: CGFloat(t.y.value), width: CGFloat(max(0, t.w.value)), height: CGFloat(max(0, t.h.value))),
                radiusPt: max(0, t.r.value),
                opacity: max(0, min(1, t.a.value))
            )
        }

        let seed = fromID.flatMap { tracks[$0] }
        let ix = seed?.x.value ?? tx
        let iy = seed?.y.value ?? ty
        let iw = seed?.w.value ?? tw
        let ih = seed?.h.value ?? th
        let ir = seed?.r.value ?? targetRadiusPt
        let ia = seed?.a.value ?? targetOpacity

        var t = Track(
            x: Spring1D.apple(response: response, dampingFraction: dampingFraction, initial: ix, epsilon: 0.08),
            y: Spring1D.apple(response: response, dampingFraction: dampingFraction, initial: iy, epsilon: 0.08),
            w: Spring1D.apple(response: response, dampingFraction: dampingFraction, initial: iw, epsilon: 0.08),
            h: Spring1D.apple(response: response, dampingFraction: dampingFraction, initial: ih, epsilon: 0.08),
            r: Spring1D.apple(response: response, dampingFraction: dampingFraction, initial: ir, epsilon: 0.05),
            a: Spring1D.apple(response: response, dampingFraction: dampingFraction, initial: ia, epsilon: 0.004),
            lastTouchedFrame: frameCounter
        )
        if let seed, !reduceMotion {
            t.x.positionD = seed.x.positionD
            t.y.positionD = seed.y.positionD
            t.w.positionD = seed.w.positionD
            t.h.positionD = seed.h.positionD
            t.r.positionD = seed.r.positionD
            t.a.positionD = seed.a.positionD
            t.x.velocityD = seed.x.velocityD
            t.y.velocityD = seed.y.velocityD
            t.w.velocityD = seed.w.velocityD
            t.h.velocityD = seed.h.velocityD
            t.r.velocityD = seed.r.velocityD
            t.a.velocityD = seed.a.velocityD
        }
        t.x.target = tx
        t.y.target = ty
        t.w.target = tw
        t.h.target = th
        t.r.target = targetRadiusPt
        t.a.target = targetOpacity
        if reduceMotion {
            t.x.snap(to: tx)
            t.y.snap(to: ty)
            t.w.snap(to: tw)
            t.h.snap(to: th)
            t.r.snap(to: targetRadiusPt)
            t.a.snap(to: targetOpacity)
        }
        tracks[id] = t
        return ZeroKitMorphedFrame(
            rect: CGRect(x: CGFloat(t.x.value), y: CGFloat(t.y.value), width: CGFloat(max(0, t.w.value)), height: CGFloat(max(0, t.h.value))),
            radiusPt: max(0, t.r.value),
            opacity: max(0, min(1, t.a.value))
        )
    }

    /// Snaps `id` directly to `rect` without springing (e.g. during window resize or initial mount).
    public func snap(id: String, to rect: CGRect, radiusPt: Float = 12, opacity: Float = 1.0) {
        _ = resolve(id: id, targetRect: rect, targetRadiusPt: radiusPt, targetOpacity: opacity, reduceMotion: true)
    }

    /// Advances all tracked morph springs by `dt`. Returns `true` if any track is still animating.
    @discardableResult
    public func step(dt: Float, reduceMotion: Bool = false) -> Bool {
        var anyMoving = false
        for key in Array(tracks.keys) {
            guard var t = tracks[key] else { continue }
            if reduceMotion {
                t.x.snap(to: t.x.target)
                t.y.snap(to: t.y.target)
                t.w.snap(to: t.w.target)
                t.h.snap(to: t.h.target)
                t.r.snap(to: t.r.target)
                t.a.snap(to: t.a.target)
            } else {
                let m0 = t.x.step(dt: dt)
                let m1 = t.y.step(dt: dt)
                let m2 = t.w.step(dt: dt)
                let m3 = t.h.step(dt: dt)
                let m4 = t.r.step(dt: dt)
                let m5 = t.a.step(dt: dt)
                if m0 || m1 || m2 || m3 || m4 || m5 { anyMoving = true }
            }
            tracks[key] = t
        }
        return anyMoving
    }

    /// Removes tracks that haven't been resolved within `staleFrameBudget` frames.
    public func pruneUnused(staleFrameBudget: UInt64 = 120) {
        guard frameCounter > staleFrameBudget else { return }
        let cutoff = frameCounter - staleFrameBudget
        tracks = tracks.filter { $0.value.lastTouchedFrame >= cutoff }
    }

    /// Removes a single tracked identity so the next `resolve(id:seedFrom:)` cleanly re-seeds from its new origin.
    public func remove(id: String) {
        tracks.removeValue(forKey: id)
    }

    /// Returns the live velocity vector `(dx, dy, dw, dh, dr, da)` of `id`
    /// (`dx/dy/dw/dh/dr` in points/sec, `da` in opacity/sec), or `nil` if untracked.
    public func velocity(for id: String) -> (dx: Float, dy: Float, dw: Float, dh: Float, dr: Float, da: Float)? {
        guard let t = tracks[id] else { return nil }
        return (t.x.velocity, t.y.velocity, t.w.velocity, t.h.velocity, t.r.velocity, t.a.velocity)
    }

    /// Returns `true` when `id` is untracked or all 6 channels (`x, y, w, h, r, a`) have settled
    /// within both position and velocity tolerances.
    public func isSettled(id: String) -> Bool {
        guard let t = tracks[id] else { return true }
        return t.x.isSettled && t.y.isSettled && t.w.isSettled && t.h.isSettled && t.r.isSettled && t.a.isSettled
    }

    /// Returns `true` when every tracked identity has settled (safe to enter 0 Hz idle).
    public var isSettled: Bool {
        tracks.values.allSatisfy {
            $0.x.isSettled && $0.y.isSettled && $0.w.isSettled && $0.h.isSettled && $0.r.isSettled && $0.a.isSettled
        }
    }

    public func reset() {
        tracks.removeAll(keepingCapacity: true)
    }
}

/// Bidirectional (`0 ↔ 1`), multi-flight, fully interruptible hero-transition state machine.
///
/// Supports simultaneous minimizing + expanding flights (e.g. clicking Card B while Card A is still
/// dismissing back to its grid slot), velocity-preserving mid-flight retargets, interactive dismiss
/// scrubbing, optional Pass 0 outgoing scene snapshots (`Compositor.snapshotSceneTexture()`), and
/// automatic cleanup once dismissing flights settle.
///
/// Typical usage with `RenderContext.withOrderedGroup(layer: .pageTransition)`:
/// ```swift
/// for flight in hero.activeFlights {
///     ctx.withOrderedGroup(layer: .pageTransition) {
///         // Draw dimming veil -> hero card at `flight.rect` / `flight.radiusPt` -> title/chrome
///     }
/// }
/// ```
public final class HeroTransition {
    public enum Phase: Equatable, Sendable {
        case presenting
        case presented
        case dismissing
    }

    /// Immutable per-frame snapshot of a single in-flight or presented hero element, sorted back-to-front.
    public struct Flight {
        public let id: String
        public let phase: Phase
        public let launchOrder: UInt64
        /// Normalized transition progress (`0.0` = source card, `1.0` = presented destination).
        public let progress: Float
        /// Live spring-driven (or scrub-driven) frame in points.
        public let rect: CGRect
        /// Live corner radius in points.
        public let radiusPt: Float
        public let sourceRect: CGRect
        public let sourceRadiusPt: Float
        public let destinationRect: CGRect
        public let destinationRadiusPt: Float
        /// Optional frozen Pass 0 scene snapshot captured when this flight began presenting.
        public let outgoingSnapshot: (any MTLTexture)?
        public let isInteractive: Bool
        public let isAnimating: Bool
    }

    private struct Entry {
        let id: String
        var phase: Phase
        var launchOrder: UInt64
        var sourceRect: CGRect
        var sourceRadiusPt: Float
        var destinationRect: CGRect
        var destinationRadiusPt: Float
        var outgoingSnapshot: (any MTLTexture)?
        var progress: Spring1D
        var x: Spring1D
        var y: Spring1D
        var w: Spring1D
        var h: Spring1D
        var r: Spring1D
        var isInteractive: Bool
        var isAnimating: Bool

        func makeFlight() -> Flight {
            Flight(
                id: id,
                phase: phase,
                launchOrder: launchOrder,
                progress: max(0, min(1, progress.value)),
                rect: CGRect(
                    x: CGFloat(x.value),
                    y: CGFloat(y.value),
                    width: CGFloat(max(0, w.value)),
                    height: CGFloat(max(0, h.value))
                ),
                radiusPt: max(0, r.value),
                sourceRect: sourceRect,
                sourceRadiusPt: sourceRadiusPt,
                destinationRect: destinationRect,
                destinationRadiusPt: destinationRadiusPt,
                outgoingSnapshot: outgoingSnapshot,
                isInteractive: isInteractive,
                isAnimating: isAnimating
            )
        }
    }

    public var response: Float {
        didSet {
            let clamped = response.isFinite ? max(0.05, min(10.0, response)) : max(0.05, min(10.0, oldValue))
            if response != clamped {
                response = clamped
            }
            if !isBatchRetuning && response != oldValue {
                retuneAllEntries()
            }
        }
    }
    public var dampingFraction: Float {
        didSet {
            let clamped = dampingFraction.isFinite ? max(0.2, min(2.0, dampingFraction)) : max(0.2, min(2.0, oldValue))
            if dampingFraction != clamped {
                dampingFraction = clamped
            }
            if !isBatchRetuning && dampingFraction != oldValue {
                retuneAllEntries()
            }
        }
    }
    private var isBatchRetuning: Bool = false
    private var entries: [String: Entry] = [:]
    private var nextLaunchOrder: UInt64 = 0

    public init(response: Float = 0.34, dampingFraction: Float = 0.88) {
        self.response = response.isFinite ? max(0.05, min(10.0, response)) : 0.34
        self.dampingFraction = dampingFraction.isFinite ? max(0.2, min(2.0, dampingFraction)) : 0.88
    }

    /// Atomically retunes `response` and `dampingFraction` on all active and future hero flights
    /// while preserving live position and velocity.
    public func setTiming(response: Float, dampingFraction: Float) {
        let safeR = response.isFinite ? max(0.05, min(10.0, response)) : self.response
        let safeD = dampingFraction.isFinite ? max(0.2, min(2.0, dampingFraction)) : self.dampingFraction
        guard safeR != self.response || safeD != self.dampingFraction else { return }
        isBatchRetuning = true
        self.response = safeR
        self.dampingFraction = safeD
        isBatchRetuning = false
        retuneAllEntries()
    }

    private func retuneAllEntries() {
        for key in Array(entries.keys) {
            guard var e = entries[key] else { continue }
            e.progress.retune(response: response, dampingFraction: dampingFraction)
            e.x.retune(response: response, dampingFraction: dampingFraction)
            e.y.retune(response: response, dampingFraction: dampingFraction)
            e.w.retune(response: response, dampingFraction: dampingFraction)
            e.h.retune(response: response, dampingFraction: dampingFraction)
            e.r.retune(response: response, dampingFraction: dampingFraction)
            entries[key] = e
        }
    }

    /// `true` while any flight is still animating.
    public var isAnimating: Bool {
        entries.values.contains { $0.isAnimating }
    }

    /// ID of the currently `.presenting` or `.presented` hero element (if any).
    public var presentedID: String? {
        entries.values
            .filter { $0.phase == .presenting || $0.phase == .presented }
            .max(by: { $0.launchOrder < $1.launchOrder })?
            .id
    }

    /// All active flights sorted strictly back-to-front (`launchOrder` ascending) for atomic `withOrderedGroup` rendering.
    public var activeFlights: [Flight] {
        entries.values
            .sorted { $0.launchOrder < $1.launchOrder }
            .map { $0.makeFlight() }
    }

    /// Returns the live `Flight` snapshot for `id` if it is currently active.
    public func flight(for id: String) -> Flight? {
        entries[id]?.makeFlight()
    }

    /// Returns `true` when `id` has an active flight (so source grids can hide the duplicate tile while it flies).
    public func isInFlight(_ id: String) -> Bool {
        entries[id] != nil
    }

    private static func sanitizeRect(_ rect: CGRect, fallback: CGRect? = nil) -> CGRect? {
        guard !rect.isNull, !rect.isInfinite,
              rect.origin.x.isFinite, rect.origin.y.isFinite,
              rect.size.width.isFinite, rect.size.height.isFinite else {
            return fallback
        }
        return CGRect(
            x: rect.origin.x,
            y: rect.origin.y,
            width: max(0, rect.size.width),
            height: max(0, rect.size.height)
        )
    }

    private static func sanitizeRadius(_ r: Float, fallback: Float = 0) -> Float {
        r.isFinite ? max(0, r) : max(0, fallback)
    }

    /// Begins presenting `id` from `fromRect` to `toRect`.
    /// - Any other currently `.presenting` or `.presented` flight automatically reverses into `.dismissing`
    ///   while preserving its live spring velocity (or is immediately cleared when `reduceMotion == true`).
    /// - If `id` is already in flight (e.g. mid-dismiss), it seamlessly reverses back to `.presenting`
    ///   preserving position and velocity and rises to the top of `activeFlights`.
    public func present(
        id: String,
        fromRect: CGRect,
        fromRadiusPt: Float = 14,
        toRect: CGRect,
        toRadiusPt: Float = 0,
        outgoingSnapshot: (any MTLTexture)? = nil,
        reduceMotion: Bool = false
    ) {
        guard let safeFrom = Self.sanitizeRect(fromRect),
              let safeTo = Self.sanitizeRect(toRect) else { return }
        let safeFromR = Self.sanitizeRadius(fromRadiusPt)
        let safeToR = Self.sanitizeRadius(toRadiusPt)

        for key in Array(entries.keys) where key != id {
            guard var other = entries[key] else { continue }
            if reduceMotion {
                entries.removeValue(forKey: key)
                continue
            }
            if other.phase != .dismissing || other.isInteractive {
                other.phase = .dismissing
                other.isInteractive = false
                setTargets(&other, toDestination: false, snap: false)
                other.isAnimating = true
                entries[key] = other
            }
        }

        nextLaunchOrder &+= 1
        if var existing = entries[id] {
            existing.phase = reduceMotion ? .presented : .presenting
            existing.launchOrder = nextLaunchOrder
            existing.sourceRect = safeFrom
            existing.sourceRadiusPt = safeFromR
            existing.destinationRect = safeTo
            existing.destinationRadiusPt = safeToR
            if let snap = outgoingSnapshot {
                existing.outgoingSnapshot = snap
            }
            existing.isInteractive = false
            setTargets(&existing, toDestination: true, snap: reduceMotion)
            existing.isAnimating = !reduceMotion
            entries[id] = existing
            return
        }

        let startRect = reduceMotion ? safeTo : safeFrom
        let startRadius = reduceMotion ? safeToR : safeFromR
        let startProg: Float = reduceMotion ? 1.0 : 0.0
        var entry = Entry(
            id: id,
            phase: reduceMotion ? .presented : .presenting,
            launchOrder: nextLaunchOrder,
            sourceRect: safeFrom,
            sourceRadiusPt: safeFromR,
            destinationRect: safeTo,
            destinationRadiusPt: safeToR,
            outgoingSnapshot: outgoingSnapshot,
            progress: Spring1D.apple(response: response, dampingFraction: dampingFraction, initial: startProg, epsilon: 0.001),
            x: Spring1D.apple(response: response, dampingFraction: dampingFraction, initial: Float(startRect.origin.x), epsilon: 0.08),
            y: Spring1D.apple(response: response, dampingFraction: dampingFraction, initial: Float(startRect.origin.y), epsilon: 0.08),
            w: Spring1D.apple(response: response, dampingFraction: dampingFraction, initial: Float(startRect.width), epsilon: 0.08),
            h: Spring1D.apple(response: response, dampingFraction: dampingFraction, initial: Float(startRect.height), epsilon: 0.08),
            r: Spring1D.apple(response: response, dampingFraction: dampingFraction, initial: startRadius, epsilon: 0.05),
            isInteractive: false,
            isAnimating: !reduceMotion
        )
        setTargets(&entry, toDestination: true, snap: reduceMotion)
        entries[id] = entry
    }

    /// Dismisses `id` back toward its source rect (optionally refreshing `toRect`/`toRadiusPt`).
    public func dismiss(
        id: String,
        toRect: CGRect? = nil,
        toRadiusPt: Float? = nil,
        reduceMotion: Bool = false
    ) {
        guard var entry = entries[id] else { return }
        if let toRect, let safeTo = Self.sanitizeRect(toRect) { entry.sourceRect = safeTo }
        if let toRadiusPt { entry.sourceRadiusPt = Self.sanitizeRadius(toRadiusPt, fallback: entry.sourceRadiusPt) }
        entry.phase = .dismissing
        entry.isInteractive = false
        if reduceMotion {
            entries.removeValue(forKey: id)
            return
        }
        setTargets(&entry, toDestination: false, snap: false)
        entry.isAnimating = true
        entries[id] = entry
    }

    /// Dismisses the currently presented hero flight, if any.
    public func dismissActive(
        toRect: CGRect? = nil,
        toRadiusPt: Float? = nil,
        reduceMotion: Bool = false
    ) {
        guard let active = presentedID else { return }
        dismiss(id: active, toRect: toRect, toRadiusPt: toRadiusPt, reduceMotion: reduceMotion)
    }

    /// Reverses an active flight (`id`, defaulting to `presentedID`) in place into `.dismissing`,
    /// preserving its live position and spring velocity for seamless mid-flight interruption.
    public func reverseInPlace(
        id: String? = nil,
        toRect: CGRect? = nil,
        toRadiusPt: Float? = nil,
        reduceMotion: Bool = false
    ) {
        guard let targetID = id ?? presentedID else { return }
        dismiss(id: targetID, toRect: toRect, toRadiusPt: toRadiusPt, reduceMotion: reduceMotion)
    }

    /// Re-catches an already in-flight (e.g. `.dismissing`) hero element mid-air and accelerates it
    /// forward back to `.presenting`, rising to the top of `activeFlights` while preserving position
    /// and momentum. Returns `true` if `id` was in flight, `false` if untracked.
    @discardableResult
    public func recatchForward(
        id: String,
        toRect: CGRect? = nil,
        toRadiusPt: Float? = nil,
        reduceMotion: Bool = false
    ) -> Bool {
        guard let existing = entries[id] else { return false }
        present(
            id: id,
            fromRect: existing.sourceRect,
            fromRadiusPt: existing.sourceRadiusPt,
            toRect: toRect ?? existing.destinationRect,
            toRadiusPt: toRadiusPt ?? existing.destinationRadiusPt,
            outgoingSnapshot: existing.outgoingSnapshot,
            reduceMotion: reduceMotion
        )
        return true
    }

    /// Keeps source or destination rects updated during live grid scrolling or window resizes.
    public func updateRects(
        id: String,
        sourceRect: CGRect? = nil,
        sourceRadiusPt: Float? = nil,
        destinationRect: CGRect? = nil,
        destinationRadiusPt: Float? = nil,
        snapIfSettled: Bool = true
    ) {
        guard var entry = entries[id] else { return }
        if let sourceRect, let safeSrc = Self.sanitizeRect(sourceRect) { entry.sourceRect = safeSrc }
        if let sourceRadiusPt { entry.sourceRadiusPt = Self.sanitizeRadius(sourceRadiusPt, fallback: entry.sourceRadiusPt) }
        if let destinationRect, let safeDst = Self.sanitizeRect(destinationRect) { entry.destinationRect = safeDst }
        if let destinationRadiusPt { entry.destinationRadiusPt = Self.sanitizeRadius(destinationRadiusPt, fallback: entry.destinationRadiusPt) }
        if !entry.isInteractive {
            let goingToDest = (entry.phase != .dismissing)
            let snapNow = snapIfSettled && entry.phase == .presented && !entry.isAnimating && goingToDest
            setTargets(&entry, toDestination: goingToDest, snap: snapNow)
            if !snapNow { entry.isAnimating = true }
        }
        entries[id] = entry
    }

    /// Starts an interactive dismiss gesture (e.g. swipe-back or drag-to-dismiss) on an active non-dismissing flight.
    public func beginInteractiveDismiss(id: String) {
        guard var entry = entries[id], entry.phase != .dismissing else { return }
        entry.isInteractive = true
        entry.isAnimating = true
        entries[id] = entry
    }

    /// Updates an active interactive dismiss scrub (`progress`: `1.0` = presented, `0.0` = source).
    /// Ignored safely if the flight was interrupted or is not currently in an interactive gesture.
    public func updateInteractiveDismiss(
        id: String,
        progress rawProgress: Float,
        rectOverride: CGRect? = nil,
        radiusOverridePt: Float? = nil
    ) {
        guard var entry = entries[id], entry.isInteractive else { return }
        let p = max(0, min(1, rawProgress.isFinite ? rawProgress : entry.progress.value))
        entry.isAnimating = true
        entry.progress.snap(to: p)
        let rect: CGRect
        if let rectOverride, let safeOverride = Self.sanitizeRect(rectOverride) {
            rect = safeOverride
        } else {
            let t = CGFloat(p)
            rect = CGRect(
                x: entry.sourceRect.origin.x + (entry.destinationRect.origin.x - entry.sourceRect.origin.x) * t,
                y: entry.sourceRect.origin.y + (entry.destinationRect.origin.y - entry.sourceRect.origin.y) * t,
                width: entry.sourceRect.width + (entry.destinationRect.width - entry.sourceRect.width) * t,
                height: entry.sourceRect.height + (entry.destinationRect.height - entry.sourceRect.height) * t
            )
        }
        let rad = Self.sanitizeRadius(radiusOverridePt ?? (entry.sourceRadiusPt + (entry.destinationRadiusPt - entry.sourceRadiusPt) * p))
        entry.x.snap(to: Float(rect.origin.x))
        entry.y.snap(to: Float(rect.origin.y))
        entry.w.snap(to: Float(max(0, rect.width)))
        entry.h.snap(to: Float(max(0, rect.height)))
        entry.r.snap(to: rad)
        entries[id] = entry
    }

    /// Finishes an active interactive dismiss gesture, launching springs toward source (`shouldDismiss == true`)
    /// or snapping back to destination (`shouldDismiss == false`) with optional release velocity.
    /// Ignored safely if the flight was already interrupted by another `present` or `dismiss`.
    public func finishInteractiveDismiss(
        id: String,
        shouldDismiss: Bool,
        velocityProgress: Float = 0,
        velocityRectPtPerSec: SIMD4<Float> = .zero,
        reduceMotion: Bool = false
    ) {
        guard var entry = entries[id], entry.isInteractive else { return }
        entry.isInteractive = false
        if shouldDismiss {
            if reduceMotion {
                entries.removeValue(forKey: id)
                return
            }
            entry.phase = .dismissing
            setTargets(&entry, toDestination: false, snap: false)
        } else {
            entry.phase = reduceMotion ? .presented : .presenting
            setTargets(&entry, toDestination: true, snap: reduceMotion)
        }
        if !reduceMotion {
            if velocityProgress.isFinite {
                entry.progress.velocity = velocityProgress
            }
            if velocityRectPtPerSec.x.isFinite { entry.x.velocity = velocityRectPtPerSec.x }
            if velocityRectPtPerSec.y.isFinite { entry.y.velocity = velocityRectPtPerSec.y }
            if velocityRectPtPerSec.z.isFinite { entry.w.velocity = velocityRectPtPerSec.z }
            if velocityRectPtPerSec.w.isFinite { entry.h.velocity = velocityRectPtPerSec.w }
            entry.isAnimating = true
        } else {
            entry.isAnimating = false
        }
        entries[id] = entry
    }

    /// Advances all active flights by `dt`. Automatically removes settled `.dismissing` flights.
    /// Returns `true` if any flight is still animating.
    @discardableResult
    public func step(dt: Float, reduceMotion: Bool = false) -> Bool {
        var anyMoving = false
        for key in Array(entries.keys) {
            guard var entry = entries[key] else { continue }
            if entry.isInteractive {
                entry.isAnimating = true
                entries[key] = entry
                anyMoving = true
                continue
            }
            if reduceMotion {
                if entry.phase == .dismissing {
                    entries.removeValue(forKey: key)
                    continue
                }
                setTargets(&entry, toDestination: true, snap: true)
                entry.phase = .presented
                entry.isAnimating = false
                entries[key] = entry
                continue
            }
            let mp = entry.progress.step(dt: dt)
            let mx = entry.x.step(dt: dt)
            let my = entry.y.step(dt: dt)
            let mw = entry.w.step(dt: dt)
            let mh = entry.h.step(dt: dt)
            let mr = entry.r.step(dt: dt)
            let moving = mp || mx || my || mw || mh || mr
            entry.isAnimating = moving
            if !moving {
                if entry.phase == .dismissing {
                    entries.removeValue(forKey: key)
                    continue
                } else if entry.phase == .presenting {
                    entry.phase = .presented
                }
            } else {
                anyMoving = true
            }
            entries[key] = entry
        }
        return anyMoving
    }

    /// Immediately clears all flights and releases any retained snapshots.
    public func reset() {
        entries.removeAll(keepingCapacity: true)
    }

    private func setTargets(_ entry: inout Entry, toDestination: Bool, snap: Bool) {
        let targetRect = toDestination ? entry.destinationRect : entry.sourceRect
        let targetRadius = toDestination ? entry.destinationRadiusPt : entry.sourceRadiusPt
        let targetProgress: Float = toDestination ? 1.0 : 0.0
        let tx = Float(targetRect.origin.x)
        let ty = Float(targetRect.origin.y)
        let tw = Float(max(0, targetRect.width))
        let th = Float(max(0, targetRect.height))
        if snap {
            entry.progress.snap(to: targetProgress)
            entry.x.snap(to: tx)
            entry.y.snap(to: ty)
            entry.w.snap(to: tw)
            entry.h.snap(to: th)
            entry.r.snap(to: targetRadius)
        } else {
            entry.progress.target = targetProgress
            entry.x.target = tx
            entry.y.target = ty
            entry.w.target = tw
            entry.h.target = th
            entry.r.target = targetRadius
        }
    }
}

/// High-level ergonomic API for ZeroKit's GPU N-Body Liquid Glass SDF Fusion Field (Mode 10).
///
/// Lets any app fuse up to 10 live capsules/pills/orbs into a single continuous optical Liquid Glass
/// surface with smooth polynomial `smin` meniscus refraction and interactive traveling capillary ripples —
/// an optical capability impossible in Core Animation / AppKit / SwiftUI.
public final class LiquidGlassMorphField {
    private struct Ripple {
        var centerPt: SIMD2<Float>
        var age: Float
        var amplitude: Float
    }

    public var smoothKPt: Float
    public var frost: Float
    private var shapes: [(centerPt: SIMD2<Float>, halfSizePt: SIMD2<Float>, radiusPt: Float, angleRad: Float)] = []
    private var unionBounds: CGRect = .null
    private var ripples: [Ripple] = []

    public var isAnimating: Bool { !ripples.isEmpty }
    public var shapeCount: Int { shapes.count }

    public init(smoothKPt: Float = 26.0, frost: Float = 0.72) {
        self.smoothKPt = smoothKPt
        self.frost = frost
    }

    /// Clears shapes for the current frame while preserving active traveling capillary ripples.
    public func beginFrame(smoothKPt: Float? = nil, frost: Float? = nil) {
        if let k = smoothKPt { self.smoothKPt = k }
        if let f = frost { self.frost = f }
        shapes.removeAll(keepingCapacity: true)
        unionBounds = .null
    }

    /// Adds a rounded capsule or pill (up to 10 per field) that smoothly melts into nearby capsules.
    public func addCapsule(_ rect: CGRect, radiusPt: Float? = nil, angleRad: Float = 0) {
        guard shapes.count < 10, rect.width > 1, rect.height > 1 else { return }
        let r = radiusPt ?? Float(min(rect.width, rect.height) * 0.5)
        let center = SIMD2<Float>(Float(rect.midX), Float(rect.midY))
        let half = SIMD2<Float>(Float(rect.width * 0.5), Float(rect.height * 0.5))
        shapes.append((centerPt: center, halfSizePt: half, radiusPt: r, angleRad: angleRad))
        let boundsRect: CGRect
        if abs(angleRad) > 1e-4 {
            let ca = CGFloat(abs(cosf(angleRad)))
            let sa = CGFloat(abs(sinf(angleRad)))
            let extW = rect.width * 0.5 * ca + rect.height * 0.5 * sa
            let extH = rect.width * 0.5 * sa + rect.height * 0.5 * ca
            boundsRect = CGRect(x: rect.midX - extW, y: rect.midY - extH, width: extW * 2, height: extH * 2)
        } else {
            boundsRect = rect
        }
        unionBounds = unionBounds.isNull ? boundsRect : unionBounds.union(boundsRect)
    }

    /// Triggers a traveling capillary refraction ripple across the fused Liquid Glass surface.
    public func triggerRipple(at pointPt: CGPoint, amplitude: Float = 1.0) {
        let r = Ripple(
            centerPt: SIMD2<Float>(Float(pointPt.x), Float(pointPt.y)),
            age: 0,
            amplitude: max(0.05, min(2.0, amplitude))
        )
        if ripples.count >= 3 {
            ripples.removeFirst()
        }
        ripples.append(r)
    }

    /// Advances active capillary ripples by `dt`. Returns `true` while ripples are propagating.
    @discardableResult
    public func step(dt: Float, reduceMotion: Bool = false) -> Bool {
        if reduceMotion {
            ripples.removeAll(keepingCapacity: true)
            return false
        }
        guard !ripples.isEmpty else { return false }
        let stepDt = max(0, min(0.05, dt))
        for i in ripples.indices {
            ripples[i].age += stepDt
        }
        ripples.removeAll { $0.age >= 1.75 }
        return !ripples.isEmpty
    }

    /// Emits the fused N-body Liquid Glass SDF field into `ctx` in a single Metal quad draw.
    public func draw(
        into ctx: RenderContext,
        boundsPt: CGRect? = nil,
        edrSpecularBoost: Float = 0.0,
        opacity: Float = 1.0,
        clipPt: CGRect? = nil,
        layer: RenderLayer? = nil
    ) {
        guard !shapes.isEmpty else { return }
        // Mode 10 renders a downward-offset (+9pt) soft SDF drop shadow fading out to +22pt (31pt below shapes),
        // plus meniscus bulge from smoothKPt; use asymmetric padding so bottom drop shadows never clip.
        let padX = CGFloat(max(30.0, smoothKPt * 1.25))
        let padTop = CGFloat(max(26.0, smoothKPt * 1.15))
        let padBottom = CGFloat(max(40.0, smoothKPt * 1.25 + 16.0))
        let autoBounds = CGRect(
            x: unionBounds.minX - padX,
            y: unionBounds.minY - padTop,
            width: unionBounds.width + padX * 2,
            height: unionBounds.height + padTop + padBottom
        )
        let targetBounds = boundsPt ?? autoBounds
        guard !targetBounds.isNull, targetBounds.width > 2, targetBounds.height > 2 else { return }
        let packedRipples = ripples.map { (centerPt: $0.centerPt, age: $0.age, amplitude: $0.amplitude) }
        ctx.addLiquidField(
            boundsPt: targetBounds,
            shapes: shapes,
            smoothKPt: smoothKPt,
            frost: frost,
            ripples: packedRipples,
            edrSpecularBoost: edrSpecularBoost,
            opacity: opacity,
            clipPt: clipPt,
            layer: layer
        )
    }
}
