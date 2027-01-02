import CoreGraphics
import Foundation
import ZeroKitCore
import simd

/// Generic per-card hover & 3D tilt spring bank.
public final class HoverAnimator {
    public struct State {
        public var hover = Spring1D.cardHover()
        public var tiltX = Spring1D.cardTilt()
        public var tiltY = Spring1D.cardTilt()
    }

    private var states: [String: State] = [:]

    public init() {}

    public func update(hoveredID: String?, pointerPt: CGPoint?, cardRects: [String: CGRect]) {
        for key in states.keys where key != hoveredID {
            states[key]?.hover.animate(to: 0)
            states[key]?.tiltX.animate(to: 0)
            states[key]?.tiltY.animate(to: 0)
        }
        if let id = hoveredID, let rect = cardRects[id], rect.width > 1, rect.height > 1 {
            var st = states[id] ?? State()
            st.hover.animate(to: 1)
            if let pt = pointerPt {
                let nx = max(-1, min(1, Float((pt.x - rect.midX) / (rect.width * 0.5))))
                let ny = max(-1, min(1, Float((pt.y - rect.midY) / (rect.height * 0.5))))
                st.tiltX.animate(to: nx)
                st.tiltY.animate(to: ny)
            }
            states[id] = st
        }
    }

    public func step(dt: Float) -> Bool {
        var anyActive = false
        var deadKeys: [String] = []
        for (key, var st) in states {
            let a = st.hover.step(dt: dt)
            let b = st.tiltX.step(dt: dt)
            let c = st.tiltY.step(dt: dt)
            states[key] = st
            if a || b || c {
                anyActive = true
            } else if st.hover.position < 0.001 {
                deadKeys.append(key)
            }
        }
        for k in deadKeys { states.removeValue(forKey: k) }
        return anyActive
    }

    public func hoverAmount(for id: String) -> Float { states[id]?.hover.position ?? 0 }
    public func tiltNorm(for id: String) -> SIMD2<Float> {
        guard let st = states[id] else { return .zero }
        return SIMD2<Float>(st.tiltX.position, st.tiltY.position)
    }
}
