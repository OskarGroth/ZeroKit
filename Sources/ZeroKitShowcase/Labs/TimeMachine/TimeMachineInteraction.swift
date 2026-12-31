import CoreGraphics
import Foundation
import Metal
import QuartzCore
import simd
@_spi(ZeroKitGPU) import ZeroKitCore
import ZeroKitUI

extension Lab12TimeMachineDesktop {
    // MARK: - Pointer & Action Handling

    @discardableResult
    public func handlePointerDown(at pt: CGPoint, hitID: String?, clickCount: Int) -> Bool {
        // 0a. Settings pop-up menu has absolute priority: it floats above the slider/other controls.
        if settingsPopUpOpen {
            if let id = hitID, id.hasPrefix("tm_set_popup_item_") {
                return false // handleAction selects the item
            }
            if hitID != "tm_set_popup" {
                settingsPopUpOpen = false // click outside dismisses the menu, then continue normally
            }
        }

        // 0b. Never let underlying desktop windows intercept overlay Menu Bar, Dock, Control Strip, or Scrubber buttons!
        if let id = hitID, (id.hasPrefix("tm_menu_") || id.hasPrefix("tm_dd_") || id.hasPrefix("tm_dock_") || id.hasPrefix("tm_cs_") || id == "tm_set_popup" || id == "tm_era_tour" || id == "tm_toggle_vortex" || id == "tm_reset_windows") {
            return false
        }

        // 0c. Year stop labels snap to exact eras via handleAction (must beat the track's inflated rect).
        if let id = hitID, id.hasPrefix("tm_era_") && id != "tm_era_track" {
            return false
        }

        // 0d. Push buttons: track press so the canvas keeps the pointer captured and renders them depressed.
        if let id = hitID, id == "tm_set_btn_primary" || id == "tm_set_btn_secondary" || id == "tm_set_btn_delete" {
            trackingControlID = id
            isTrackingPointerInside = true
            focusWindow("settings")
            openMenuID = nil
            dragMode = .none
            return true
        }

        // Any other click dismisses an open menu-bar dropdown.
        if openMenuID != nil {
            openMenuID = nil
        }

        // 1. Era scrubber track direct jump + drag
        if eraTrackRect.insetBy(dx: -10, dy: -12).contains(pt) {
            eraTour.isRunning = false
            isDraggingEraScrubber = true
            dragEraTrackRect = eraTrackRect
            dragMode = .eraScrubber
            updateEraFromX(pt.x)
            return true
        }

        // 2. Settings slider direct drag (only if Settings isn't covered by another window)
        if settingsVisible && !isWindowCoveredAt(pt, above: "settings") {
            settingsSliderBehavior.knobWidthPt = settingsSliderKnobWidthPt
            if settingsSliderBehavior.handlePointerDown(at: pt, trackRect: settingsSliderRect) {
                focusWindow("settings")
                dragMode = .settingsSlider
                return true
            }
        }

        // 2.5. Era-authentic window resize (Finder grow-box in 1984-2007, all edges/corners in 2014-2026; Settings in 2026)
        if let target = resizeTarget(at: pt) {
            focusWindow(target.win)
            openMenuID = nil
            let startRect = (target.win == "finder") ? lastFinderRect : lastSettingsRect
            if target.win == "finder" { finderZoomed = false }
            dragMode = .resizeWindow(win: target.win, edges: target.edges, startPt: pt, startRect: startRect)
            return true
        }

        // 3. Window focus & titlebar dragging (front-to-back!)
        for win in windowStack.reversed() {
            if win == "about", aboutVisible, lastAboutRect.contains(pt) {
                focusWindow("about")
                openMenuID = nil
                let titleBar = CGRect(x: lastAboutRect.minX + 44, y: lastAboutRect.minY, width: max(40, lastAboutRect.width - 64), height: 32)
                if titleBar.contains(pt) && hitID == "tm_about_titlebar" {
                    dragMode = .aboutWindow(offset: CGPoint(x: pt.x - lastAboutRect.minX, y: pt.y - lastAboutRect.minY))
                    return true
                }
                break
            }
            if win == "finder", finderVisible, lastFinderRect.contains(pt) {
                focusWindow("finder")
                openMenuID = nil
                let titleBar = CGRect(x: lastFinderRect.minX + 66, y: lastFinderRect.minY, width: max(40, lastFinderRect.width - 140), height: 32)
                if titleBar.contains(pt) && hitID == "tm_finder_titlebar" {
                    dragMode = .finderWindow(offset: CGPoint(x: pt.x - lastFinderRect.minX, y: pt.y - lastFinderRect.minY))
                    return true
                }
                break
            }
            if win == "settings", settingsVisible, lastSettingsRect.contains(pt) {
                focusWindow("settings")
                openMenuID = nil
                let titleBar = CGRect(x: lastSettingsRect.minX + 66, y: lastSettingsRect.minY, width: max(40, lastSettingsRect.width - 80), height: 32)
                if titleBar.contains(pt) && hitID == "tm_settings_titlebar" {
                    dragMode = .settingsWindow(offset: CGPoint(x: pt.x - lastSettingsRect.minX, y: pt.y - lastSettingsRect.minY))
                    return true
                }
                break
            }
        }

        // 4. Desktop icon drag / selection / double-click
        if let id = hitID, let idx = desktopIcons.firstIndex(where: { $0.id == id }) {
            selectedDesktopIconID = id
            openMenuID = nil
            let sw = AppleUIEra.semanticWeights(for: eraProgress, timeline: .macOS)
            let uiScale = CGFloat(min(1.0, max(0.72, min(desktopRect.width / 1000.0, desktopRect.height / 560.0))))
            let pitch = CGFloat(68.0 * sw.w84 + 72.0 * sw.w97 + 86.0 * sw.w01 + 96.0 * (sw.w07 + sw.w12) + 98.0 * sw.w14 + 100.0 * sw.w26) * uiScale
            let effY = desktopIcons[idx].userMoved ? desktopIcons[idx].relPos.y : (40.0 + CGFloat(idx) * pitch)
            let iconCenterX = desktopRect.maxX - desktopIcons[idx].relPos.x
            let iconY = desktopRect.minY + effY
            dragMode = .desktopIcon(index: idx, offset: CGPoint(x: pt.x - iconCenterX, y: pt.y - iconY))
            if clickCount >= 2 {
                openDesktopIcon(id)
            }
            return true
        }

        // 5. Clicking empty desktop clears open menus & desktop selection
        if hitID == "tm_desktop_bg" || hitID == nil {
            openMenuID = nil
            settingsPopUpOpen = false
            selectedDesktopIconID = nil
        }

        return false
    }

