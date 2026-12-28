import CoreGraphics
import Foundation
import ZeroKitCore
import simd

/// Copy-and-own Blueprint 3: Virtualized Masonry Grid + 120 Hz Hero Lightbox Morph (~145 LOC).
///
/// Pure `ZeroKitCore` (zero AppKit/UIKit/SwiftUI) — copy this file into your app and customize freely.
/// Demonstrates:
/// - `MasonryLayout` O(N) waterfall + O(log N + K) zero-allocation visible culling
/// - `ScrollAxisState` Apple-calibrated macOS/iOS rubber-band scroll physics
/// - `ZeroKitMorphGroup` 120 Hz shared-element card-to-lightbox zoom transition
/// - `ZeroKitOverlayManager` modal backdrop, Z-order isolation, and Escape / click-outside dismiss
public final class MasonryHeroLightboxBlueprint {
    public struct CardModel: Sendable {
        public let id: String
        public let title: String
        public let aspectRatio: Float
        public let accent: SIMD4<Float>

        public init(id: String, title: String, aspectRatio: Float, accent: SIMD4<Float>) {
            self.id = id
            self.title = title
            self.aspectRatio = aspectRatio
            self.accent = accent
        }
    }

    public var cards: [CardModel]
    public var scroll = ScrollAxisState()
    public var overlays = ZeroKitOverlayManager()
    private var masonry = MasonryLayout()
    private var lastLayoutWidth: Float = 0
    private let morph = ZeroKitMorphGroup(response: 0.30, dampingFraction: 0.86)
    public private(set) var openCardIndex: Int? = nil

    public init(count: Int = 240) {
        let ratios: [Float] = [0.75, 1.0, 1.33, 0.85, 1.5, 0.68, 1.18]
        let hues: [SIMD4<Float>] = [
            SIMD4(0.18, 0.44, 0.88, 1),
            SIMD4(0.76, 0.28, 0.46, 1),
            SIMD4(0.14, 0.62, 0.56, 1),
            SIMD4(0.84, 0.52, 0.16, 1),
            SIMD4(0.46, 0.32, 0.84, 1)
        ]
        self.cards = (0..<max(1, count)).map { i in
            CardModel(
                id: "card_\(i)",
                title: "Item #\(i + 1)",
                aspectRatio: ratios[i % ratios.count],
                accent: hues[i % hues.count]
            )
        }
    }

    @discardableResult
    public func step(dt: Float, viewportPt: CGSize, reduceMotion: Bool = false) -> Bool {
        let a = scroll.step(dt: dt)
        let b = overlays.step(dt: dt, reduceMotion: reduceMotion)
        let c = morph.step(dt: dt, reduceMotion: reduceMotion)
        if openCardIndex != nil && overlays.entry(id: "lightbox") == nil {
            openCardIndex = nil
        }
        return a || b || c
    }

    public func openLightbox(index: Int) {
        guard cards.indices.contains(index) else { return }
        openCardIndex = index
        morph.remove(id: "hero_lightbox")
        overlays.present(id: "lightbox", kind: .dialog, dismissOnClickOutside: true, dismissOnEscape: true)
    }

    public func closeLightbox() {
        overlays.dismiss(id: "lightbox")
    }

