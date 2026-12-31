# Behaviors: One Interaction Engine, Any Skin

Every ZeroKit control is split in two. A **behavior** owns what the control does: its value, drag, keyboard and rollback rules. A **skin** owns how it looks. Behaviors live in [`Sources/ZeroKitCore/Behaviors/`](../Sources/ZeroKitCore/Behaviors/) and import no UI framework, so the same slider logic drives a native Liquid Glass slider, an editorial hairline or a hardware fader.

See it running: open **UI Kit → Behaviors & Skins** in the Showcase, or copy the block with `swift run zerokit add behaviors-proof <DestDir>` ([source](../Sources/ZeroKitBlocks/BehaviorsSkinProofBlueprint.swift)).

## The four layers

**Input → Behaviors → Skins → Blocks**

| Layer | Lives in | Owns | Never does |
|---|---|---|---|
| **Input** | `ZeroKitMac`, `ZeroKitIOS`, `ZeroKitCore/Input` | Turning platform events into points and `KeyEvent`s, hit-testing, the focused element, VoiceOver, IME | Decide what a drag or key means to a control |
| **Behaviors** | `ZeroKitCore/Behaviors` | Value, clamping, drag lifecycle, keyboard rules, commit and rollback | Draw, or know which skin is showing |
| **Skins** | `ZeroKitUI` (`SliderAtom`, `MacOSControls.draw*`) or your own code | Pixels, hit regions, and the exact track or handle rect they drew | Change a behavior's value |
| **Blocks** | `ZeroKitBlocks`, copied into your app | Composing behaviors and skins into a screen, routing events, persistence, undo | Reimplement thumb math, thresholds or rollback |

## Ownership rules

1. **The block stores the behavior.** Keep the same instance until a drag ends, because it holds the value to roll back to.
2. **The skin returns the rect it drew, and the behavior gets that same rect.** Passing the larger hit region instead makes the thumb jump on press.
3. **One thumb width.** Give the skin and `SliderBehavior` (or `SliderGeometry`) the same `knobWidthPt`. Several skins can share one behavior: set `knobWidthPt` to the pressed skin's width on pointer-down.
4. **Animation is presentation.** Springs for hover, press and thumb travel live in `ControlStateStore`. Never read a value back from them.
5. **Escape goes to the live drag first**, whether or not the control has key focus, and before Escape clears a selection or closes an overlay.
6. **An interruption is a cancel.** Call `handlePointerUp(cancelled: true)` from `cancelActiveGestures()`, so losing the window never commits half a drag.

## Commit and cancel

Continuous controls end every drag with an `InteractionResult`:

| Result | Meaning | What the app does |
|---|---|---|
| `.isCommitted` | The user released. `valueChanged` compares with the value before the drag. | Persist, and record undo if `valueChanged` |
| `.isCancelled` | Escape or an interruption. The behavior has already restored its value. | Restore anything the app changed live during the drag |
| `.ignored` | The behavior had no drag. | Offer the event to the next handler |

A second pointer-down during a drag never replaces the rollback value, and the release that follows a cancel is `.ignored`.

## Example: one slider and one toggle, two skins

