import AppKit
import Foundation
import Metal
@_spi(ZeroKitGPU) import ZeroKitCore
import ZeroKitUI
import ZeroKitMac
import simd

/// Lab 6 — 2,000-Item Masonry Collection Grid & Catch-It-Mid-Air Interruptible Hero
///
/// Destroys `NSCollectionView` + SwiftUI `LazyVGrid` + `matchedGeometryEffect`:
/// - Mixed-aspect masonry collection with 3D hover tilt, specular gleam, hover caption blur & live 420v hover video.
/// - Every card owns 4 velocity-preserving `Spring1D`s (`x`, `y`, `w`, `h`) so filter/sort/column-density
///   changes reflow smoothly at 120Hz with zero view teardown.
/// - Clicking a card physically lifts and flies the EXACT same card into a full-bleed Liquid Glass detail
///   lightbox; clicking away or pressing Escape mid-flight catches and throws it straight back to its cell.
@MainActor
public final class CollectionGridLab {
    public enum Category: String, CaseIterable, Sendable {
        case all = "All"
        case photos = "Photos"
        case video = "Video"
    }

    public enum ViewMode: String, CaseIterable, Sendable {
        case gallery = "Gallery"
        case millionCells = "Million Cells"
        case calendar = "Calendar 36.5k"
    }

    public struct Item: Sendable {
        public let id: String
        public let index: Int
        public let title: String
        public let creator: String
        public let category: Category
        public let aspectRatio: Float // width / height
        public let seed: Float
        public let photoIndex: Int
        public let hasLiveVideo: Bool
        public let badge: String
    }

    private struct CardSprings {
        var x: Spring1D
        var y: Spring1D
        var w: Spring1D
        var h: Spring1D
        var initialized = false
    }

    public let allItems: [Item]
    public var viewMode: ViewMode = .gallery
    public var selectedCategory: Category = .all
    /// Continuous thumbnail size slider (`0.0` = dense 10-col contact sheet .. `1.0` = large 2-col editorial)
    public var thumbnailSizeNorm: Float = 0.52
    public var columnCount: Int {
        max(2, min(10, Int(round(10.0 - thumbnailSizeNorm * 8.0))))
    }
    public var sortByAspect: Bool = false
    public private(set) var lastToolbarRectPt: CGRect = .zero
    public private(set) var lastModePillsMaxXPt: CGFloat = 0
    private var sizeSliderTrackRect: CGRect = .zero
    private var isDraggingSizeSlider: Bool = false
    private var cachedLayoutKey: (widthBucket: Int, cols: Int, cat: Category, sort: Bool) = (-1, -1, .all, false)
    private var cachedTargetRects: [(Item, CGRect)] = []
    private var cachedTotalContentH: Float = 200
    public var scroll = ScrollAxisState()
    public var hover = HoverAnimator()
    public var magnification = ElasticMagnification()

    // Shared-element hero expand state (same card ID, zero view handoff!)
    public var expandedItemID: String?
    public var heroExpandSpring = Spring1D.apple(response: 0.36, dampingFraction: 0.84, initial: 0)
    public var heroOriginRectPt: CGRect = .zero
    public var favoritedIDs: Set<String> = ["col_0", "col_3", "col_7"]
    public var reduceMotion: Bool = false

    private var cardSprings: [String: CardSprings] = [:]
    private var lastCardRects: [String: CGRect] = [:]
    private var lastGridWidth: CGFloat = 0
    private var lastMaxFitCols: Int = 10
    private var hoveredID: String?
    private var videoProvider: VideoTextureProvider?
    private var hoverVideoFrame: VideoTextureProvider.VideoFrameTextures?
    private var videoPhase: Float = 0
    private var lastVideoUpdate: CFTimeInterval = 0
    private var videoFrameCounter: Int = 0

    public var hasActiveVideo: Bool {
        if let eid = expandedItemID, allItems.first(where: { $0.id == eid })?.hasLiveVideo == true {
            return true
        }
        if let hid = hoveredID, allItems.first(where: { $0.id == hid })?.hasLiveVideo == true {
            return true
        }
        return false
    }

    public init() {
        let library = ShowcasePhotoLibrary.shared.assets
        let fallbackTitles = [
            "Yanaka Rain", "Reinefjord Twilight", "Black Sand Surf", "Greenhouse Dew",
            "Sossusvlei Ridge", "Abisko Aurora", "Optical Caustics", "Harbor Glass"
        ]
        let fallbackCreators = [
            "Haruto Sato · Tokyo", "Maja Lindqvist · Lofoten", "Soren Halvorsen · Iceland", "Klara Holm · Gothenburg",
            "Amara Osei · Namib", "Erik Solberg · Lapland", "Studio Koto · Copenhagen", "Atelier Nord · Oslo"
        ]
        let aspects: [Float] = [1.52, 1.25, 0.78, 1.38, 0.74, 1.12, 1.62, 0.84, 1.32, 0.72, 1.48, 1.04]
        var list: [Item] = []
        let count = 2000
        list.reserveCapacity(count)
        for i in 0..<count {
            let isVid = (i % 3 == 1)
            let cat: Category = isVid ? .video : .photos
            let asset = library.isEmpty ? nil : library[i % library.count]
            let title = asset?.title ?? fallbackTitles[i % fallbackTitles.count]
            let creator = asset.map { "\($0.photographer) · \($0.location)" } ?? fallbackCreators[i % fallbackCreators.count]
            let aspect: Float
            if let a = asset {
                let jitter: Float = [1.0, 0.84, 1.12, 0.90][(i / max(1, library.count)) % 4]
                aspect = max(0.68, min(1.78, a.naturalAspect * jitter))
            } else {
                aspect = aspects[i % aspects.count]
            }
            let styleTarget = Float(i % 8)
            let seed = (styleTarget + 0.35 + Float(i / 8) * 0.07) / 13.7 + Float(i / 8) * (8.0 / 13.7)
            list.append(Item(
                id: "col_\(i)",
                index: i,
                title: title,
                creator: creator,
                category: cat,
                aspectRatio: aspect,
                seed: seed,
                photoIndex: i,
                hasLiveVideo: isVid,
                badge: isVid ? "LIVE" : ""
            ))
        }
        self.allItems = list
    }

    public var visibleItems: [Item] {
        var items = selectedCategory == .all ? allItems : allItems.filter { $0.category == selectedCategory }
        if sortByAspect {
            items.sort { $0.aspectRatio > $1.aspectRatio }
        }
        return items
    }