    public func handlePointerDragged(to pt: CGPoint, scene: RenderScene? = nil) -> Bool {
        if let tid = trackingControlID {
            if let scene {
                isTrackingPointerInside = (scene.hitTest(pointPt: pt)?.id == tid)
            }
            return true
        }
        switch dragMode {
        case .none:
            return false
        case .eraScrubber:
            updateEraFromX(pt.x)
            return true
        case .settingsSlider:
            settingsSliderBehavior.handlePointerDrag(to: pt, trackRect: settingsSliderRect)
            return true
        case .finderWindow(let off):
            let maxX = max(12, desktopRect.width - lastFinderRect.width - 12)
            let maxY = max(32, desktopRect.height - lastFinderRect.height - 16)
            finderRelOrigin = CGPoint(
                x: max(12, min(maxX, pt.x - off.x - desktopRect.minX)),
                y: max(30, min(maxY, pt.y - off.y - desktopRect.minY))
            )
            return true
        case .settingsWindow(let off):
            let maxX = max(12, desktopRect.width - lastSettingsRect.width - 12)
            let maxY = max(32, desktopRect.height - lastSettingsRect.height - 16)
            settingsRelOrigin = CGPoint(
                x: max(12, min(maxX, pt.x - off.x - desktopRect.minX)),
                y: max(30, min(maxY, pt.y - off.y - desktopRect.minY))
            )
            return true
        case .aboutWindow(let off):
            let maxX = max(12, desktopRect.width - lastAboutRect.width - 12)
            let maxY = max(32, desktopRect.height - lastAboutRect.height - 16)
            aboutRelOrigin = CGPoint(
                x: max(12, min(maxX, pt.x - off.x - desktopRect.minX)),
                y: max(30, min(maxY, pt.y - off.y - desktopRect.minY))
            )
            return true
        case .resizeWindow(let win, let edges, let startPt, let startRect):
            let dx = pt.x - startPt.x
            let dy = pt.y - startPt.y
            let minW: CGFloat = (win == "finder") ? 300 : 370
            let maxW: CGFloat = (win == "finder") ? max(360, desktopRect.width - 28) : min(540, desktopRect.width - 28)
            let minH: CGFloat = (win == "finder") ? 220 : 330
            let maxH: CGFloat = max(minH + 40, desktopRect.height - 96)

            var newMinX = startRect.minX
            var newMinY = startRect.minY
            var newMaxX = startRect.maxX
            var newMaxY = startRect.maxY

            if edges.contains(.right) {
                newMaxX = min(desktopRect.maxX - 12, max(startRect.minX + minW, min(startRect.minX + maxW, startRect.maxX + dx)))
            }
            if edges.contains(.left) {
                newMinX = max(desktopRect.minX + 12, min(startRect.maxX - minW, max(startRect.maxX - maxW, startRect.minX + dx)))
            }
            if edges.contains(.bottom) {
                newMaxY = min(desktopRect.maxY - 14, max(startRect.minY + minH, min(startRect.minY + maxH, startRect.maxY + dy)))
            }
            if edges.contains(.top) {
                newMinY = max(desktopRect.minY + 30, min(startRect.maxY - minH, max(startRect.maxY - maxH, startRect.minY + dy)))
            }

            let newOrigin = CGPoint(x: newMinX - desktopRect.minX, y: newMinY - desktopRect.minY)
            let newSize = CGSize(width: newMaxX - newMinX, height: newMaxY - newMinY)
            if win == "finder" {
                finderRelOrigin = newOrigin
                finderCustomSize = newSize
            } else if win == "settings" {
                settingsRelOrigin = newOrigin
                settingsCustomSize = newSize
            }
            return true
        case .desktopIcon(let idx, let off):
            guard idx >= 0 && idx < desktopIcons.count else { return false }
            let newCenterX = pt.x - off.x
            let newY = pt.y - off.y
            desktopIcons[idx].userMoved = true
            desktopIcons[idx].relPos = CGPoint(
                x: max(46, min(desktopRect.width - 46, desktopRect.maxX - newCenterX)),
                y: max(36, min(desktopRect.height - 96, newY - desktopRect.minY))
            )
            return true
        }
    }