    public func draw(
        into ctx: RenderContext,
        boundsPt: CGRect,
        hoveredID: String?,
        focusedID: String?,
        reduceMotion: Bool = false
    ) {
        morph.beginFrame()
        let contentW = Float(max(80, boundsPt.width - 32))
        if abs(contentW - lastLayoutWidth) > 1.0 || masonry.count != cards.count {
            masonry.rebuild(
                aspectRatios: cards.map(\.aspectRatio),
                containerWidth: contentW,
                minColumnWidth: 190,
                maxColumns: 6,
                gapX: 12,
                gapY: 12,
                extraHeight: 34,
                originX: Float(boundsPt.minX + 16),
                originY: Float(boundsPt.minY + 16)
            )
            lastLayoutWidth = contentW
        }
        scroll.viewportExtent = Float(boundsPt.height)
        scroll.contentExtent = masonry.totalHeight + 32

        let scrollY = scroll.offset
        masonry.forEachVisible(scrollOffsetY: scrollY + Float(boundsPt.minY), viewportHeight: Float(boundsPt.height), overscan: 180) { item in
            let card = cards[item.index]
            let r = item.frame.offsetBy(dx: 0, dy: CGFloat(-scrollY))
            guard r.maxY >= boundsPt.minY && r.minY <= boundsPt.maxY else { return }
            let hitID = "masonry.\(item.index)"
            let isHov = (hoveredID == hitID)
            let isFoc = (focusedID == hitID)

            // Seed morph origin rect so opening lightbox zooms directly out of this card
            _ = morph.resolve(id: "hero_card_\(item.index)", targetRect: r, targetRadiusPt: 14, reduceMotion: true)

            let bgTop = card.accent
            let bgBot = SIMD4<Float>(card.accent.x * 0.55, card.accent.y * 0.55, card.accent.z * 0.65, 1)
            ctx.addRect(r, radiusPt: 14, fill: bgTop, fillBottom: bgBot, border: isFoc ? ctx.palette.accent : ctx.palette.border, borderWidthPt: isFoc ? 2.0 : (isHov ? 1.25 : 0.75), clipPt: boundsPt, layer: .baseChrome)
            ctx.drawText(card.title, xPt: Float(r.minX + 12), yPt: Float(r.maxY - 24), role: .semibold, sizePt: 12.5, color: SIMD4(1, 1, 1, 0.94), clipPt: boundsPt, layer: .baseChrome)

            ctx.registerHit(HitRegion(
                id: hitID,
                rectPt: r,
                clipRectPt: boundsPt,
                zOrder: 40,
                role: .card,
                label: card.title,
                isFocused: isFoc,
                cursor: .pointingHand
            ))
        }

        // Hero Lightbox overlay backed by ZeroKitOverlayManager
        if let idx = openCardIndex, cards.indices.contains(idx), let entry = overlays.entry(id: "lightbox") {
            let p = entry.progress
            let card = cards[idx]
            let dimAlpha = Float(0.55 * p)
            ctx.addRect(boundsPt, fill: SIMD4(0, 0, 0, dimAlpha), layer: .overlay)

            let targetW = min(boundsPt.width - 96, 620)
            let targetH = min(boundsPt.height - 96, max(280, targetW / CGFloat(card.aspectRatio)))
            let targetRect = CGRect(x: boundsPt.midX - targetW * 0.5, y: boundsPt.midY - targetH * 0.5, width: targetW, height: targetH)
            let morphed = morph.resolve(id: "hero_lightbox", targetRect: targetRect, targetRadiusPt: 22, seedFrom: "hero_card_\(idx)", reduceMotion: reduceMotion)

            overlays.updateContentRect(id: "lightbox", rectPt: morphed.rect)
            ctx.addSoftShadow(morphed.rect, radiusPt: morphed.radiusPt, sigmaPt: 28, offsetYPt: 14, color: SIMD4(0, 0, 0, 0.45 * p), layer: .overlay)
            ctx.addRect(morphed.rect, radiusPt: morphed.radiusPt, fill: card.accent, fillBottom: SIMD4(card.accent.x * 0.45, card.accent.y * 0.45, card.accent.z * 0.55, 1), border: ctx.palette.glassBorder, borderWidthPt: 1.0, opacity: p, layer: .overlay)
            ctx.drawText(card.title, xPt: Float(morphed.rect.minX + 24), yPt: Float(morphed.rect.maxY - 40), role: .bold, sizePt: 20, color: SIMD4(1, 1, 1, p), layer: .overlay)

            let closeR = CGRect(x: morphed.rect.maxX - 42, y: morphed.rect.minY + 14, width: 28, height: 28)
            ctx.addRect(closeR, radiusPt: 14, fill: SIMD4(0, 0, 0, 0.35 * p), layer: .overlay)
            ctx.drawSymbol("xmark", centerXPt: Float(closeR.midX), centerYPt: Float(closeR.midY), pointSize: 12, role: .bold, color: SIMD4(1, 1, 1, p), layer: .overlay)
            if !entry.isDismissing {
                ctx.registerHit(HitRegion(id: "lightbox.close", rectPt: closeR, zOrder: entry.baseZOrder + 20, role: .button, label: "Close Lightbox", cursor: .pointingHand))
            }
        }
        morph.pruneUnused()
    }

    @discardableResult
    public func handleAction(id: String) -> Bool {
        if id == "lightbox.close" {
            closeLightbox()
            return true
        }
        if id.hasPrefix("masonry."), let idx = Int(id.dropFirst("masonry.".count)) {
            openLightbox(index: idx)
            return true
        }
        return false
    }
}