    public func step(dt: Float, now: CFTimeInterval, device: MTLDevice?) -> Bool {
        var active = false
        if scroll.step(dt: dt) { active = true }
        if hover.step(dt: dt) { active = true }
        if magnification.step(dt: dt, reduceMotion: reduceMotion) { active = true }
        if heroExpandSpring.step(dt: dt) { active = true }
        if heroExpandSpring.position < 0.005 && heroExpandSpring.target < 0.5 {
            expandedItemID = nil
        }

        for key in cardSprings.keys {
            if var s = cardSprings[key] {
                let a = s.x.step(dt: dt)
                let b = s.y.step(dt: dt)
                let c = s.w.step(dt: dt)
                let d = s.h.step(dt: dt)
                cardSprings[key] = s
                if a || b || c || d { active = true }
            }
        }

        if hasActiveVideo, let dev = device, (now - lastVideoUpdate) >= (1.0 / 32.0) {
            lastVideoUpdate = now
            videoPhase += 0.06
            if videoProvider == nil { videoProvider = VideoTextureProvider(device: dev) }
            videoFrameCounter += 1
            if videoFrameCounter % 60 == 0 { videoProvider?.flushCache() }
            if let pb = ShowcaseVideoFixture.makeProcedural420vBuffer(width: 320, height: 180, phase: videoPhase) {
                hoverVideoFrame = videoProvider?.textures(from: pb)
            }
        }

        return active
    }