    public func handlePointerUp(pointPt: CGPoint? = nil, scene: RenderScene? = nil) -> Bool {
        if let pid = trackingControlID {
            let wasInside = isTrackingPointerInside
            trackingControlID = nil
            isTrackingPointerInside = false
            dragMode = .none
            isDraggingEraScrubber = false
            dragEraTrackRect = nil
            let releasedInside: Bool
            if let pt = pointPt, let scene {
                releasedInside = (scene.hitTest(pointPt: pt)?.id == pid)
            } else {
                releasedInside = wasInside
            }
            if releasedInside {
                _ = handleAction(id: pid)
            }
            return true
        }
        settingsSliderBehavior.handlePointerUp()
        let wasDragging: Bool
        switch dragMode {
        case .none: wasDragging = false
        default: wasDragging = true
        }
        dragMode = .none
        isDraggingEraScrubber = false
        dragEraTrackRect = nil
        return wasDragging
    }

    @discardableResult
    public func handleAction(id: String, clickCount: Int = 1) -> Bool {
        switch id {
        case "tm_era_tour":
            openMenuID = nil
            eraTour.toggle(currentEra: eraProgress)
            return true
        case "tm_toggle_vortex":
            temporalVortexEnabled.toggle()
            return true
        case "tm_reset_windows":
            finderVisible = true
            settingsVisible = true
            aboutVisible = false
            finderZoomed = false
            settingsPopUpOpen = false
            trackingControlID = nil
            isTrackingPointerInside = false
            windowStack.removeAll { $0 == "about" }
            focusWindow("settings")
            focusWindow("finder")
            finderRelOrigin = CGPoint(x: 36, y: 48)
            settingsRelOrigin = CGPoint(x: max(340, desktopRect.width - 436), y: 74)
            aboutRelOrigin = CGPoint(x: max(80, (desktopRect.width - 332) * 0.5), y: 120)
            finderCustomSize = nil
            settingsCustomSize = nil
            for i in desktopIcons.indices {
                desktopIcons[i].userMoved = false
                desktopIcons[i].relPos = CGPoint(x: 56, y: 42 + CGFloat(i) * 94)
            }
            openMenuID = nil
            return true
        case "tm_era_0", "tm_era_1", "tm_era_2", "tm_era_3", "tm_era_4", "tm_era_5":
            if let n = Int(id.dropFirst("tm_era_".count)) { jumpToEra(n) }
            return true

        // Menu Bar titles (toggle dropdown)
        case "tm_menu_apple", "tm_menu_finder", "tm_menu_file", "tm_menu_edit",
             "tm_menu_view", "tm_menu_go", "tm_menu_window", "tm_menu_help":
            let menu = String(id.dropFirst("tm_menu_".count))
            openMenuID = (openMenuID == menu) ? nil : menu
            settingsPopUpOpen = false
            return true

        // Menu Bar dropdown items
        case "tm_dd_about":
            openAboutZeroKit()
            return true
        case "tm_dd_settings":
            openMenuID = nil
            settingsVisible = true
            focusWindow("settings")
            return true
        case "tm_dd_tour":
            openMenuID = nil
            eraTour.toggle(currentEra: eraProgress)
            return true
        case "tm_dd_reset":
            return handleAction(id: "tm_reset_windows")
        case "tm_dd_new_finder":
            openMenuID = nil
            finderVisible = true
            focusWindow("finder")
            return true
        case "tm_dd_close_front":
            openMenuID = nil
            closeFrontWindow()
            return true
        case "tm_dd_view_icons":
            openMenuID = nil
            finderVisible = true; isListView = false; focusWindow("finder")
            return true
        case "tm_dd_view_list":
            openMenuID = nil
            finderVisible = true; isListView = true; focusWindow("finder")
            return true
        case "tm_dd_go_apps":
            openFolder(.applications); return true
        case "tm_dd_go_desktop":
            openFolder(.desktop); return true
        case "tm_dd_go_docs":
            openFolder(.documents); return true
        case "tm_dd_go_downloads":
            openFolder(.downloads); return true
        case "tm_dd_zoom_finder":
            openMenuID = nil
            finderVisible = true
            finderZoomed.toggle()
            focusWindow("finder")
            return true
        case "tm_dd_sync_style":
            openMenuID = nil
            temporalVortexEnabled.toggle()
            return true
        case "tm_dd_era_0", "tm_dd_era_1", "tm_dd_era_2", "tm_dd_era_3", "tm_dd_era_4", "tm_dd_era_5":
            openMenuID = nil
            if let n = Int(id.dropFirst("tm_dd_era_".count)) { jumpToEra(n) }
            return true

        // Finder Traffic Lights & Controls
        case "tm_finder_close", "tm_finder_min":
            finderVisible = false
            if frontWindow == "finder" { focusNextVisibleWindow(excluding: "finder") }
            return true
        case "tm_finder_zoom":
            finderZoomed.toggle()
            focusWindow("finder")
            return true
        case "tm_finder_view_icons":
            isListView = false; focusWindow("finder"); return true
        case "tm_finder_view_list":
            isListView = true; focusWindow("finder"); return true

        // Settings Traffic Lights & Controls
        case "tm_settings_close", "tm_settings_min":
            settingsVisible = false
            settingsPopUpOpen = false
            trackingControlID = nil
            isTrackingPointerInside = false
            if frontWindow == "settings" { focusNextVisibleWindow(excluding: "settings") }
            return true
        case "tm_set_btn_primary":
            settingsPrimaryClicks += 1
            settingsActionNote = "Primary"
            focusWindow("settings")
            return true
        case "tm_set_btn_secondary":
            settingsPrimaryClicks += 1
            settingsActionNote = "Secondary"
            focusWindow("settings")
            return true
        case "tm_set_btn_delete":
            settingsPrimaryClicks = 0
            settingsSlider = (settingsSlider > 0.45 && settingsSlider < 0.55) ? 0.25 : 0.50
            settingsActionNote = "Reset"
            focusWindow("settings")
            return true
        case "tm_set_sw_on":
            settingsSwitchOn.toggle(); switchOnSpring.target = settingsSwitchOn ? 1 : 0; focusWindow("settings"); return true
        case "tm_set_sw_off":
            settingsSwitchOff.toggle(); switchOffSpring.target = settingsSwitchOff ? 1 : 0; focusWindow("settings"); return true
        case "tm_set_cb_on":
            settingsChecked.toggle(); focusWindow("settings"); return true
        case "tm_set_cb_off":
            settingsUnchecked.toggle(); focusWindow("settings"); return true
        case "tm_set_rad_0": settingsRadio = 0; focusWindow("settings"); return true
        case "tm_set_rad_1": settingsRadio = 1; focusWindow("settings"); return true
        case "tm_set_rad_2": settingsRadio = 2; focusWindow("settings"); return true
        case "tm_set_seg_0": settingsSegment = 0; focusWindow("settings"); return true
        case "tm_set_seg_1": settingsSegment = 1; focusWindow("settings"); return true
        case "tm_set_seg_2": settingsSegment = 2; focusWindow("settings"); return true
        case "tm_set_popup":
            openMenuID = nil
            settingsPopUpOpen.toggle(); focusWindow("settings"); return true

        // Classic About ZeroKit Dialog Controls
        case "tm_about_close":
            aboutVisible = false
            windowStack.removeAll { $0 == "about" }
            if frontWindow == "about" { focusNextVisibleWindow(excluding: "about") }
            return true

        // 1997 Mac OS 8 Control Strip Modules (authentic per-module actions!)
        case "tm_cs_finder":
            finderVisible = true; focusWindow("finder"); openMenuID = nil; return true
        case "tm_cs_zerokit":
            openAboutZeroKit(); return true
        case "tm_cs_prefs":
            settingsVisible = true; focusWindow("settings"); openMenuID = nil; return true
        case "tm_cs_sound":
            settingsVisible = true; settingsSegment = 2; settingsActionNote = "Sound"; focusWindow("settings"); openMenuID = nil; return true
        case "tm_cs_monitors":
            settingsVisible = true; settingsSegment = 1; settingsActionNote = "Monitors"; focusWindow("settings"); openMenuID = nil; return true
        case "tm_cs_power":
            settingsVisible = true; settingsSegment = 0; settingsActionNote = "Power 100%"; focusWindow("settings"); openMenuID = nil; return true

        // Dock Icons
        case "tm_dock_0": // Finder
            finderVisible = true; focusWindow("finder"); openMenuID = nil; return true
        case "tm_dock_zerokit": // About ZeroKit classic dialog
            openAboutZeroKit(); return true
        case "tm_dock_1": // Settings
            settingsVisible = true; focusWindow("settings"); openMenuID = nil; return true
        case "tm_dock_2": // Safari -> Applications
            openFolder(.applications); return true
        case "tm_dock_3": // Notes -> Documents
            openFolder(.documents); return true
        case "tm_dock_4": // Terminal -> Downloads
            openFolder(.downloads); return true
        case "tm_dock_5", "tm_desk_trash": // Trash -> Cycle Era Tour!
            openMenuID = nil
            eraTour.toggle(currentEra: eraProgress); return true

        default:
            if id.hasPrefix("tm_sb_"), let idx = Int(id.dropFirst("tm_sb_".count)), let f = SidebarFolder(rawValue: idx) {
                selectedFolder = f
                finderVisible = true
                focusWindow("finder")
                selectedFileID = files(for: f).first?.id ?? ""
                return true
            }
            if id.hasPrefix("tm_file_") {
                let fid = String(id.dropFirst("tm_file_".count))
                selectedFileID = fid
                focusWindow("finder")
                if clickCount >= 2 {
                    openFinderFile(fid)
                }
                return true
            }
            if id.hasPrefix("tm_set_popup_item_"), let idx = Int(id.dropFirst("tm_set_popup_item_".count)) {
                settingsPopUpIdx = max(0, min(popUpOptions.count - 1, idx))
                settingsPopUpOpen = false
                focusWindow("settings")
                return true
            }
            // Desktop icons reached via keyboard / AX (pointer path handles them in handlePointerDown).
            if let icon = desktopIcons.first(where: { $0.id == id }) {
                selectedDesktopIconID = icon.id
                openMenuID = nil
                if clickCount >= 2 { openDesktopIcon(icon.id) }
                return true
            }
            return false
        }
    }