```swift
import CoreGraphics
import ZeroKitCore

struct Mixer {
    enum Skin { case minimal, hardware }

    var skin = Skin.minimal
    var gain = SliderBehavior(id: "gain", value: 0.5)
    var mute = ToggleBehavior(id: "mute", isOn: false)
    private var gainTrack = CGRect.zero
    private var muteTrack = CGRect.zero
    private var muteTravelPt: CGFloat = 1

    // MARK: Skins only draw, and record the rects they drew

    mutating func draw(into ctx: RenderContext, origin: CGPoint) {
        gainTrack = CGRect(x: origin.x, y: origin.y + 14, width: 200, height: 4)
        muteTrack = CGRect(x: origin.x + 224, y: origin.y + 4, width: 48, height: 24)
        switch skin {
        case .minimal: drawMinimal(into: ctx)
        case .hardware: drawHardware(into: ctx)
        }
        ctx.registerHit(HitRegion(
            id: gain.id, rectPt: gainTrack.insetBy(dx: 0, dy: -12), role: .slider, label: "Gain",
            numericValue: Double(gain.value), numericRange: gain.numericRange
        ))
        ctx.registerHit(HitRegion(
            id: mute.id, rectPt: muteTrack, role: .toggle, label: "Mute", value: mute.state.axValueString
        ))
    }

    /// Hairline track, 12 pt dot, and a switch that is just a sliding square.
    private mutating func drawMinimal(into ctx: RenderContext) {
        let pal = ctx.palette
        gain.knobWidthPt = 12
        ctx.addRect(gainTrack.insetBy(dx: 0, dy: 1.5), fill: pal.textPrimary)
        ctx.addRect(gain.knobRect(in: gainTrack, knobHeightPt: 12), radiusPt: 6, fill: pal.textPrimary)

        ctx.addRect(muteTrack, fill: .zero, border: pal.textPrimary, borderWidthPt: 1)
        ctx.addRect(muteThumb(widthPt: 24), fill: pal.textPrimary)
    }

    /// Recessed slot, 28 pt fader cap, and a lit rocker.
    private mutating func drawHardware(into ctx: RenderContext) {
        let slot = SIMD4<Float>(0.05, 0.05, 0.05, 1), metal = SIMD4<Float>(0.75, 0.75, 0.78, 1), amber = SIMD4<Float>(1, 0.65, 0.15, 1)
        gain.knobWidthPt = 28
        ctx.addRect(gainTrack, radiusPt: 2, fill: slot)
        ctx.addRect(gain.knobRect(in: gainTrack, knobHeightPt: 24), radiusPt: 3, fill: metal)

        ctx.addRect(muteTrack, radiusPt: 4, fill: mute.isOn ? amber : slot)
        ctx.addRect(muteThumb(widthPt: 18), radiusPt: 3, fill: metal)
    }

    /// Follows the finger while dragging, otherwise rests at the committed state.
    private mutating func muteThumb(widthPt: CGFloat) -> CGRect {
        muteTravelPt = muteTrack.width - widthPt
        let position = CGFloat(mute.dragProgress ?? (mute.isOn ? 1 : 0))
        return CGRect(x: muteTrack.minX + muteTravelPt * position, y: muteTrack.minY, width: widthPt, height: muteTrack.height)
    }

    // MARK: Events are identical for every skin

    mutating func pointerDown(at point: CGPoint) -> Bool {
        gain.handlePointerDown(at: point, trackRect: gainTrack) || mute.handlePointerDown(at: point, hitRect: muteTrack)
    }

    mutating func pointerDrag(to point: CGPoint) {
        gain.handlePointerDrag(to: point, trackRect: gainTrack)
        mute.handlePointerDrag(to: point, travelPt: muteTravelPt)
    }

    /// Returns `true` when there is a new value to save. Pass `cancelled: true` when the gesture is interrupted.
    mutating func pointerUp(cancelled: Bool = false) -> Bool {
        let results = [gain.handlePointerUp(cancelled: cancelled), mute.handlePointerUp(cancelled: cancelled)]
        return results.contains { $0.isCommitted && $0.valueChanged }
    }

    /// Escape cancels a live drag even when neither control is focused.
    mutating func keyDown(_ event: KeyEvent, focusedID: String?) -> Bool {
        gain.handleKeyDown(event, isFocused: focusedID == gain.id)
            || mute.handleKeyDown(event, isFocused: focusedID == mute.id)
    }
}
```

Adding a third skin means adding one draw function. No event code changes.

## Reference

Everything in `Sources/ZeroKitCore/Behaviors/`. All types are values except `TextFieldGroup` and `NativeTextSelection`, which are classes.

