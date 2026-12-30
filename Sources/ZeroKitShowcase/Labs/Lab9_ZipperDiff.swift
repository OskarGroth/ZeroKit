import AppKit
import Foundation
@_spi(ZeroKitGPU) import ZeroKitCore
import ZeroKitUI
import ZeroKitMac
import simd

/// Lab 9 — Zipper: The Living Code Diff
///
/// Destroys paired `NSTextView` editors + synchronized `NSScrollView`s + static Xcode Diff:
/// - Two syntax-highlighted Swift/MSL source files sit side-by-side connected by luminous
///   Mode-5 GPU analytical cubic Bezier ribbons (zero CPU triangle tessellation).
/// - Grab the center zipper handle (or click `Zip to Unified` / press Space) and a single
///   velocity-preserving `Spring1D` smoothly zips the two files into a unified diff and back!
/// - Click `Accept Hunk` on any hunk to merge it live into the original file with instant reflow.
@MainActor
public final class ZipperDiffLab {
    public enum LineKind: Sendable {
        case context
        case deleted
        case inserted
    }

    public struct DiffHunk: Sendable {
        public let id: String
        public let title: String
        public let originalLeftLines: [String]
        public var leftLines: [String]
        public let rightLines: [String]
        public var accepted: Bool = false

        public init(id: String, title: String, leftLines: [String], rightLines: [String], accepted: Bool = false) {
            self.id = id
            self.title = title
            self.originalLeftLines = leftLines
            self.leftLines = leftLines
            self.rightLines = rightLines
            self.accepted = accepted
        }
    }

    public var hunks: [DiffHunk]
    public var zipSpring = Spring1D.apple(response: 0.44, dampingFraction: 0.84, initial: 0) // 0 = Split, 1 = Unified
    public var scroll = ScrollAxisState()
    private var isDraggingZipper = false
    private var dragStartX: Float = 0
    private var dragStartZipT: Float = 0
    private var stageRectPt: CGRect = .zero
    private var lastHandleRectPt: CGRect = .zero

    public init() {
        self.hunks = [
            DiffHunk(
                id: "hunk_0",
                title: "Context: Pipeline Header",
                leftLines: [
                    "struct MetalCardSurface {",
                    "    let cornerRadius: CGFloat = 16"
                ],
                rightLines: [
                    "struct MetalCardSurface {",
                    "    let cornerRadius: CGFloat = 16"
                ]
            ),
            DiffHunk(
                id: "hunk_0b",
                title: "Hunk 0 · Render Path Comment",
                leftLines: [
                    "    // Old AppKit / SwiftUI view-per-card path"
                ],
                rightLines: [
                    "    // ZeroKit pure-Metal instanced card path"
                ]
            ),
            DiffHunk(
                id: "hunk_1",
                title: "Hunk 1 · Eliminate Affine 3D Bend",
                leftLines: [
                    "    // Pre-dividing by clipW breaks GPU 1/w UV interpolation!",
                    "    let ndc = (projected / resolution) * 2.0 - 1.0",
                    "    out.position = float4(ndc, 0.0, 1.0)"
                ],
                rightLines: [
                    "    // Homogeneous clipW preserves true perspective-correct UVs",
                    "    let clipW = max(focal - p3.z, 200.0) / focal",
                    "    let ndc = ((center + p3.xy / clipW) / resolution) * 2.0 - 1.0",
                    "    out.position = float4(ndc * clipW, 0.0, clipW) // < 0.75px zero bend"
                ]
            ),
            DiffHunk(
                id: "hunk_2",
                title: "Context: Pass 1 Blur Pyramid",
                leftLines: [
                    "    // Scissored Dual-Kawase blur pyramid",
                    "    let bands = RenderContext.mergedGlassBands(rects, maxBands: 6)"
                ],
                rightLines: [
                    "    // Scissored Dual-Kawase blur pyramid",
                    "    let bands = RenderContext.mergedGlassBands(rects, maxBands: 6)"
                ]
            ),
            DiffHunk(
                id: "hunk_3",
                title: "Hunk 2 · Synchronous Live Resize + 0Hz Idle",
                leftLines: [
                    "    // Legacy MTKView: continuous 60fps drain & resize stretch",
                    "    mtkView.preferredFramesPerSecond = 60",
                    "    mtkView.isPaused = false"
                ],
                rightLines: [
                    "    // ZeroKit: atomic presentsWithTransaction + 0Hz idle suspend",
                    "    metalLayer.presentsWithTransaction = true",
                    "    cmdBuf.commit(); cmdBuf.waitUntilScheduled(); drawable.present()",
                    "    if !needsFrame && idle >= 1.2 { displayLink.isPaused = true }"
                ]
            ),
            DiffHunk(
                id: "hunk_4",
                title: "Context: End of Frame",
                leftLines: [
                    "    return RenderScene(layers: layers, hitRegions: hits)",
                    "}"
                ],
                rightLines: [
                    "    return RenderScene(layers: layers, hitRegions: hits)",
                    "}"
                ]
            )
        ]
    }