    public func buildScene(
        ctx: RenderContext,
        rect: CGRect,
        hoveredID: String?,
        focusedID: String?,
        pointerPt: CGPoint?,
        showSwiftUITwin: Bool = false,
        isScrollTestRunning: Bool = false,
        isResizeTestRunning: Bool = false,
        testScrollEnabled: Bool = true,
        testResizeEnabled: Bool = false,
        device: MTLDevice? = nil
    ) {
        let metalW = (showSwiftUITwin && viewMode == .gallery) ? (floor(rect.width * 0.5) - 1) : rect.width
        let area = CGRect(x: rect.minX, y: rect.minY, width: metalW, height: rect.height)
        let pad: CGFloat = (showSwiftUITwin && viewMode == .gallery) ? 12 : 18
        let useTwoRowBar = (viewMode == .gallery) && (area.width - pad * 2 < 780)
        let barH: CGFloat = useTwoRowBar ? 78 : 38
        let barRect = CGRect(x: area.minX + pad, y: area.minY + 4, width: area.width - pad * 2, height: barH)
        lastToolbarRectPt = barRect
        ctx.recordNamedRect("lab6_toolbar", rectPt: barRect)

        let isCompactBar = barRect.width < 520

        // Row 1 Left: Gallery / Million Cells / Calendar 36.5k mode + clean All / Photos / Video filter pills
        var cx = barRect.minX
        for vm in ViewMode.allCases {
            let lbl: String
            if showSwiftUITwin || isCompactBar {
                switch vm {
                case .millionCells: lbl = "1M Sheet"
                case .calendar: lbl = "Calendar"
                case .gallery: lbl = vm.rawValue
                }
            } else {
                lbl = vm.rawValue
            }
            let w = CGFloat(ctx.atlas.measureWidth(text: lbl, role: .semibold, sizePt: 11.5)) + 20
            let r = CGRect(x: cx, y: barRect.minY + 4, width: w, height: 30)
            let id = "lab6_vm_\(vm.rawValue)"
            ctx.eraButton(id: id, rect: r, label: lbl, style: viewMode == vm ? .primary : .glass, isSelected: viewMode == vm, isHovered: hoveredID == id, role: .tab, fontSizePt: 11.5, radiusPt: 15, layer: .glassChrome, zOrder: 60)
            cx += w + 5
        }
        lastModePillsMaxXPt = cx
        if viewMode != .gallery {
            return
        }
        if barRect.width >= 560 && !useTwoRowBar {
            cx += 6
            for cat in Category.allCases {
                let w = CGFloat(ctx.atlas.measureWidth(text: cat.rawValue, role: .medium, sizePt: 11)) + 18
                let r = CGRect(x: cx, y: barRect.minY + 4, width: w, height: 30)
                let id = "lab6_cat_\(cat.rawValue)"
                ctx.eraButton(id: id, rect: r, label: cat.rawValue, style: selectedCategory == cat ? .accent : .glass, isSelected: selectedCategory == cat, isHovered: hoveredID == id, role: .tab, groupID: "lab6_filters", fontSizePt: 11, radiusPt: 15, layer: .glassChrome, zOrder: 60)
                cx += w + 4
            }
        }

        // Row 1 Right: Compare SwiftUI + unified [✓ Scroll] [✓ Resize] [▶ Start 5s Test] (matching Lists!)
        var rightX = barRect.maxX
        let twinW: CGFloat = isCompactBar ? (showSwiftUITwin ? 62 : 76) : (showSwiftUITwin ? 78 : 114)
        let twinLabel = showSwiftUITwin ? "Single" : (isCompactBar ? "SwiftUI" : "Compare SwiftUI")
        let twinR = CGRect(x: rightX - twinW, y: barRect.minY + 4, width: twinW, height: 30)
        ctx.eraButton(id: "btn_toggle_grid_twin", rect: twinR, label: twinLabel, style: showSwiftUITwin ? .accent : .glass, isSelected: showSwiftUITwin, isHovered: hoveredID == "btn_toggle_grid_twin", role: .toggle, fontSizePt: 11, radiusPt: 15, layer: .glassChrome, zOrder: 60)
        rightX = twinR.minX - 6

        let isAnyTestRunning = isScrollTestRunning || isResizeTestRunning
        let runLabel = isAnyTestRunning ? "Stop" : (showSwiftUITwin ? "Test ZeroKit" : "Start 5s Test")
        let runW = ceil(CGFloat(ctx.atlas.measureWidth(text: runLabel, role: .semibold, sizePt: 11))) + 46
        let runBtnR = CGRect(x: rightX - runW, y: barRect.minY + 4, width: runW, height: 30)
        ctx.eraButton(id: "btn_grid_start_test", rect: runBtnR, label: runLabel, symbol: isAnyTestRunning ? "stop.fill" : "play.fill", style: isAnyTestRunning ? .accent : .glass, isSelected: isAnyTestRunning, isHovered: hoveredID == "btn_grid_start_test", accessibilityLabel: isAnyTestRunning ? "Stop ZeroKit 5s test" : "Start ZeroKit 5s test", fontSizePt: 11, radiusPt: 15, layer: .glassChrome, zOrder: 60)
        rightX = runBtnR.minX - 10

        let scrollCbW = ceil(CGFloat(ctx.atlas.measureWidth(text: "Scroll", role: .regular, sizePt: 13.0))) + 24
        let resizeCbW = ceil(CGFloat(ctx.atlas.measureWidth(text: "Resize", role: .regular, sizePt: 13.0))) + 24
        let cbGap: CGFloat = 10
        let cbsFitRow1 = (rightX - (scrollCbW + cbGap + resizeCbW)) >= (cx + 8)

        if cbsFitRow1 {
            // Keep [✓ Scroll] [✓ Resize] right next to [▶ Start 5s Test] on Row 1 (matching Lists!)
            let resizeCbX = rightX - resizeCbW
            let scrollCbX = resizeCbX - scrollCbW - cbGap
            _ = ctx.eraMacCheckbox(id: "btn_grid_opt_scroll", origin: CGPoint(x: scrollCbX, y: barRect.minY + 10), label: "Scroll", state: testScrollEnabled ? .on : .off, layer: .glassChrome, zOrder: 62)
            _ = ctx.eraMacCheckbox(id: "btn_grid_opt_resize", origin: CGPoint(x: resizeCbX, y: barRect.minY + 10), label: "Resize", state: testResizeEnabled ? .on : .off, layer: .glassChrome, zOrder: 62)
            rightX = scrollCbX - 10
        }

        if useTwoRowBar {
            let row2Y = barRect.minY + 44
            var row2Left = barRect.minX
            if cbsFitRow1 {
                // Row 2 Left: All / Photos / Video filter pills (cleanly balanced opposite Thumbnail Size slider!)
                for cat in Category.allCases {
                    let w = CGFloat(ctx.atlas.measureWidth(text: cat.rawValue, role: .medium, sizePt: 11)) + 18
                    let r = CGRect(x: row2Left, y: row2Y, width: w, height: 30)
                    let id = "lab6_cat_\(cat.rawValue)"
                    ctx.eraButton(id: id, rect: r, label: cat.rawValue, style: selectedCategory == cat ? .accent : .glass, isSelected: selectedCategory == cat, isHovered: hoveredID == id, role: .tab, groupID: "lab6_filters", fontSizePt: 11, radiusPt: 15, layer: .glassChrome, zOrder: 60)
                    row2Left += w + 4
                }
                row2Left += 6
            } else {
                // Super-narrow fallback: [✓ Scroll] [✓ Resize] on Row 2 left
                _ = ctx.eraMacCheckbox(id: "btn_grid_opt_scroll", origin: CGPoint(x: barRect.minX, y: row2Y + 6), label: "Scroll", state: testScrollEnabled ? .on : .off, layer: .glassChrome, zOrder: 62)
                _ = ctx.eraMacCheckbox(id: "btn_grid_opt_resize", origin: CGPoint(x: barRect.minX + scrollCbW + cbGap, y: row2Y + 6), label: "Resize", state: testResizeEnabled ? .on : .off, layer: .glassChrome, zOrder: 62)
                row2Left = barRect.minX + scrollCbW + cbGap + resizeCbW + 10
            }
            let sliderW = min(176.0, max(0.0, barRect.maxX - row2Left))
            if sliderW >= 96 {
                let sliderBox = CGRect(x: barRect.maxX - sliderW, y: row2Y, width: sliderW, height: 30)
                ctx.addLiquidGlass(sliderBox, radiusPt: 15, layer: .glassChrome)
                ctx.drawSymbol("square.grid.3x3.fill", centerXPt: Float(sliderBox.minX + 16), centerYPt: Float(sliderBox.midY), pointSize: 10, role: .medium, color: ctx.palette.textMuted, layer: .glassChrome)
                ctx.drawSymbol("square.grid.2x2.fill", centerXPt: Float(sliderBox.maxX - 16), centerYPt: Float(sliderBox.midY), pointSize: 11, role: .medium, color: ctx.palette.textSecondary, layer: .glassChrome)
                let isYosGrid = !ctx.lockModernChrome && ctx.eraProgress < AppleUIEra.identityThreshold && ctx.eraTimeline == .macOS && AppleUIEra.semanticWeights(for: ctx.eraProgress, timeline: .macOS).w14 > 0.45
                let trackH: CGFloat = isYosGrid ? 3 : 4
                let trackR = CGRect(x: sliderBox.minX + 30, y: sliderBox.midY - trackH * 0.5, width: sliderBox.width - 60, height: trackH)
                sizeSliderTrackRect = CGRect(x: trackR.minX - 8, y: sliderBox.minY, width: trackR.width + 16, height: sliderBox.height)
                if isYosGrid {
                    let yosTrack = ctx.palette.isLight ? SIMD4<Float>(0.68, 0.69, 0.72, 1) : SIMD4<Float>(0.48, 0.50, 0.55, 1)
                    ctx.addRect(trackR, radiusPt: 1.5, fill: yosTrack, layer: .glassChrome, bypassStyleTransform: true)
                } else {
                    ctx.addRect(trackR, radiusPt: 2, fill: ctx.palette.borderStrong, layer: .glassChrome)
                }
                let fillW = trackR.width * CGFloat(max(0, min(1, thumbnailSizeNorm)))
                if !isYosGrid {
                    ctx.addRect(CGRect(x: trackR.minX, y: trackR.minY, width: fillW, height: 4), radiusPt: 2, fill: ctx.palette.accent, layer: .glassChrome)
                }
                let knobX = trackR.minX + fillW
                let is1984Grid = ctx.eraProgress < 0.5 && !ctx.lockModernChrome
                if is1984Grid {
                    ctx.addRect(CGRect(x: knobX - 5, y: sliderBox.midY - 7, width: 10, height: 14), radiusPt: 0, fill: SIMD4<Float>(1, 1, 1, 1), border: SIMD4<Float>(0, 0, 0, 1), borderWidthPt: 1.25, layer: .glassChrome, bypassStyleTransform: true)
                } else {
                    ctx.addRect(CGRect(x: knobX - 7, y: sliderBox.midY - 7, width: 14, height: 14), radiusPt: 7, fill: SIMD4<Float>(1, 1, 1, 0.96), border: ctx.palette.borderStrong, borderWidthPt: 0.75, layer: .glassChrome)
                }
                ctx.registerHit(HitRegion(id: "lab6_size_slider", rectPt: sizeSliderTrackRect, zOrder: 62, role: .slider, label: "Thumbnail Size", numericValue: Double(thumbnailSizeNorm), numericRange: 0...1))
            } else {
                sizeSliderTrackRect = .zero
            }
        } else {
            let sliderW = min(176.0, max(0.0, rightX - cx - 8.0))
            if sliderW >= 96 {
                let sliderBox = CGRect(x: rightX - sliderW, y: barRect.minY + 4, width: sliderW, height: 30)
                ctx.addLiquidGlass(sliderBox, radiusPt: 15, layer: .glassChrome)
                ctx.drawSymbol("square.grid.3x3.fill", centerXPt: Float(sliderBox.minX + 16), centerYPt: Float(sliderBox.midY), pointSize: 10, role: .medium, color: ctx.palette.textMuted, layer: .glassChrome)
                ctx.drawSymbol("square.grid.2x2.fill", centerXPt: Float(sliderBox.maxX - 16), centerYPt: Float(sliderBox.midY), pointSize: 11, role: .medium, color: ctx.palette.textSecondary, layer: .glassChrome)
                let isYosGrid = !ctx.lockModernChrome && ctx.eraProgress < AppleUIEra.identityThreshold && ctx.eraTimeline == .macOS && AppleUIEra.semanticWeights(for: ctx.eraProgress, timeline: .macOS).w14 > 0.45
                let trackH: CGFloat = isYosGrid ? 3 : 4
                let trackR = CGRect(x: sliderBox.minX + 30, y: sliderBox.midY - trackH * 0.5, width: sliderBox.width - 60, height: trackH)
                sizeSliderTrackRect = CGRect(x: trackR.minX - 8, y: sliderBox.minY, width: trackR.width + 16, height: sliderBox.height)
                if isYosGrid {
                    let yosTrack = ctx.palette.isLight ? SIMD4<Float>(0.68, 0.69, 0.72, 1) : SIMD4<Float>(0.48, 0.50, 0.55, 1)
                    ctx.addRect(trackR, radiusPt: 1.5, fill: yosTrack, layer: .glassChrome, bypassStyleTransform: true)
                } else {
                    ctx.addRect(trackR, radiusPt: 2, fill: ctx.palette.borderStrong, layer: .glassChrome)
                }
                let fillW = trackR.width * CGFloat(max(0, min(1, thumbnailSizeNorm)))
                if !isYosGrid {
                    ctx.addRect(CGRect(x: trackR.minX, y: trackR.minY, width: fillW, height: 4), radiusPt: 2, fill: ctx.palette.accent, layer: .glassChrome)
                }
                let knobX = trackR.minX + fillW
                let is1984Grid = ctx.eraProgress < 0.5 && !ctx.lockModernChrome
                if is1984Grid {
                    ctx.addRect(CGRect(x: knobX - 5, y: sliderBox.midY - 7, width: 10, height: 14), radiusPt: 0, fill: SIMD4<Float>(1, 1, 1, 1), border: SIMD4<Float>(0, 0, 0, 1), borderWidthPt: 1.25, layer: .glassChrome, bypassStyleTransform: true)
                } else {
                    ctx.addRect(CGRect(x: knobX - 7, y: sliderBox.midY - 7, width: 14, height: 14), radiusPt: 7, fill: SIMD4<Float>(1, 1, 1, 0.96), border: ctx.palette.borderStrong, borderWidthPt: 0.75, layer: .glassChrome)
                }
                ctx.registerHit(HitRegion(id: "lab6_size_slider", rectPt: sizeSliderTrackRect, zOrder: 62, role: .slider, label: "Thumbnail Size", numericValue: Double(thumbnailSizeNorm), numericRange: 0...1))
            } else {
                sizeSliderTrackRect = .zero
            }
        }

        // Compute mixed-aspect Masonry layout targets (full-bleed from y=0 under floating toolbar + NSScrollPocket!)
        // Cached in O(N) only on width/column/filter changes (< 0.15ms for 2,000 items), O(visible) during scroll!
        let topInset = Float(barRect.maxY + 10)
        let gridClip = CGRect(x: area.minX + pad, y: 0, width: area.width - pad * 2, height: max(120, area.maxY - 6))
        // Visually cards scroll all the way to y=0 beneath ScrollEdgePocket & floating Liquid Glass chrome,
        // but hit-testing must stay strictly below the floating toolbar so empty titlebar/toolbar areas
        // always drag the window and scrolled cards behind the pocket never steal hovers or clicks.
        let cardHitClip = CGRect(x: gridClip.minX, y: barRect.maxY, width: gridClip.width, height: max(0, gridClip.maxY - barRect.maxY))
        let maxFitCols = max(2, min(10, Int(floor((Float(gridClip.width) + 10.0) / 86.0))))
        lastMaxFitCols = maxFitCols
        let spanCols = Float(max(1, maxFitCols - 2))
        let cols = max(2, min(maxFitCols, Int(round(Float(maxFitCols) - thumbnailSizeNorm * spanCols))))
        let gap: Float = cols >= 7 ? 8.0 : 12.0
        let colW = max(56, (Float(gridClip.width) - gap * Float(cols - 1)) / Float(cols))
        let widthBucket = Int((gridClip.width * 2.0).rounded())

        if cachedLayoutKey.widthBucket != widthBucket || cachedLayoutKey.cols != cols || cachedLayoutKey.cat != selectedCategory || cachedLayoutKey.sort != sortByAspect || cachedTargetRects.isEmpty {
            let items = visibleItems
            var colHeights = [Float](repeating: topInset, count: cols)
            var nextRects: [(Item, CGRect)] = []
            nextRects.reserveCapacity(items.count)
            let minCardH: Float = cols >= 7 ? 62.0 : 104.0
            let maxCardH: Float = cols >= 7 ? 156.0 : 300.0
            for item in items {
                var bestCol = 0
                for c in 1..<cols where colHeights[c] < colHeights[bestCol] {
                    bestCol = c
                }
                let h = max(minCardH, min(maxCardH, colW / item.aspectRatio))
                let x = Float(gridClip.minX) + Float(bestCol) * (colW + gap)
                let y = colHeights[bestCol]
                colHeights[bestCol] += h + gap
                nextRects.append((item, CGRect(x: CGFloat(x), y: CGFloat(y), width: CGFloat(colW), height: CGFloat(h))))
            }
            cachedTargetRects = nextRects
            cachedTotalContentH = (colHeights.max() ?? 200) + 60
            cachedLayoutKey = (widthBucket, cols, selectedCategory, sortByAspect)
        }

        let totalContentH = cachedTotalContentH
        scroll.updateExtents(content: totalContentH, viewport: Float(gridClip.height))

        // Engage macOS 26/27 NSScrollPocket soft top blur smoothly as masonry cards scroll under the floating toolbar!
        let pocketIntensity = min(1.0, max(0.0, scroll.offset / 28.0))
        if pocketIntensity > 0.002 {
            ctx.setScrollEdgePocket(
                barHeightPt: topInset + (useTwoRowBar ? 14 : 2),
                pocketExtentPt: topInset + (useTwoRowBar ? 30 : 18),
                trailingInsetPt: (showSwiftUITwin && viewMode == .gallery) ? Float(rect.width - metalW) : 0,
                intensity: pocketIntensity
            )
        }

        // Track live window resize cleanly: snap cards 1:1 to window width during drag-resize (0 frame lag!),
        // while keeping juicy 120Hz velocity-preserving spring reflow for filter/density changes!
        let isWidthChanging = lastGridWidth > 1 && abs(gridClip.width - lastGridWidth) > 0.5
        lastGridWidth = gridClip.width

        lastCardRects.removeAll(keepingCapacity: true)
        let expandT = max(0, min(1, heroExpandSpring.position))
        // Keep hovered masonry cards above sibling cards yet strictly underneath ScrollEdgePocket & floating
        // `.glassChrome` toolbars; only let `.promotedCard` sit above chrome during fullscreen Hero Lightbox morph.
        ctx.compositePromotedCardIntoBlurPyramid = (expandT <= 0.005)
        let visMinY = CGFloat(scroll.offset) + gridClip.minY - 220
        let visMaxY = CGFloat(scroll.offset) + gridClip.maxY + 220
        let cardRadius: Float = cols >= 7 ? 8.0 : 14.0
        let showCaptions = colW >= 112.0
        var activeSpringIDs: Set<String> = []
        activeSpringIDs.reserveCapacity(128)

        let applyElasticZoom = (expandT <= 0.005) && magnification.isVisualTransformActive
        // When zoomed inside outer `ctx.withClip(gridClip)`, omit redundant inner `gridClip` so
        // zoom-out (< 1.0×) never shrinks the viewport clip inward and leaves empty edge strips,
        // and pre-compensate `cardHitClip` so zoom-in (> 1.0×) never raises hit areas into the toolbar.
        let cardDrawClip: CGRect? = applyElasticZoom ? nil : gridClip
        let effectiveCardHitClip: CGRect = {
            guard applyElasticZoom else { return cardHitClip }
            let invS = CGFloat(1.0 / max(0.5, magnification.scale))
            let pivX = gridClip.midX
            let pivY = gridClip.midY
            let x0 = pivX + (cardHitClip.minX - pivX) * invS
            let y0 = pivY + (cardHitClip.minY - pivY) * invS
            let x1 = pivX + (cardHitClip.maxX - pivX) * invS
            let y1 = pivY + (cardHitClip.maxY - pivY) * invS
            return CGRect(x: x0, y: y0, width: max(0, x1 - x0), height: max(0, y1 - y0))
        }()
        func emitCards() {
        for (item, contentRect) in cachedTargetRects {
            let isExpanded = (item.id == expandedItemID && expandT > 0.01)
            if !isExpanded && (contentRect.maxY < visMinY || contentRect.minY > visMaxY) {
                continue
            }
            activeSpringIDs.insert(item.id)
            var sp = cardSprings[item.id] ?? CardSprings(
                x: Spring1D.apple(response: 0.34, dampingFraction: 0.84, initial: Float(contentRect.origin.x)),
                y: Spring1D.apple(response: 0.34, dampingFraction: 0.84, initial: Float(contentRect.origin.y)),
                w: Spring1D.apple(response: 0.34, dampingFraction: 0.84, initial: Float(contentRect.width)),
                h: Spring1D.apple(response: 0.34, dampingFraction: 0.84, initial: Float(contentRect.height))
            )
            if !sp.initialized || reduceMotion || isWidthChanging {
                sp.x.snap(to: Float(contentRect.origin.x))
                sp.y.snap(to: Float(contentRect.origin.y))
                sp.w.snap(to: Float(contentRect.width))
                sp.h.snap(to: Float(contentRect.height))
                sp.initialized = true
            } else {
                sp.x.animate(to: Float(contentRect.origin.x))
                sp.y.animate(to: Float(contentRect.origin.y))
                sp.w.animate(to: Float(contentRect.width))
                sp.h.animate(to: Float(contentRect.height))
            }
            cardSprings[item.id] = sp

            let screenRect = CGRect(
                x: CGFloat(sp.x.position),
                y: CGFloat(sp.y.position - scroll.offset),
                width: CGFloat(max(20, sp.w.position)),
                height: CGFloat(max(20, sp.h.position))
            )
            lastCardRects[item.id] = screenRect

            // Skip drawing the expanded hero card inside the grid (it renders on .promotedCard/.overlay!)
            if isExpanded {
                heroOriginRectPt = screenRect
                continue
            }

            if screenRect.maxY < gridClip.minY - 60 || screenRect.minY > gridClip.maxY + 60 { continue }

            let hAmt = hover.hoverAmount(for: item.id)
            let tilt = hover.tiltNorm(for: item.id)
            let isPromoted = hAmt > 0.05 && expandT <= 0.005
            let layer: RenderLayer = isPromoted ? .promotedCard : .cards
            let useLiveVid = item.hasLiveVideo && hAmt > 0.08 ? hoverVideoFrame : nil
            let photoTex = useLiveVid == nil ? ShowcasePhotoLibrary.shared.texture(at: item.photoIndex, device: device) : nil
            let dim: Float = expandT > 0.02 ? (1.0 - expandT * 0.55) : 1.0

            let effEra: Float = ctx.lockModernChrome ? AppleUIEra.maxProgress : ctx.eraProgress
            let sw = AppleUIEra.semanticWeights(for: effEra, timeline: ctx.eraTimeline)
            let w84 = sw.w84
            let w97 = sw.w97
            let wClassic = w84 + w97
            let wHud = sw.w01 + sw.w07 + sw.w12 // Aqua & Snow Leopard: authentic iPhoto / Quick Look smoked HUD caption bar
            let wScrim = sw.w14 + sw.w26        // Yosemite & 2026: clean transparent-to-dark editorial gradient scrim

            ctx.addCard(
                screenRect,
                radiusPt: cardRadius,
                border: SIMD4<Float>(1, 1, 1, isPromoted ? 0.34 : 0.14),
                borderWidthPt: isPromoted ? 1.0 : 0.65,
                hoverAmount: hAmt,
                tiltNorm: tilt,
                maxTiltRad: 0.115,
                liftScale: 1.0 + hAmt * 0.045,
                shadowStrength: cols >= 7 ? 0.55 : 1.0,
                rgbaTexture: photoTex,
                videoFrame: useLiveVid,
                proceduralSeed: (useLiveVid == nil && photoTex == nil) ? item.seed : nil,
                captionBlurHeightPt: (showCaptions && wScrim > 0.01) ? Float(68 + hAmt * 32) * wScrim : 0,
                scrimStrength: (showCaptions && wScrim > 0.01) ? 0.94 * wScrim : 0,
                opacity: dim,
                clipPt: cardDrawClip,
                layer: layer
            )

            // 3D-projected corner capability badge + hover title riding in lockstep with tilted card!
            let topLeft = RenderContext.projectCardLocalPoint(
                localNorm: SIMD2<Float>(0.05, 0.07),
                cardRectPt: screenRect,
                liftScale: 1.0 + hAmt * 0.045,
                hoverAmount: hAmt,
                tiltNorm: tilt,
                maxTiltRad: 0.115
            )

            if item.hasLiveVideo {
                let badgeD: CGFloat = cols >= 7 ? 16 : 22
                let playCircle = CGRect(x: topLeft.x, y: topLeft.y, width: badgeD, height: badgeD)
                let pLayer: RenderLayer = isPromoted ? .promotedCard : .cardOverlays
                ctx.withLockedModernChrome {
                    let badgeFill = SIMD4<Float>(1, 1, 1, 1) * w84
                        + SIMD4<Float>(0.86, 0.86, 0.88, 0.96) * w97
                        + SIMD4<Float>(0, 0, 0, 0.50) * (1.0 - wClassic)
                    let badgeBord = SIMD4<Float>(0, 0, 0, 1) * wClassic
                        + SIMD4<Float>(1, 1, 1, 0.30) * (1.0 - wClassic)
                    let symCol = SIMD4<Float>(0, 0, 0, 1) * wClassic
                        + SIMD4<Float>(1, 1, 1, 0.96) * (1.0 - wClassic)
                    ctx.addRect(playCircle, radiusPt: Float(badgeD * 0.5) * (1.0 - w84), fill: badgeFill, border: badgeBord, borderWidthPt: wClassic > 0.5 ? 1.0 : 0.65, clipPt: cardDrawClip, layer: pLayer, bypassStyleTransform: true)
                    ctx.drawSymbol("play.fill", centerXPt: Float(playCircle.midX + 0.6), centerYPt: Float(playCircle.midY), pointSize: cols >= 7 ? 7 : 9, role: .semibold, color: symCol, clipPt: cardDrawClip, layer: pLayer)
                }
            }

            if showCaptions {
                let titleLayer: RenderLayer = isPromoted ? .promotedCard : .cardOverlays
                let capClip = applyElasticZoom ? screenRect : gridClip.intersection(screenRect)
                let morphedCardR = AppleUIEra.morphRadius(cardRadius, rectPt: screenRect, eraProgress: effEra, timeline: ctx.eraTimeline)
                let padR = CGFloat(morphedCardR)
                ctx.withLockedModernChrome {
                    // 1984 System 1 (1-bit white band) + 1997 Platinum (beveled grey band)
                    if wClassic > 0.01 {
                        let capH: CGFloat = 44
                        let bandClip = capClip.intersection(CGRect(x: screenRect.minX, y: screenRect.maxY - capH, width: screenRect.width, height: capH))
                        let capR = CGRect(x: screenRect.minX, y: screenRect.maxY - capH - padR, width: screenRect.width, height: capH + padR)
                        let invC = 1.0 / wClassic
                        let c84 = w84 * invC, c97 = w97 * invC
                        let bgTop = SIMD4<Float>(1, 1, 1, 1) * c84 + SIMD4<Float>(0.88, 0.88, 0.90, 1) * c97
                        let bgBot = SIMD4<Float>(1, 1, 1, 1) * c84 + SIMD4<Float>(0.82, 0.82, 0.85, 1) * c97
                        let bord = SIMD4<Float>(0, 0, 0, 1) * c84 + SIMD4<Float>(0.25, 0.25, 0.28, 1) * c97
                        ctx.addRect(capR, radiusPt: morphedCardR, fill: bgTop, fillBottom: bgBot, border: bord, borderWidthPt: 1.0, opacity: dim * wClassic, clipPt: bandClip, layer: titleLayer, bypassStyleTransform: true)
                        ctx.addRect(CGRect(x: screenRect.minX, y: screenRect.maxY - capH, width: screenRect.width, height: 1), fill: bord, opacity: dim * wClassic, clipPt: capClip, layer: titleLayer, bypassStyleTransform: true)
                        if w97 > 0.01 {
                            ctx.addRect(CGRect(x: screenRect.minX + 1, y: screenRect.maxY - capH + 1, width: max(0, screenRect.width - 2), height: 1), fill: SIMD4(1, 1, 1, 0.92), opacity: dim * w97, clipPt: capClip, layer: titleLayer, bypassStyleTransform: true)
                        }
                    }

                    // 2001 Aqua & 2009 Snow Leopard: authentic iPhoto / Quick Look dark smoked HUD caption bar!
                    if wHud > 0.01 {
                        let hudH: CGFloat = 48
                        let bandClip = capClip.intersection(CGRect(x: screenRect.minX, y: screenRect.maxY - hudH, width: screenRect.width, height: hudH))
                        let hudR = CGRect(x: screenRect.minX, y: screenRect.maxY - hudH - padR, width: screenRect.width, height: hudH + padR)
                        ctx.addRect(
                            hudR,
                            radiusPt: morphedCardR,
                            fill: SIMD4<Float>(0.08, 0.09, 0.12, 0.72),
                            fillBottom: SIMD4<Float>(0.03, 0.035, 0.05, 0.88),
                            opacity: dim * wHud,
                            clipPt: bandClip,
                            layer: titleLayer,
                            bypassStyleTransform: true
                        )
                        ctx.addRect(
                            CGRect(x: screenRect.minX, y: screenRect.maxY - hudH, width: screenRect.width, height: 1),
                            fill: SIMD4<Float>(1, 1, 1, 0.26),
                            opacity: dim * wHud,
                            clipPt: capClip,
                            layer: titleLayer,
                            bypassStyleTransform: true
                        )
                    }

                    // 2014 Yosemite & 2026 Liquid Glass: clean transparent-to-dark editorial gradient scrim (NEVER white fog!)
                    if wScrim > 0.01 {
                        let scrimH: CGFloat = 68
                        let scrimR = CGRect(x: screenRect.minX, y: screenRect.maxY - scrimH, width: screenRect.width, height: scrimH)
                        ctx.addRect(
                            scrimR,
                            radiusPt: max(0, morphedCardR - 1),
                            fill: SIMD4<Float>(0.02, 0.025, 0.04, 0.0),
                            fillBottom: SIMD4<Float>(0.02, 0.025, 0.04, 0.84),
                            opacity: dim * wScrim,
                            clipPt: capClip,
                            layer: titleLayer,
                            bypassStyleTransform: true
                        )
                    }

                    let titleCol = SIMD4<Float>(0, 0, 0, 1) * wClassic + SIMD4<Float>(1, 1, 1, 0.98) * (1.0 - wClassic)
                    let subCol = SIMD4<Float>(0.15, 0.15, 0.18, 1) * wClassic + SIMD4<Float>(1, 1, 1, 0.84) * (1.0 - wClassic)
                    let subAlpha = dim * (wClassic + (1.0 - wClassic) * (0.78 + 0.22 * hAmt))
                    let padX: CGFloat = wClassic > 0.5 ? 10 : 12
                    ctx.drawText(item.title, xPt: Float(screenRect.minX + padX), yPt: Float(screenRect.maxY - 38), role: .semibold, sizePt: wClassic > 0.5 ? 12.5 : 13, color: titleCol, opacity: dim, maxWidthPt: screenRect.width - padX * 2, clipPt: capClip, layer: titleLayer)
                    ctx.drawText(item.creator, xPt: Float(screenRect.minX + padX), yPt: Float(screenRect.maxY - 20), role: .regular, sizePt: wClassic > 0.5 ? 10.5 : 11, color: subCol, opacity: subAlpha, maxWidthPt: screenRect.width - padX * 2, clipPt: capClip, layer: titleLayer)
                }
            }

            if screenRect.maxY > effectiveCardHitClip.minY {
                ctx.registerHit(HitRegion(
                    id: item.id,
                    rectPt: screenRect,
                    clipRectPt: effectiveCardHitClip,
                    zOrder: isPromoted ? 28 : 8,
                    role: .card,
                    label: "\(item.title) by \(item.creator)",
                    groupID: "lab6_masonry"
                ))
            }
        }
        }
        if applyElasticZoom {
            ctx.withClip(gridClip) {
                ctx.withElasticMagnification(magnification, in: gridClip) {
                    emitCards()
                }
            }
        } else {
            emitCards()
        }
        if cardSprings.count > activeSpringIDs.count + 64 {
            cardSprings = cardSprings.filter { activeSpringIDs.contains($0.key) }
        }

        ctx.scrollbar(
            id: "sb_lab6_grid",
            trackRect: CGRect(x: gridClip.maxX - 9, y: barRect.maxY + 6, width: 7, height: max(24, rect.maxY - barRect.maxY - 64)),
            contentExtent: totalContentH,
            viewportExtent: Float(gridClip.height),
            scrollOffset: scroll.offset,
            isHovered: hoveredID == "sb_lab6_grid",
            layer: .overlay
        )

        // Catch-It-Mid-Air Shared-Element Hero Morph!
        if let eid = expandedItemID,
           let item = allItems.first(where: { $0.id == eid }),
           expandT > 0.005 {
            // Scrim (clicking anywhere outside dismisses mid-flight!)
            ctx.addRect(rect, fill: SIMD4<Float>(0.02, 0.025, 0.04, 0.62 * expandT), layer: .promotedCard)
            ctx.registerHit(HitRegion(id: "lab6_hero_backdrop", rectPt: rect, zOrder: 70, role: .button, label: "Dismiss Hero Preview"))

            let targetW = min(840, rect.width - 96)
            let targetH = min(520, rect.height - 92)
            let targetRect = CGRect(
                x: rect.midX - targetW * 0.5,
                y: rect.midY - targetH * 0.5 - 8,
                width: targetW,
                height: targetH
            )
            let orig = heroOriginRectPt.width > 10 ? heroOriginRectPt : targetRect
            let curRect = CGRect(
                x: orig.origin.x + (targetRect.origin.x - orig.origin.x) * CGFloat(expandT),
                y: orig.origin.y + (targetRect.origin.y - orig.origin.y) * CGFloat(expandT),
                width: orig.width + (targetRect.width - orig.width) * CGFloat(expandT),
                height: orig.height + (targetRect.height - orig.height) * CGFloat(expandT)
            )
            let curRadius: Float = 16 + 10 * expandT

            let heroTex = item.hasLiveVideo ? nil : ShowcasePhotoLibrary.shared.texture(at: item.photoIndex, device: device)
            ctx.addCard(
                curRect,
                radiusPt: curRadius,
                border: SIMD4<Float>(1, 1, 1, 0.28),
                borderWidthPt: 1.0,
                hoverAmount: 0.35 * expandT,
                shadowStrength: 1.35,
                rgbaTexture: heroTex,
                videoFrame: item.hasLiveVideo ? hoverVideoFrame : nil,
                proceduralSeed: (item.hasLiveVideo || heroTex != nil) ? nil : item.seed,
                captionBlurHeightPt: 96,
                scrimStrength: 0.72,
                layer: .promotedCard
            )
            // Register hero card above scrim (zOrder 80 > 70) so clicking the card itself never accidentally dismisses it
            ctx.registerHit(HitRegion(id: "lab6_hero_card", rectPt: curRect, zOrder: 80, role: .group, label: item.title))

            // Floating Liquid Glass Hero Action Bar (fades in as hero lands)
            if expandT > 0.25 {
                let uiAlpha = min(1.0, (expandT - 0.25) / 0.55)
                ctx.drawText(item.title, xPt: Float(curRect.minX + 24), yPt: Float(curRect.maxY - 78), role: .bold, sizePt: 22, color: SIMD4<Float>(1, 1, 1, 0.98), opacity: uiAlpha, layer: .overlay)
                ctx.drawText("\(item.creator) · Click outside or press Esc to return", xPt: Float(curRect.minX + 24), yPt: Float(curRect.maxY - 48), role: .medium, sizePt: 12.5, color: SIMD4<Float>(1, 1, 1, 0.78), opacity: uiAlpha, layer: .overlay)

                let isFav = favoritedIDs.contains(item.id)
                let closeBtn = CGRect(x: curRect.maxX - 48, y: curRect.minY + 16, width: 32, height: 32)
                let playBtn = CGRect(x: curRect.maxX - 144, y: curRect.maxY - 58, width: 124, height: 36)
                let favBtn = CGRect(x: playBtn.minX - 116, y: curRect.maxY - 58, width: 106, height: 36)

                // Draw crisp translucent overlay pills directly over the hero card (never .glass on .overlay,
                // which would sample pre-hero sceneTex thumbnails behind the lightbox!)
                let closeHov = hoveredID == "lab6_hero_close"
                ctx.addRect(closeBtn, radiusPt: 16, fill: SIMD4<Float>(0.08, 0.09, 0.12, closeHov ? 0.72 : 0.52), border: SIMD4<Float>(1, 1, 1, closeHov ? 0.42 : 0.24), borderWidthPt: 0.75, opacity: uiAlpha, layer: .overlay, bypassStyleTransform: true)
                ctx.drawSymbol("xmark", centerXPt: Float(closeBtn.midX), centerYPt: Float(closeBtn.midY), pointSize: 13, role: .semibold, color: SIMD4<Float>(1, 1, 1, 0.96 * uiAlpha), layer: .overlay)
                ctx.registerHit(HitRegion(id: "lab6_hero_close", rectPt: closeBtn, zOrder: 120, role: .button, label: "Close Lightbox"))

                let favHov = hoveredID == "lab6_hero_fav"
                let favFill = isFav
                    ? SIMD4<Float>(0.92, 0.22, 0.34, favHov ? 0.92 : 0.82)
                    : SIMD4<Float>(0.08, 0.09, 0.12, favHov ? 0.72 : 0.52)
                let favBorder = isFav ? SIMD4<Float>(1, 0.65, 0.72, 0.48) : SIMD4<Float>(1, 1, 1, favHov ? 0.42 : 0.24)
                ctx.addRect(favBtn, radiusPt: 18, fill: favFill, border: favBorder, borderWidthPt: 0.75, opacity: uiAlpha, layer: .overlay, bypassStyleTransform: true)
                let favLbl = isFav ? "Saved" : "Save"
                let favTW = Float(ctx.atlas.measureWidth(text: favLbl, role: .semibold, sizePt: 12))
                let favTotalW = 14 + 6 + favTW
                let favStartX = Float(favBtn.midX) - favTotalW * 0.5
                ctx.drawSymbol(isFav ? "heart.fill" : "heart", centerXPt: favStartX + 7, centerYPt: Float(favBtn.midY), pointSize: 12.5, role: .semibold, color: SIMD4<Float>(1, 1, 1, 0.98 * uiAlpha), layer: .overlay)
                ctx.drawText(favLbl, xPt: favStartX + 20, yPt: Float(favBtn.midY - 7.5), role: .semibold, sizePt: 12, color: SIMD4<Float>(1, 1, 1, 0.98 * uiAlpha), layer: .overlay)
                ctx.registerHit(HitRegion(id: "lab6_hero_fav", rectPt: favBtn, zOrder: 120, role: .button, label: favLbl, isSelected: isFav))

                let throwHov = hoveredID == "lab6_hero_throw"
                ctx.addRect(playBtn, radiusPt: 18, fill: SIMD4<Float>(1, 1, 1, throwHov ? 0.98 : 0.92), border: SIMD4<Float>(0, 0, 0, 0.08), borderWidthPt: 0.5, opacity: uiAlpha, layer: .overlay, bypassStyleTransform: true)
                let thLbl = "Throw Back"
                let thTW = Float(ctx.atlas.measureWidth(text: thLbl, role: .semibold, sizePt: 12))
                let thTotalW = 14 + 6 + thTW
                let thStartX = Float(playBtn.midX) - thTotalW * 0.5
                ctx.drawSymbol("arrow.down.right.and.arrow.up.left", centerXPt: thStartX + 7, centerYPt: Float(playBtn.midY), pointSize: 11.5, role: .semibold, color: SIMD4<Float>(0.06, 0.07, 0.09, 0.96 * uiAlpha), layer: .overlay)
                ctx.drawText(thLbl, xPt: thStartX + 20, yPt: Float(playBtn.midY - 7.5), role: .semibold, sizePt: 12, color: SIMD4<Float>(0.06, 0.07, 0.09, 0.96 * uiAlpha), layer: .overlay)
                ctx.registerHit(HitRegion(id: "lab6_hero_throw", rectPt: playBtn, zOrder: 120, role: .button, label: "Throw Back"))
            }
        }
    }

