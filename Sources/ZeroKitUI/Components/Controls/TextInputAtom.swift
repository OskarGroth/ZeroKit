import CoreGraphics
import Foundation
import ZeroKitCore
import simd

/// Copy-and-own Atom: `TextInputAtom` (`zerokit add textfield` / `zerokit add textarea`).
///
/// Pure `ZeroKitCore` single-line `<input>` and wrapped multiline `<textarea>` backed directly by
/// `TextEditorState` + `TextEditorLayout` (Dynamic Type, multi-rect selection, multi-clause IME underlines,
/// invalid border + error text, and `AXRole.textField` / `.textArea`).
public enum TextInputAtom {
    @discardableResult
    public static func draw(
        into ctx: RenderContext,
        id: String,
        editor: TextEditorState,
        placeholder: String = "",
        label: String? = nil,
        errorText: String? = nil,
        rectPt: CGRect,
        multiline: Bool = false,
        fontSizePt: CGFloat = 13,
        fontRole: FontRole = .regular,
        role: AXRole? = nil,
        isFocused: Bool = false,
        isHovered: Bool = false,
        isDisabled: Bool = false,
        caretVisible: Bool = true,
        isSecure: Bool = false,
        redactInInspector: Bool = false,
        useGlass: Bool = false,
        clipPt: CGRect? = nil,
        layer: RenderLayer? = nil,
        zOrder: Int = 25
    ) -> TextEditorLayout {
        let pal = ctx.palette
        let targetLayer = layer ?? (useGlass && ctx.activeLayer.rawValue < RenderLayer.glassChrome.rawValue ? .glassChrome : ctx.activeLayer)
        let effectiveMultiline = multiline && !isSecure
        let isInvalid = (errorText?.isEmpty == false)
        let radius = useGlass
            ? (effectiveMultiline ? ctx.themeRadius(14) : Float(rectPt.height * 0.5))
            : ctx.themeRadius(effectiveMultiline ? 10 : 8)
        let border = isInvalid ? pal.danger : (isFocused ? pal.accent : (isHovered ? pal.borderStrong : pal.border))
        let borderW: Float = (isFocused || isInvalid) ? 1.5 : 0.75
        let alphaMul: Float = isDisabled ? 0.5 : 1.0

        if useGlass {
            let isFlat = !ctx.isWindowKey || ctx.reduceTransparency
            if !isFlat {
                ctx.addSoftShadow(
                    rectPt,
                    radiusPt: radius,
                    sigmaPt: 4.5,
                    offsetYPt: 6.5,
                    color: SIMD4<Float>(0, 0, 0, pal.isLight ? 0.022 : 0.060),
                    opacity: alphaMul,
                    occluderOpaque: true,
                    clipPt: clipPt,
                    layer: targetLayer
                )
            }
            let glassBorder: SIMD4<Float>? = (isFocused || isInvalid) ? border : (ctx.increaseContrast ? pal.borderStrong : nil)
            let glassBorderW: Float = (isFocused || isInvalid) ? 2.0 : (ctx.increaseContrast ? 1.0 : 0.0)
            ctx.addLiquidGlass(
                rectPt,
                radiusPt: radius,
                border: glassBorder,
                borderWidthPt: glassBorderW,
                strength: ctx.themeGlassStrength(1.0),
                opacity: alphaMul,
                clipPt: clipPt,
                layer: targetLayer
            )
        } else {
            ctx.addRect(rectPt, radiusPt: radius, fill: pal.surfaceSubtle, border: border, borderWidthPt: borderW, opacity: alphaMul, clipPt: clipPt, layer: targetLayer)
        }

        let padX: CGFloat = 10
        let padY: CGFloat = effectiveMultiline ? 8 : 4
        let innerRect = CGRect(
            x: rectPt.minX + padX,
            y: rectPt.minY + padY,
            width: max(12, rectPt.width - padX * 2),
            height: max(12, rectPt.height - padY * 2)
        )
        let scaledSize = CGFloat(ctx.scaledPt(Float(fontSizePt)))
        let lineH = ctx.lineHeightPt(role: fontRole, sizePt: fontSizePt, multiplier: effectiveMultiline ? 1.35 : 1.2)
        let displayText = isSecure ? String(repeating: "•", count: editor.text.utf16.count) : editor.text
        let layout = TextEditorLayout.compute(
            text: displayText,
            atlas: ctx.atlas,
            role: fontRole,
            fontSizePt: scaledSize,
            lineHeightPt: lineH,
            maxWidthPt: Float(innerRect.width),
            multiline: effectiveMultiline
        )

        let textClip = clipPt.map { $0.intersection(innerRect) } ?? innerRect
        let scrollX = CGFloat(editor.scrollX.isFinite ? max(0, editor.scrollX) : 0)
        let scrollY = CGFloat(effectiveMultiline && editor.scrollY.isFinite ? max(0, editor.scrollY) : 0)
        let originX = innerRect.minX - scrollX
        let originY: CGFloat = effectiveMultiline
            ? (innerRect.minY - scrollY)
            : CGFloat(ctx.centeredTextOriginY(centerYPt: rectPt.midY, role: fontRole, sizePt: fontSizePt, applyTextScale: true))

        let placeholderInk = useGlass ? ctx.glassInk(.secondary) : .solid(pal.textMuted)
        let bodyInk = useGlass ? ctx.glassInk(.primary) : .solid(pal.textPrimary)
        if displayText.isEmpty && !placeholder.isEmpty {
            ctx.drawText(placeholder, xPt: Float(innerRect.minX), yPt: Float(originY), role: fontRole, sizePt: fontSizePt, ink: placeholderInk, maxWidthPt: innerRect.width, clipPt: textClip, layer: targetLayer, applyTextScale: true)
        } else {
            // Selection highlight(s)
            if isFocused && !editor.selectionUTF16.isEmpty {
                let selFill = SIMD4<Float>(pal.accent.x, pal.accent.y, pal.accent.z, 0.28)
                for line in layout.lines {
                    let lo = max(line.utf16Range.lowerBound, editor.selectionUTF16.lowerBound)
                    let hi = min(line.utf16Range.upperBound, editor.selectionUTF16.upperBound)
                    guard hi > lo else { continue }
                    let x0 = ctx.atlas.xOffset(in: line.text, utf16Index: lo - line.utf16Range.lowerBound, role: fontRole, sizePt: scaledSize)
                    let x1 = ctx.atlas.xOffset(in: line.text, utf16Index: hi - line.utf16Range.lowerBound, role: fontRole, sizePt: scaledSize)
                    let y = originY + CGFloat(line.yPt)
                    let selR = CGRect(x: originX + min(x0, x1), y: y, width: max(2, abs(x1 - x0)), height: CGFloat(line.heightPt))
                    ctx.addRect(selR, radiusPt: 2, fill: selFill, clipPt: textClip, layer: targetLayer)
                }
            }

            // Visible text lines
            for line in layout.lines {
                let y = originY + CGFloat(line.yPt)
                if y + CGFloat(line.heightPt) < innerRect.minY - 8 || y > innerRect.maxY + 8 { continue }
                if !line.text.isEmpty {
                    ctx.drawText(line.text, xPt: Float(originX), yPt: Float(y), role: fontRole, sizePt: fontSizePt, ink: bodyInk, clipPt: textClip, layer: targetLayer, applyTextScale: true)
                }
            }

            // Multi-clause IME underlines (never shown on secure fields)
            if !isSecure, isFocused, let marked = editor.markedRangeUTF16, !marked.isEmpty {
                let clauses: [(range: Range<Int>, active: Bool)] = editor.markedClauses.isEmpty
                    ? [(marked, true)]
                    : editor.markedClauses.map { ((marked.lowerBound + $0.relativeUTF16Range.lowerBound)..<(marked.lowerBound + $0.relativeUTF16Range.upperBound), $0.isActive) }
                for clause in clauses {
                    let thick: CGFloat = clause.active ? 2.0 : 1.0
                    let col = clause.active ? pal.accent : SIMD4<Float>(pal.textSecondary.x, pal.textSecondary.y, pal.textSecondary.z, 0.6)
                    for line in layout.lines {
                        let lo = max(line.utf16Range.lowerBound, clause.range.lowerBound)
                        let hi = min(line.utf16Range.upperBound, clause.range.upperBound)
                        guard hi > lo else { continue }
                        let x0 = ctx.atlas.xOffset(in: line.text, utf16Index: lo - line.utf16Range.lowerBound, role: fontRole, sizePt: scaledSize)
                        let x1 = ctx.atlas.xOffset(in: line.text, utf16Index: hi - line.utf16Range.lowerBound, role: fontRole, sizePt: scaledSize)
                        let y = originY + CGFloat(line.yPt + line.heightPt) - thick
                        ctx.addRect(CGRect(x: originX + min(x0, x1), y: y, width: max(2, abs(x1 - x0)), height: thick), radiusPt: 0.5, fill: col, clipPt: textClip, layer: targetLayer)
                    }
                }
            }
        }

        // Caret
        if isFocused && !isDisabled && caretVisible && editor.selectionUTF16.isEmpty {
            let pt = layout.caretPoint(forUTF16: editor.caretUTF16, atlas: ctx.atlas)
            let caretR = CGRect(x: originX + CGFloat(pt.xPt), y: originY + CGFloat(pt.yPt), width: 1.5, height: max(12, CGFloat(lineH)))
            ctx.addRect(caretR, radiusPt: 0.75, fill: isInvalid ? pal.danger : pal.accent, clipPt: textClip, layer: targetLayer)
        }

        if let err = errorText, !err.isEmpty {
            ctx.drawText(err, xPt: Float(rectPt.minX + 2), yPt: Float(rectPt.maxY + 4), role: .regular, sizePt: 11, color: pal.danger, maxWidthPt: rectPt.width, clipPt: clipPt, layer: targetLayer)
        }

        ctx.registerHit(HitRegion(
            id: id,
            rectPt: rectPt,
            clipRectPt: clipPt,
            zOrder: zOrder,
            role: role ?? (effectiveMultiline ? .textArea : .textField),
            label: label ?? (placeholder.isEmpty ? id : placeholder),
            value: displayText,
            help: errorText,
            isFocused: isFocused,
            isEnabled: !isDisabled,
            cursor: isDisabled ? .arrow : .iBeam,
            isInvalid: isInvalid,
            isSecure: isSecure,
            redactInInspector: redactInInspector
        ))
        return layout
    }