    private func isChanged(_ hunk: DiffHunk) -> Bool {
        !hunk.accepted && hunk.leftLines != hunk.rightLines
    }

    public func step(dt: Float) -> Bool {
        var active = false
        if zipSpring.step(dt: dt) { active = true }
        if scroll.step(dt: dt) { active = true }
        return active
    }

    public func buildScene(ctx: RenderContext, rect: CGRect, hoveredID: String?) {
        let pad: CGFloat = 18
        let bar = CGRect(x: rect.minX + pad, y: rect.minY + 4, width: rect.width - pad * 2, height: 38)
        let zipT = max(0, min(1, zipSpring.position))

        ctx.drawText("Zipper — Interactive Code Diff", xPt: Float(bar.minX), yPt: Float(bar.minY + 2), role: .semibold, sizePt: 14, color: ctx.palette.textPrimary)
        ctx.drawText("Drag the center handle or press Space to morph Split ↔ Unified at 120Hz.", xPt: Float(bar.minX), yPt: Float(bar.minY + 21), role: .regular, sizePt: 11.5, color: ctx.palette.textSecondary, maxWidthPt: max(120, bar.width - 310))

        let zipBtn = CGRect(x: bar.maxX - 286, y: bar.minY + 4, width: 148, height: 30)
        let resetBtn = CGRect(x: bar.maxX - 130, y: bar.minY + 4, width: 130, height: 30)
        ctx.eraButton(id: "lab9_toggle_zip", rect: zipBtn, label: zipSpring.target > 0.5 ? "Unzip to Split" : "Zip to Unified", symbol: "rectangle.compress.vertical", style: .primary, isHovered: hoveredID == "lab9_toggle_zip", fontSizePt: 11.5, radiusPt: 15, zOrder: 40)
        ctx.eraButton(id: "lab9_reset_hunks", rect: resetBtn, label: "Reset Hunks", symbol: "arrow.counterclockwise", style: .subtle, isHovered: hoveredID == "lab9_reset_hunks", fontSizePt: 11.5, radiusPt: 15, zOrder: 40)

        let stage = CGRect(x: rect.minX + pad, y: bar.maxY + 10, width: rect.width - pad * 2, height: max(200, rect.maxY - bar.maxY - 58))
        stageRectPt = stage
        ctx.recordNamedRect("lab9_stage", rectPt: stage)

        // Pane geometry: in Split mode (zipT=0) two panes flank a 92pt Bezier ribbon gutter;
        // as zipT -> 1 the gutter closes smoothly to 0pt while both panes converge into a single unified diff!
        let splitPaneW = (stage.width - 92.0) * 0.5
        let unifiedW = min(stage.width - 36, 980)
        let unifiedX = stage.midX - unifiedW * 0.5

        let leftW = splitPaneW + (unifiedW - splitPaneW) * CGFloat(zipT)
        let leftX: CGFloat
        let rightX: CGFloat
        if zipT < 0.65 {
            let phase = CGFloat(zipT / 0.65)
            let curGutter = CGFloat(92.0) * (1.0 - phase)
            let curPaneW = (stage.width - curGutter) * 0.5
            leftX = stage.minX
            rightX = stage.minX + curPaneW + curGutter
        } else {
            let phase = CGFloat((zipT - 0.65) / 0.35)
            let midW = stage.width * 0.5
            leftX = stage.minX + (unifiedX - stage.minX) * phase
            rightX = (stage.minX + midW) + (unifiedX - (stage.minX + midW)) * phase
        }
        let drawLeftW = (zipT < 0.65) ? ((stage.width - CGFloat(92.0) * (1.0 - CGFloat(zipT / 0.65))) * 0.5) : leftW
        let drawRightW = drawLeftW

        // Pane containers
        let leftPane = CGRect(x: leftX, y: stage.minY, width: drawLeftW, height: stage.height)
        let rightPane = CGRect(x: rightX, y: stage.minY, width: drawRightW, height: stage.height)
        let ribbonW = max(0, rightPane.minX - leftPane.maxX)
        ctx.addRect(leftPane, radiusPt: 14, fill: ctx.palette.surface, border: ctx.palette.borderStrong, borderWidthPt: 0.75, clipPt: stage)
        if zipT < 0.96 {
            ctx.addRect(rightPane, radiusPt: 14, fill: ctx.palette.surface, border: ctx.palette.borderStrong, borderWidthPt: 0.75, opacity: 1.0 - zipT, clipPt: stage)
        }

        // Pane headers
        let headerH: Float = 32
        ctx.drawText(zipT > 0.65 ? "Unified Diff · ZeroKitShaders.swift" : "Before (AppKit / SwiftUI)", xPt: Float(leftPane.minX + 14), yPt: Float(leftPane.minY + 9), role: .semibold, sizePt: 12, color: ctx.palette.textSecondary)
        if zipT < 0.75 {
            ctx.drawText("After (ZeroKit Metal)", xPt: Float(rightPane.minX + 14), yPt: Float(rightPane.minY + 9), role: .semibold, sizePt: 12, color: ctx.palette.good, opacity: 1.0 - zipT * 1.3)
        }

        let codeClip = CGRect(x: stage.minX, y: stage.minY + CGFloat(headerH), width: stage.width, height: stage.height - CGFloat(headerH))
        let lh: Float = 24
        var splitLeftY: Float = 12
        var splitRightY: Float = 12
        var unifiedY: Float = 12

        let delBg = SIMD4<Float>(0.92, 0.24, 0.30, ctx.palette.isLight ? 0.14 : 0.22)
        let insBg = SIMD4<Float>(0.18, 0.78, 0.44, ctx.palette.isLight ? 0.14 : 0.22)
        let insRim = SIMD4<Float>(0.26, 0.88, 0.54, 0.90)

        let gutterRect = CGRect(x: leftPane.maxX, y: codeClip.minY, width: max(0, rightPane.minX - leftPane.maxX), height: codeClip.height)

        for hunk in hunks {
            let changed = isChanged(hunk)
            let leftStartSplit = splitLeftY
            let rightStartSplit = splitRightY
            let leftBlockH = Float(hunk.leftLines.count) * lh
            let rightBlockH = Float(hunk.rightLines.count) * lh

            let unifiedDelStart = unifiedY
            let unifiedInsStart = changed ? (unifiedY + leftBlockH) : unifiedY

            let leftDrawStart = leftStartSplit + (unifiedDelStart - leftStartSplit) * zipT
            let rightDrawStart = rightStartSplit + (unifiedInsStart - rightStartSplit) * zipT

            // Mode-5 GPU Cubic Bezier Ribbon connecting Left Hunk -> Right Hunk!
            if changed && ribbonW > 2.0 {
                let ribbonBounds = CGRect(x: gutterRect.minX, y: codeClip.minY, width: gutterRect.width, height: codeClip.height)
                ctx.addBezierRibbon(
                    in: ribbonBounds,
                    leftY0Pt: Float(codeClip.minY) + leftDrawStart - scroll.offset,
                    leftY1Pt: Float(codeClip.minY) + leftDrawStart + leftBlockH - scroll.offset,
                    rightY0Pt: Float(codeClip.minY) + rightDrawStart - scroll.offset,
                    rightY1Pt: Float(codeClip.minY) + rightDrawStart + rightBlockH - scroll.offset,
                    fill: SIMD4<Float>(0.20, 0.82, 0.52, 0.36),
                    rim: insRim,
                    opacity: max(0, 1.0 - zipT * 1.4),
                    clipPt: codeClip,
                    layer: .baseChrome
                )
            }

            // Left lines (context or deleted)
            for (li, line) in hunk.leftLines.enumerated() {
                let y = Float(codeClip.minY) + leftDrawStart + Float(li) * lh - scroll.offset
                let r = CGRect(x: leftPane.minX + 6, y: CGFloat(y), width: leftPane.width - 12, height: CGFloat(lh - 1))
                if changed {
                    ctx.addRect(r, radiusPt: 5, fill: delBg, clipPt: codeClip)
                }
                let prefix = changed ? "− " : "  "
                drawSyntaxLine(ctx: ctx, text: prefix + line, xPt: Float(r.minX + 10), yPt: y + 4.5, isChanged: changed, isDeleted: changed, maxWidthPt: r.width - 20, clipPt: codeClip)
            }

            // Right lines (hidden when identical in unified mode, sliding into place for insertions!)
            let rightAlpha: Float = changed ? 1.0 : (1.0 - zipT)
            if rightAlpha > 0.02 {
                for (ri, line) in hunk.rightLines.enumerated() {
                    let y = Float(codeClip.minY) + rightDrawStart + Float(ri) * lh - scroll.offset
                    let r = CGRect(x: rightPane.minX + 6, y: CGFloat(y), width: rightPane.width - 12, height: CGFloat(lh - 1))
                    if changed {
                        ctx.addRect(r, radiusPt: 5, fill: insBg, opacity: rightAlpha, clipPt: codeClip)
                    }
                    let prefix = changed ? "+ " : "  "
                    drawSyntaxLine(ctx: ctx, text: prefix + line, xPt: Float(r.minX + 10), yPt: y + 4.5, isChanged: changed, isDeleted: false, opacity: rightAlpha, maxWidthPt: r.width - 120, clipPt: codeClip)
                }

                // Live `Accept Hunk` pill on the first inserted line!
                if changed {
                    let btnY = Float(codeClip.minY) + rightDrawStart - scroll.offset + 2
                    let btnR = CGRect(x: rightPane.maxX - 108, y: CGFloat(btnY), width: 94, height: 22)
                    let bid = "lab9_accept_\(hunk.id)"
                    ctx.eraButton(id: bid, rect: btnR, label: "Accept", symbol: "checkmark", style: .accent, isHovered: hoveredID == bid, fontSizePt: 10.5, radiusPt: 11, clipPt: codeClip, layer: .cardOverlays, zOrder: 50)
                }
            }

            let stepSplit = max(leftBlockH, rightBlockH) + 14
            splitLeftY += stepSplit
            splitRightY += stepSplit
            unifiedY += (changed ? (leftBlockH + rightBlockH) : leftBlockH) + 14
        }

        let totalContent = max(splitLeftY, unifiedY) + 40
        scroll.updateExtents(content: totalContent, viewport: Float(codeClip.height))
        if totalContent > Float(codeClip.height) + 4 {
            ctx.scrollbar(
                id: "sb_lab9_zipper",
                trackRect: CGRect(x: stage.maxX - 9, y: codeClip.minY + 4, width: 7, height: max(24, codeClip.height - 8)),
                contentExtent: totalContent,
                viewportExtent: Float(codeClip.height),
                scrollOffset: scroll.offset,
                isHovered: hoveredID == "sb_lab9_zipper",
                layer: .overlay
            )
        }

        // Draggable Floating Liquid Glass Zipper Handle right at the seam!
        let handleX = (leftPane.maxX + rightPane.minX) * 0.5
        let handleRect = CGRect(x: handleX - 24, y: stage.midY - 34, width: 48, height: 68)
        lastHandleRectPt = handleRect
        ctx.addSoftShadow(handleRect, radiusPt: 24, sigmaPt: 12, offsetYPt: 6, color: SIMD4<Float>(0, 0, 0, 0.35), layer: .glassChrome)
        ctx.addLiquidGlass(handleRect, radiusPt: 24, layer: .glassChrome)
        ctx.drawSymbol("chevron.left.and.chevron.right", centerXPt: Float(handleRect.midX), centerYPt: Float(handleRect.midY - 8), pointSize: 13, role: .bold, color: ctx.palette.accent, layer: .glassChrome)
        ctx.drawText(String(format: "%d%%", Int((zipT * 100).rounded())), xPt: Float(handleRect.midX - 11), yPt: Float(handleRect.midY + 8), role: .monoMedium, sizePt: 10, color: ctx.palette.textPrimary, layer: .glassChrome)
    }