    public func handleAction(id: String) -> Bool {
        if id.hasPrefix("lab6_vm_") {
            let raw = String(id.dropFirst("lab6_vm_".count))
            if let vm = ViewMode(rawValue: raw) {
                viewMode = vm
                return true
            }
        }
        if id.hasPrefix("lab6_cat_") {
            let raw = String(id.dropFirst("lab6_cat_".count))
            if let cat = Category(rawValue: raw) {
                selectedCategory = cat
                scroll.animateTo(0)
                return true
            }
        }
        switch id {
        case "lab6_toggle_sort":
            sortByAspect.toggle()
            return true
        case "lab6_hero_card":
            return true
        case "lab6_hero_backdrop", "lab6_hero_close", "lab6_hero_throw":
            if reduceMotion { heroExpandSpring.snap(to: 0) }
            else { heroExpandSpring.animate(to: 0, impulseVelocity: -2.4) }
            return true
        case "lab6_hero_fav":
            if let eid = expandedItemID {
                if favoritedIDs.contains(eid) { favoritedIDs.remove(eid) } else { favoritedIDs.insert(eid) }
            }
            return true
        default:
            if id.hasPrefix("col_") {
                magnification.reset()
                if expandedItemID == id && heroExpandSpring.target > 0.5 {
                    if reduceMotion { heroExpandSpring.snap(to: 0) } else { heroExpandSpring.animate(to: 0) }
                } else {
                    expandedItemID = id
                    heroOriginRectPt = lastCardRects[id] ?? .zero
                    if reduceMotion { heroExpandSpring.snap(to: 1.0) }
                    else { heroExpandSpring.animate(to: 1.0, impulseVelocity: 1.8) }
                }
                return true
            }
            return false
        }
    }