    // MARK: - Action Helpers

    func jumpToEra(_ n: Int) {
        eraTour.isRunning = false
        let clamped = max(0, min(Int(AppleUIEra.maxProgress.rounded()), n))
        eraProgress = Float(clamped)
    }

    func openFolder(_ f: SidebarFolder) {
        openMenuID = nil
        finderVisible = true
        selectedFolder = f
        selectedFileID = files(for: f).first?.id ?? ""
        focusWindow("finder")
    }

    func focusNextVisibleWindow(excluding win: String) {
        let candidate = windowStack.reversed().first { w in
            guard w != win else { return false }
            switch w {
            case "finder": return finderVisible
            case "settings": return settingsVisible
            case "about": return aboutVisible
            default: return false
            }
        }
        if let c = candidate { focusWindow(c) }
    }

    func closeFrontWindow() {
        switch frontWindow {
        case "about":
            _ = handleAction(id: "tm_about_close")
        case "settings":
            _ = handleAction(id: "tm_settings_close")
        default:
            _ = handleAction(id: "tm_finder_close")
        }
    }

    func openFinderFile(_ fid: String) {
        switch fid {
        case "f_zerokit":
            openAboutZeroKit()
        case "f_settings":
            settingsVisible = true
            focusWindow("settings")
        case "f_safari":
            openFolder(.downloads)
        case "f_notes":
            openFolder(.documents)
        case "f_terminal":
            settingsVisible = true
            settingsActionNote = "Terminal"
            focusWindow("settings")
        case "f_preview":
            openFolder(.desktop)
            selectedFileID = "f_photo"
        case "f_hd":
            openFolder(.applications)
        case "f_readme", "f_photo", "f_arch", "f_bench", "f_spec", "f_dmg", "f_sys1":
            openAboutZeroKit()
        default:
            break
        }
    }

    func openDesktopIcon(_ id: String) {
        switch id {
        case "tm_desk_hd":
            openFolder(.applications)
        case "tm_desk_app":
            openAboutZeroKit()
        case "tm_desk_notes":
            openFolder(.documents)
            selectedFileID = "f_spec"
        default:
            openFolder(.desktop)
        }
    }

    func updateEraFromX(_ x: CGFloat) {
        let track = dragEraTrackRect ?? eraTrackRect
        guard track.width > 10 else { return }
        let frac = Float(max(0, min(1, (x - track.minX) / track.width)))
        eraProgress = AppleUIEra.snappedProgress(frac * AppleUIEra.maxProgress)
    }

    /// Rolls back a live Settings slider drag or releases a pressed push button; the eventual pointer-up then
    /// commits nothing.
    @discardableResult
    func cancelLiveDrag() -> Bool {
        let wasPressed = trackingControlID != nil
        guard settingsSliderBehavior.handlePointerUp(cancelled: true).handled || wasPressed else { return false }
        trackingControlID = nil
        isTrackingPointerInside = false
        dragMode = .none
        return true
    }
}