### Controls ([`ControlBehaviors.swift`](../Sources/ZeroKitCore/Behaviors/ControlBehaviors.swift), [`ResizeBehavior.swift`](../Sources/ZeroKitCore/Behaviors/ResizeBehavior.swift))

| Type | Consumes | Commits | Cancels |
|---|---|---|---|
| **`SliderBehavior`** (+ `SliderGeometry`) | Pointer down/drag/up on the drawn track. When focused: arrows by `step`; Shift+arrow and Page keys by `largeStep`; Home/End. VoiceOver uses `stepBy(_:)`. | `value` updates live, and pointer-up reports `.committed`. Each key applies at once. | Escape or `cancelled: true` restores the value from before the press. |
| **`ToggleBehavior`** (`CheckState`: off, on, mixed) | Pointer down/drag/up. Space or Return when focused. | `state` changes only on release: a tap flips it, and a drag past 3 pt commits the side holding the thumb (`dragProgress >= 0.5`). | Escape, `cancelled: true`, or becoming disabled mid-press. `state` never moved, so `valueChanged` is `false`. |
| **`ChoiceGroupBehavior`** | Arrows along `orientation` (Left/Right flip in RTL), Home/End, Space/Return, typeahead. Clicks go to `select(id:)`. | At once, on focus with `activateOnFocus` (the default), otherwise on Space/Return. Disabled items are skipped. | None: there is no drag. Escape is left to the host. |
| **`DisclosureBehavior`** | Space/Return toggle, Right expands, Left collapses. | `isExpanded` changes at once, and `progress` animates to it through `step(dt:)`. | None. |
| **`ComboboxBehavior`** | Up/Down loop, Home/End and Page keys clamp, Return submits. Typing edits `editor`, which re-filters. | Return reports `.submit(itemIndex:)`. During an IME composition, Return only commits the text. | Escape is `.ignored` so the owner can close the popup. `reset()` clears the query and highlight. |
| **`ResizeBehavior`** | Pointer down/drag/up on a divider or column edge, with double-click. When focused: arrows along `axis` by 12 pt, or 48 pt with Shift. | `valuePt` updates live, and pointer-up reports `.committed`. A double-click commits `defaultPt`; each arrow press commits on its own. | Escape or `cancelled: true` restores the size from before the press. |

`ResizeBehavior` separates the size the user chose (`valuePt`) from what fits right now (`effectivePt`, capped by `limitPt`). Narrowing a window lowers only `limitPt`, so the chosen size returns when the window grows. `SplitLayout` and the data table's columns both use it. Register the handle as a `.slider` with `numericRange`, and forward VoiceOver steps to `stepBy(_:)`.

### Shared pieces