    public func handlePointerDown(pointPt: CGPoint) -> Bool {
        guard viewMode == .gallery else { return false }
        if sizeSliderTrackRect.contains(pointPt) {
            isDraggingSizeSlider = true
            updateSlider(at: pointPt)
            return true
        }
        return false
    }

    public func handlePointerDrag(pointPt: CGPoint) {
        if isDraggingSizeSlider {
            updateSlider(at: pointPt)
        }
    }

    public func handlePointerUp() {
        isDraggingSizeSlider = false
    }

    private func updateSlider(at pointPt: CGPoint) {
        let usable = sizeSliderTrackRect.insetBy(dx: 8, dy: 0)
        let frac = Float((pointPt.x - usable.minX) / max(1, usable.width))
        thumbnailSizeNorm = max(0, min(1, frac))
    }

    public func handlePinch(magnificationDelta: Float, phase: NSEvent.Phase, pointerPt: CGPoint? = nil) {
        guard viewMode == .gallery else {
            magnification.reset()
            return
        }
        guard expandedItemID == nil && heroExpandSpring.position <= 0.005 else {
            magnification.reset()
            return
        }
        let maxCols = max(2, min(10, lastMaxFitCols))
        let spanCols = Float(max(1, maxCols - 2))
        let began = phase == .began
        let ended = phase == .ended || phase == .cancelled
        let steps = magnification.handlePinch(
            magnificationDelta: magnificationDelta,
            began: began,
            ended: ended,
            anchorPt: pointerPt,
            reduceMotion: reduceMotion,
            onStep: { dir in
                let curCols = max(2, min(maxCols, Int(round(Float(maxCols) - self.thumbnailSizeNorm * spanCols))))
                let nextCols = curCols - dir
                guard nextCols >= 2 && nextCols <= maxCols && nextCols != curCols else {
                    return false
                }
                self.thumbnailSizeNorm = max(0, min(1, Float(maxCols - nextCols) / spanCols))
                return true
            }
        )
        if steps.contains(where: { $0.didStep }) {
            // Reflow moves cards out from under a stationary trackpad pointer; drop stale hover
            // so a previously hovered live-video card cannot keep the display link pinned at 30 Hz.
            handleHover(id: nil, pointerPt: nil)
            if steps.contains(where: { $0.didStep && $0.shouldTriggerHaptic }) {
                NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .default)
            }
        }
    }

    public func handleHover(id: String?, pointerPt: CGPoint?) {
        hoveredID = id
        hover.update(hoveredID: id, pointerPt: pointerPt, cardRects: lastCardRects)
    }

    public func handleEscape() -> Bool {
        if expandedItemID != nil && heroExpandSpring.target > 0.5 {
            heroExpandSpring.animate(to: 0, impulseVelocity: -2.2)
            return true
        }
        return false
    }
}
