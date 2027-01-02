import CoreGraphics
import Foundation
import ZeroKitCore
import simd

/// Compact 1-call `RenderContext` helpers for multiline text editing and status pill badges.
///
/// For buttons, toggles, sliders, segmented controls, pop-ups, and dialogs, use the canonical
/// `*Atom` components (`ButtonAtom`, `ToggleAtom`, `SliderAtom`, `ChoiceGroupAtom`, `TextInputAtom`,
/// `DisclosureAtom`, `DialogPopoverAtom`, `ComboboxAtom`) or `MacOSControls.draw*`.
public extension RenderContext {
    /// Unified 1-call pure-Metal TextField / TextArea: renders background, selection highlights,
    /// CJK IME marked-text clauses, wrapped or single-line Retina text, blinking caret, and AX node.
    @discardableResult
    func textEditor(
        id: String,
        rect: CGRect,
        state: TextEditorState,
        placeholder: String,
        role: FontRole = .regular,
        fontSizePt: CGFloat = 13.5,
        multiline: Bool = true,
        isFocused: Bool = false,
        useGlass: Bool = false,
        axRole: AXRole = .textArea,
        groupID: String? = nil,
        searchHighlightQuery: String? = nil,
        showSolidCaret: Bool = false,
        trailingInsetPt: CGFloat = 0,
        clipPt: CGRect? = nil,
        layer: RenderLayer = .baseChrome,
        zOrder: Int = 12,
        nowWallTime: TimeInterval = Date().timeIntervalSinceReferenceDate
    ) -> TextEditorLayout {
        let padX: Float = 12
        let padY: Float = multiline ? 10 : max(6, (Float(rect.height) - Float(fontSizePt * 1.35)) * 0.5)
        let innerRect = CGRect(
            x: rect.minX + CGFloat(padX),
            y: rect.minY + CGFloat(padY),
            width: max(24, rect.width - CGFloat(padX * 2) - trailingInsetPt),
            height: max(18, rect.height - CGFloat(padY * 2))
        )
        let effectiveClip = clipPt.map { $0.intersection(innerRect) } ?? innerRect
        let focusBorder = SIMD4<Float>(palette.accent.x, palette.accent.y, palette.accent.z, 0.90)
        let targetLayer: RenderLayer = (useGlass && layer.rawValue < RenderLayer.glassChrome.rawValue) ? .glassChrome : layer

        if useGlass {
            let glassR = multiline ? 14 : Float(rect.height * 0.5)
            if isWindowKey && !reduceTransparency {
                addSoftShadow(
                    rect,
                    radiusPt: glassR,
                    sigmaPt: 4.5,
                    offsetYPt: 6.5,
                    color: SIMD4<Float>(0, 0, 0, palette.isLight ? 0.022 : 0.060),
                    occluderOpaque: true,
                    clipPt: clipPt,
                    layer: targetLayer
                )
            }
            addLiquidGlass(
                rect,
                radiusPt: glassR,
                border: isFocused ? focusBorder : (increaseContrast ? palette.borderStrong : nil),
                borderWidthPt: isFocused ? 2.0 : (increaseContrast ? 1.0 : 0.0),
                clipPt: clipPt,
                layer: targetLayer
            )
        } else {
            addRect(
                rect,
                radiusPt: multiline ? 12 : 8,
                fill: palette.surface,
                border: isFocused ? focusBorder : palette.borderStrong,
                borderWidthPt: isFocused ? 1.75 : 0.75,
                clipPt: clipPt,
                layer: targetLayer
            )
        }

        let lh = atlas.lineHeight(role: role, sizePt: fontSizePt, multiplier: 1.42)
        let layout = TextEditorLayout.compute(
            text: state.text,
            atlas: atlas,
            role: role,
            fontSizePt: fontSizePt,
            lineHeightPt: lh,
            maxWidthPt: Float(innerRect.width),
            multiline: multiline
        )

        if state.text.isEmpty {
            drawText(
                placeholder,
                xPt: Float(innerRect.minX),
                yPt: Float(innerRect.minY),
                role: role,
                sizePt: fontSizePt,
                color: palette.textMuted,
                maxWidthPt: innerRect.width,
                clipPt: effectiveClip,
                layer: targetLayer
            )
        } else {
            // 1a. Live Search Match Highlights (when searchHighlightQuery is non-empty)
            if let q = searchHighlightQuery, !q.isEmpty {
                let ns = state.text as NSString
                let matchFill = SIMD4<Float>(palette.warn.x, palette.warn.y, palette.warn.z, palette.isLight ? 0.34 : 0.36)
                var searchLoc = 0
                while searchLoc < ns.length {
                    let found = ns.range(of: q, options: [.caseInsensitive], range: NSRange(location: searchLoc, length: ns.length - searchLoc))
                    if found.location == NSNotFound || found.length == 0 { break }
                    let mLo = found.location
                    let mHi = found.location + found.length
                    for line in layout.lines {
                        let lo = max(line.utf16Range.lowerBound, mLo)
                        let hi = min(line.utf16Range.upperBound, mHi)
                        guard hi > lo else { continue }
                        let x0 = Float(atlas.xOffset(in: line.text, utf16Index: lo - line.utf16Range.lowerBound, role: role, sizePt: fontSizePt))
                        let x1 = Float(atlas.xOffset(in: line.text, utf16Index: hi - line.utf16Range.lowerBound, role: role, sizePt: fontSizePt))
                        let y = Float(innerRect.minY) + line.yPt - state.scrollY
                        let r = CGRect(x: CGFloat(Float(innerRect.minX) + min(x0, x1) - state.scrollX), y: CGFloat(y), width: CGFloat(max(4, abs(x1 - x0))), height: CGFloat(line.heightPt))
                        addRect(r, radiusPt: 3, fill: matchFill, clipPt: effectiveClip, layer: targetLayer)
                    }
                    searchLoc = mHi
                }
            }

            // 1b. Selection highlight rects (resolved via active theme / optional style transform)
            let selStyle = textSelectionStyle(isOverlay: false)
            if !state.selectionUTF16.isEmpty {
                for line in layout.lines {
                    let lo = max(line.utf16Range.lowerBound, state.selectionUTF16.lowerBound)
                    let hi = min(line.utf16Range.upperBound, state.selectionUTF16.upperBound)
                    guard hi > lo else { continue }
                    let x0 = Float(atlas.xOffset(in: line.text, utf16Index: lo - line.utf16Range.lowerBound, role: role, sizePt: fontSizePt))
                    let x1 = Float(atlas.xOffset(in: line.text, utf16Index: hi - line.utf16Range.lowerBound, role: role, sizePt: fontSizePt))
                    let y = Float(innerRect.minY) + line.yPt - state.scrollY
                    let r = CGRect(x: CGFloat(Float(innerRect.minX) + min(x0, x1) - state.scrollX), y: CGFloat(y), width: CGFloat(max(4, abs(x1 - x0))), height: CGFloat(line.heightPt))
                    addRect(r, radiusPt: selStyle.radiusPt, fill: selStyle.fill, clipPt: effectiveClip, layer: targetLayer)
                }
            }

            // 2. CJK IME Marked-Text Underlines (active clause thick 2.5pt, inactive clauses thin 1.25pt)
            if let mr = state.markedRangeUTF16 {
                let clauses: [(range: Range<Int>, active: Bool)] = state.markedClauses.isEmpty
                    ? [(mr, true)]
                    : state.markedClauses.map { ((mr.lowerBound + $0.relativeUTF16Range.lowerBound)..<(mr.lowerBound + $0.relativeUTF16Range.upperBound), $0.isActive) }
                for clause in clauses {
                    let cColor = clause.active
                        ? palette.accent
                        : SIMD4<Float>(palette.textSecondary.x, palette.textSecondary.y, palette.textSecondary.z, 0.65)
                    let thick: CGFloat = clause.active ? 2.5 : 1.25
                    for line in layout.lines {
                        let lo = max(line.utf16Range.lowerBound, clause.range.lowerBound)
                        let hi = min(line.utf16Range.upperBound, clause.range.upperBound)
                        guard hi > lo else { continue }
                        let x0 = Float(atlas.xOffset(in: line.text, utf16Index: lo - line.utf16Range.lowerBound, role: role, sizePt: fontSizePt))
                        let x1 = Float(atlas.xOffset(in: line.text, utf16Index: hi - line.utf16Range.lowerBound, role: role, sizePt: fontSizePt))
                        let y = Float(innerRect.minY) + line.yPt - state.scrollY + line.heightPt - Float(thick)
                        let r = CGRect(x: CGFloat(Float(innerRect.minX) + min(x0, x1) - state.scrollX), y: CGFloat(y), width: CGFloat(max(4, abs(x1 - x0))), height: thick)
                        addRect(r, radiusPt: 1, fill: cColor, clipPt: effectiveClip, layer: targetLayer)
                    }
                }
            }

            // 3. Draw visible lines (supporting optional inverted selection text from RenderStyleTransform)
            let textInk = useGlass ? glassInk(.primary) : ink(.primary, on: .palette)
            for line in layout.lines {
                let y = Float(innerRect.minY) + line.yPt - state.scrollY
                if y + line.heightPt < Float(innerRect.minY) - 8 || y > Float(innerRect.maxY) + 8 { continue }
                drawText(
                    line.text,
                    xPt: Float(innerRect.minX) - state.scrollX,
                    yPt: y,
                    role: role,
                    sizePt: fontSizePt,
                    ink: textInk,
                    clipPt: effectiveClip,
                    layer: targetLayer
                )
                if selStyle.invertSelectedText && !state.selectionUTF16.isEmpty {
                    let lo = max(line.utf16Range.lowerBound, state.selectionUTF16.lowerBound)
                    let hi = min(line.utf16Range.upperBound, state.selectionUTF16.upperBound)
                    if hi > lo {
                        let x0 = Float(atlas.xOffset(in: line.text, utf16Index: lo - line.utf16Range.lowerBound, role: role, sizePt: fontSizePt))
                        let x1 = Float(atlas.xOffset(in: line.text, utf16Index: hi - line.utf16Range.lowerBound, role: role, sizePt: fontSizePt))
                        let selClip = effectiveClip.intersection(CGRect(x: CGFloat(Float(innerRect.minX) + min(x0, x1) - state.scrollX), y: CGFloat(y), width: CGFloat(max(4, abs(x1 - x0))), height: CGFloat(line.heightPt)))
                        if !selClip.isNull && !selClip.isEmpty {
                            drawText(
                                line.text,
                                xPt: Float(innerRect.minX) - state.scrollX,
                                yPt: y,
                                role: role,
                                sizePt: fontSizePt,
                                color: SIMD4<Float>(1, 1, 1, 1),
                                clipPt: selClip,
                                layer: targetLayer
                            )
                        }
                    }
                }
            }
        }

        // 4. Blinking Retina Caret when focused (driven by ZeroKitCanvasView's 0.56s caretBlinkTimer; solid while typing)
        if isFocused && showSolidCaret {
            let caret = layout.caretPoint(forUTF16: state.caretUTF16, atlas: atlas)
            let cx = Float(innerRect.minX) + caret.xPt - state.scrollX
            let cy = Float(innerRect.minY) + caret.yPt - state.scrollY
            let caretRect = CGRect(x: CGFloat(cx), y: CGFloat(cy + 1), width: 1.75, height: CGFloat(max(12, lh - 3)))
            addRect(caretRect, radiusPt: 0.8, fill: palette.accent, clipPt: effectiveClip, layer: targetLayer)
        }

        // 5. Draggable macOS-style overlay scrollbar knob when multiline content overflows
        if multiline && layout.totalHeightPt > Float(innerRect.height) + 4 {
            let track = CGRect(x: rect.maxX - 11, y: rect.minY + 6, width: 7, height: max(20, rect.height - 12))
            scrollbar(
                id: "sb_\(id)",
                trackRect: track,
                contentExtent: layout.totalHeightPt,
                viewportExtent: Float(innerRect.height),
                scrollOffset: state.scrollY,
                isHorizontal: false,
                clipPt: clipPt,
                layer: targetLayer
            )
        }

        registerHit(HitRegion(
            id: id,
            rectPt: rect,
            clipRectPt: clipPt,
            zOrder: zOrder,
            role: axRole,
            label: placeholder,
            value: state.text,
            groupID: groupID,
            isSelected: isFocused,
            isEnabled: true
        ))
        return layout
    }

    /// Compact pill badge (for status indicators, 0Hz idle, GPU ms, etc.)
    @discardableResult
    func badge(
        text: String,
        xPt: Float,
        yPt: Float,
        color: SIMD4<Float>,
        bgAlpha: Float = 0.16,
        fontSizePt: CGFloat = 11,
        clipPt: CGRect? = nil,
        layer: RenderLayer = .baseChrome
    ) -> Float {
        let tw = Float(atlas.measureWidth(text: text, role: .semibold, sizePt: fontSizePt))
        let w = tw + 14
        let h: Float = Float(fontSizePt) + 9
        let rect = CGRect(x: CGFloat(xPt), y: CGFloat(yPt), width: CGFloat(w), height: CGFloat(h))
        addRect(
            rect,
            radiusPt: h * 0.5,
            fill: SIMD4<Float>(color.x, color.y, color.z, bgAlpha),
            border: SIMD4<Float>(color.x, color.y, color.z, 0.35),
            borderWidthPt: 0.6,
            clipPt: clipPt,
            layer: layer
        )
        drawText(text, xPt: xPt + 7, yPt: yPt + 3.5, role: .semibold, sizePt: fontSizePt, color: color, clipPt: clipPt, layer: layer)
        return w
    }
}