| Type | Role | Commit and cancel |
|---|---|---|
| **[`DragSession`](../Sources/ZeroKitCore/Behaviors/DragSession.swift)** | Pointer origin, translation and tap-versus-drag threshold, optionally on one axis. | Holds no value. `end()` reports whether it was a drag; `cancel()` discards the movement. |
| **[`InteractionResult`](../Sources/ZeroKitCore/Behaviors/InteractionResult.swift)** (+ `InteractionPhase`, `ChangeSource`) | Outcome of a behavior event: `handled`, `valueChanged`, `phase`. | See [Commit and cancel](#commit-and-cancel). `source` stays `nil` unless the caller sets it, since pointer and touch share entry points. |

### Collections and focus

| Type | Consumes | Commits | Cancels |
|---|---|---|---|
| **[`CollectionNavigation`](../Sources/ZeroKitCore/Behaviors/CollectionNavigation.swift)** | Arrows, Home/End and Page keys, as indices into a list or grid. | Stateless: returns the target index and skips disabled items. | None. |
| **[`TypeaheadState`](../Sources/ZeroKitCore/Behaviors/CollectionNavigation.swift)** | Printable keys plus the caller's clock. Ignores Command and Control chords. | Letters within 0.5 s build a prefix, and a repeated letter steps through matches. | Expires by itself; `reset()` clears it. |
| **[`SelectionModel`](../Sources/ZeroKitCore/Behaviors/ZeroKitSelectionModel.swift)** | Click, Command-click, Shift-click, arrows with Shift to extend, marquee drag. | Selection updates live. `endMarquee()` keeps it. | `cancelMarquee()` restores the selection, anchor and focus from before the marquee. |
| **[`FocusCoordinator`](../Sources/ZeroKitCore/Behaviors/FocusCoordinator.swift)** | Tab and Shift+Tab, plus arrows, Home/End and typeahead inside a `focusGroupID`. | Stateless: returns the region to focus. `activates` is `true` for tabs and radio buttons. | None. Returns `nil` for keys the group does not own. |
| **[`OverlayManager`](../Sources/ZeroKitCore/Behaviors/ZeroKitOverlayManager.swift)** | `present`, `dismiss`, outside clicks, Escape. | An outside click on a focus-trapping overlay is always consumed, so nothing behind it is clicked. | Escape closes the topmost overlay that allows it and returns the focus ID to restore. It never passes a modal with `dismissOnEscape: false`. |

### Text

| Type | Consumes | Commits | Cancels |
|---|---|---|---|
| **[`TextEditorState`](../Sources/ZeroKitCore/Behaviors/TextEditorState.swift)** | `insertText`, `TextEditorCommand`, IME marked text. | Edits apply at once with coalesced undo. `unmarkText()` accepts a composition. | Empty marked text restores the text, selection and redo history from before the composition. `undo()` reverts edits. |
| **[`NativeTextSelection`](../Sources/ZeroKitCore/Behaviors/TextSelection.swift)** (`TextSelection.swift`) | Drag and word selection over read-only text, anchored to the document so it survives scrolling. | `endDrag()` keeps the selection. | `clear()` removes it. There is no rollback to an earlier selection. |
| **[`TextFieldGroup`](../Sources/ZeroKitCore/Behaviors/TextFieldGroup.swift)** | Tab and Shift+Tab between fields, focus, and edits to the active field. | `onTextChanged` fires on each edit and `onSubmit` on Return. | `blur()` clears focus and keeps the text. |

## Testing a skin

`ZeroKitTestKit` runs these rules against any skin:

- `ControlContracts.verifySliderGeometryContract`: the drawn thumb is centered on its track, and pressing its center never moves the value.
- `verifySliderContract`, `verifySwitchContract` and `verifyFocusGroupContract`: keyboard, drag and Escape through a live host.
- `verifyResizeContract`: drag, Escape, interruption, double-click, Tab focus, arrows and VoiceOver on a divider or column edge.

In [`ZeroKitInteractionContractsTests.swift`](../Tests/ZeroKitTests/ZeroKitInteractionContractsTests.swift):

- `testBehaviorsSkinProofParity` runs the slider geometry, slider, switch and focus group contracts on all three skins in Light and Dark, and checks that the same gestures give the same state.
- `testSplitDividerAndTableColumnResizeContracts` runs `verifyResizeContract` on the `SplitView` divider (`SplitLayout`) and a `DataTableVirtualBlueprint` column edge.
- `testResizeBehaviorLimitsCancelAndKeyboard` covers `ResizeBehavior` and `SplitLayout` without rendering.
- `testRenderedSliderThumbMatchesBehaviorGeometry` runs the slider geometry contract on the built-in sliders.

## Non-goals

- **No closure factories.** There is no `getRootProps()` or `makeSlider { … }`. Behaviors are plain values with `mutating` methods.
- **No `Behavior` protocol.** Each control takes the inputs it needs, and nothing uses them generically.
- **No separate SwiftPM product.** Behaviors ship in `ZeroKitCore`, which every ZeroKit app already links.