    /// Renders a registered single-line or multiline field from a `TextFieldGroup`, automatically recording
    /// its frame & `TextEditorLayout` for IME, VoiceOver, and secure / inspector-redacted AX projections.
    @discardableResult
    public static func draw(
        into ctx: RenderContext,
        group: TextFieldGroup,
        id: String,
        rectPt: CGRect,
        errorText: String? = nil,
        isHovered: Bool = false,
        caretVisible: Bool = true,
        clipPt: CGRect? = nil,
        layer: RenderLayer? = nil,
        zOrder: Int = 25
    ) -> TextEditorLayout? {
        guard let desc = group.descriptor(for: id),
              let editor = group.editorState(for: id) else { return nil }
        let layout = draw(
            into: ctx,
            id: id,
            editor: editor,
            placeholder: desc.placeholder,
            label: desc.label,
            errorText: errorText,
            rectPt: rectPt,
            multiline: desc.multiline,
            fontSizePt: desc.fontSizePt,
            fontRole: desc.fontRole,
            role: desc.axRole,
            isFocused: group.focusedFieldID == id,
            isHovered: isHovered,
            isDisabled: !desc.isEnabled,
            caretVisible: caretVisible,
            isSecure: desc.isSecure,
            redactInInspector: desc.redactInInspector,
            clipPt: clipPt,
            layer: layer,
            zOrder: zOrder
        )
        group.recordRenderedLayout(id: id, rectPt: rectPt, layout: layout)
        return layout
    }
}