    private func drawSyntaxLine(
        ctx: RenderContext,
        text: String,
        xPt: Float,
        yPt: Float,
        isChanged: Bool,
        isDeleted: Bool,
        opacity: Float = 1.0,
        maxWidthPt: CGFloat,
        clipPt: CGRect
    ) {
        let color: SIMD4<Float>
        if text.contains("//") {
            color = ctx.palette.textMuted
        } else if isChanged {
            color = isDeleted ? ctx.palette.danger : ctx.palette.good
        } else {
            color = ctx.palette.textPrimary
        }
        ctx.drawText(text, xPt: xPt, yPt: yPt, role: .mono, sizePt: 11.5, color: color, opacity: opacity, maxWidthPt: maxWidthPt, clipPt: clipPt)
    }

    public func handleAction(id: String) -> Bool {
        if id == "lab9_toggle_zip" {
            zipSpring.animate(to: zipSpring.target > 0.5 ? 0.0 : 1.0)
            return true
        }
        if id == "lab9_reset_hunks" {
            for i in 0..<hunks.count {
                hunks[i].leftLines = hunks[i].originalLeftLines
                hunks[i].accepted = false
            }
            return true
        }
        if id.hasPrefix("lab9_accept_") {
            let hid = String(id.dropFirst("lab9_accept_".count))
            if let idx = hunks.firstIndex(where: { $0.id == hid }) {
                // Actually merge rightLines into leftLines so Split & Unified views reflect the accepted code!
                hunks[idx].leftLines = hunks[idx].rightLines
                hunks[idx].accepted = true
                return true
            }
        }
        return false
    }

    public func isNearZipper(pointPt: CGPoint) -> Bool {
        guard stageRectPt.contains(pointPt) else { return false }
        if lastHandleRectPt.insetBy(dx: -16, dy: -16).contains(pointPt) { return true }
        return abs(pointPt.x - stageRectPt.midX) < 36
    }

    public func handlePointerDown(pointPt: CGPoint) -> Bool {
        guard isNearZipper(pointPt: pointPt) else { return false }
        isDraggingZipper = true
        dragStartX = Float(pointPt.x)
        dragStartZipT = zipSpring.position
        return true
    }

    public func handlePointerDrag(pointPt: CGPoint) {
        guard isDraggingZipper else { return }
        let span = max(120.0, Float(stageRectPt.width * 0.28))
        let delta = Float(pointPt.x) - dragStartX
        // Dragging right zips toward Unified (1.0), dragging left unzips toward Split (0.0) without snapping!
        let next = max(0, min(1, dragStartZipT + delta / span))
        zipSpring.snap(to: next)
    }

    public func handlePointerUp() {
        guard isDraggingZipper else { return }
        isDraggingZipper = false
        zipSpring.animate(to: zipSpring.position > 0.45 ? 1.0 : 0.0)
    }
}
