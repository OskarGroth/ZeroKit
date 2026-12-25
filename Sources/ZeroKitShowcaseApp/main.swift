import AppKit
import CoreGraphics
import Foundation
import ImageIO
import Metal
import SwiftUI
import UniformTypeIdentifiers
import ZeroKitCore
import ZeroKitMac
import ZeroKitRecipes
import ZeroKitShowcaseKit

// MARK: - CLI Utilities (Headless PNG Export, --benchmark, --capture-dir, --verify-ax)

private func savePNG(_ image: CGImage, to url: URL) throws {
    guard let dest = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil) else {
        throw NSError(domain: "ZeroKitShowcase", code: 1, userInfo: [NSLocalizedDescriptionKey: "Failed to create PNG destination"])
    }
    CGImageDestinationAddImage(dest, image, nil)
    guard CGImageDestinationFinalize(dest) else {
        throw NSError(domain: "ZeroKitShowcase", code: 2, userInfo: [NSLocalizedDescriptionKey: "Failed to finalize PNG"])
    }
}

private func percentile(_ sorted: [Double], _ p: Double) -> Double {
    guard !sorted.isEmpty else { return 0 }
    let idx = min(sorted.count - 1, max(0, Int((Double(sorted.count - 1) * p).rounded())))
    return sorted[idx]
}

@MainActor
private func runHeadlessBenchmark() throws {
    let tBoot = CACurrentMediaTime()
    guard let device = MTLCreateSystemDefaultDevice() else {
        throw CompositorError.failedToCreateCommandQueue
    }
    let compositor = try Compositor(device: device, symbolRasterizer: MacSymbolRasterizer.rasterizer)
    let ctx = RenderContext(atlas: compositor.atlas)
    let swiftUIModel = SwiftUIComparisonModel()
    let controller = ShowcaseController(swiftUIModel: swiftUIModel)
    let canvas = try ZeroKitCanvasView(frame: NSRect(x: 0, y: 0, width: 1280, height: 800), device: device)
    controller.canvasView = canvas
    canvas.controller = controller
    controller.activeTab = .liquidGlassMedia
    controller.glassSceneIndex = 4 // Live procedural 420v YCbCr video + Liquid Glass multi-pass benchmark!
    controller.isVideoPlaying = true

    let viewport = CGSize(width: 1280, height: 800) // 2560x1600 @ 2x Retina
    var gpuSamples: [Double] = []
    var cpuSubmitSamples: [Double] = []
    var sceneBuildSamples: [Double] = []
    var lastMetrics = PerfMetrics()

    // 10 warmup + 100 measured frames at 2560x1600 Retina (multi-pass Liquid Glass + procedural 420v video + 3D cards)
    var steadyStateMem: (rssMB: Double, footprintMB: Double) = (0, 0)
    for i in 0..<110 {
        try autoreleasepool {
            _ = controller.step(dt: 1.0 / 60.0, viewportPt: viewport, now: Double(i) * 0.05)
            compositor.atlas.beginFrame(now: CACurrentMediaTime())
            let tBuild0 = CACurrentMediaTime()
            ctx.beginFrame(viewportPt: viewport, scale: 2.0, isLightMode: false, time: Float(i) * 0.05)
            controller.buildScene(ctx: ctx, viewportPt: viewport, scale: 2.0, isLightMode: false, hoveredID: "glass_card_3d_a", focusedID: nil, pointerPt: CGPoint(x: 640, y: 240))
            let scene = ctx.finishScene()
            let buildMs = (CACurrentMediaTime() - tBuild0) * 1000.0
            let (_, m) = try compositor.encodeOffscreen(scene: scene)
            lastMetrics = m
            if i == 10 {
                steadyStateMem = ProcessTelemetry.memoryUsageMB()
            }
            if i >= 10 {
                sceneBuildSamples.append(buildMs)
                cpuSubmitSamples.append(m.cpuEncodeMs)
                if m.gpuTimingValid {
                    gpuSamples.append(m.gpuExecMs)
                }
            }
        }
    }

    // 256px-bucket live-resize allocation invariant test (10 rapid sizes strictly inside 2560..2816px × 1536..1792px bucket)
    let startIntraVP = CGSize(width: 1282, height: 802)
    ctx.beginFrame(viewportPt: startIntraVP, scale: 2.0, isLightMode: false, time: 0)
    controller.buildScene(ctx: ctx, viewportPt: startIntraVP, scale: 2.0, isLightMode: false, hoveredID: nil, focusedID: nil, pointerPt: nil)
    _ = try compositor.encodeOffscreen(scene: ctx.finishScene())

    let allocBeforeIntra = compositor.targetAllocationCount
    for step in 1...10 {
        try autoreleasepool {
            let w = CGFloat(1282 + step * 10)
            let h = CGFloat(802 + step * 8)
            let vp = CGSize(width: w, height: h)
            ctx.beginFrame(viewportPt: vp, scale: 2.0, isLightMode: false, time: Float(step) * 0.016)
            controller.buildScene(ctx: ctx, viewportPt: vp, scale: 2.0, isLightMode: false, hoveredID: nil, focusedID: nil, pointerPt: nil)
            _ = try compositor.encodeOffscreen(scene: ctx.finishScene())
        }
    }
    let intraBucketRebuilds = compositor.targetAllocationCount - allocBeforeIntra

    // Cross-bucket resize sweep (1280pt -> 1600pt across multiple 256px bucket boundaries)
    let allocBeforeCross = compositor.targetAllocationCount
    for step in 0..<10 {
        try autoreleasepool {
            let w = CGFloat(1280 + step * 36)
            let h = CGFloat(800 + step * 24)
            let vp = CGSize(width: w, height: h)
            ctx.beginFrame(viewportPt: vp, scale: 2.0, isLightMode: false, time: Float(step) * 0.016)
            controller.buildScene(ctx: ctx, viewportPt: vp, scale: 2.0, isLightMode: false, hoveredID: nil, focusedID: nil, pointerPt: nil)
            _ = try compositor.encodeOffscreen(scene: ctx.finishScene())
        }
    }
    let crossBucketRebuilds = compositor.targetAllocationCount - allocBeforeCross

    // 100,000-row virtualizer lookup timing (warm layout rebuild once, then measure steady-state frame build)
    controller.activeTab = .virtualFeedPinch
    controller.lab3Markdown.switchMode(.feed100k)
    ctx.beginFrame(viewportPt: viewport, scale: 2.0, isLightMode: false, time: 0)
    controller.buildScene(ctx: ctx, viewportPt: viewport, scale: 2.0, isLightMode: false, hoveredID: nil, focusedID: nil, pointerPt: nil)
    _ = ctx.finishScene()

    let tVirt0 = CACurrentMediaTime()
    ctx.beginFrame(viewportPt: viewport, scale: 2.0, isLightMode: false, time: 0.016)
    controller.buildScene(ctx: ctx, viewportPt: viewport, scale: 2.0, isLightMode: false, hoveredID: nil, focusedID: nil, pointerPt: nil)
    let virtScene = ctx.finishScene()
    let virtBuildMs = (CACurrentMediaTime() - tVirt0) * 1000.0

    let sortedGPU = gpuSamples.sorted()
    let sortedSubmit = cpuSubmitSamples.sorted()
    let sortedBuild = sceneBuildSamples.sorted()
    let mem = ProcessTelemetry.memoryUsageMB()
    let totalMs = (CACurrentMediaTime() - tBoot) * 1000.0

    let report: [String: Any] = [
        "device": device.name,
        "resolution_px": "2560x1600",
        "backing_scale": 2,
        "samples": sceneBuildSamples.count,
        "valid_gpu_samples": gpuSamples.count,
        "scene_build_ms": [
            "avg": sceneBuildSamples.reduce(0, +) / Double(max(1, sceneBuildSamples.count)),
            "p50": percentile(sortedBuild, 0.50),
            "p95": percentile(sortedBuild, 0.95)
        ],
        "cpu_submit_ms": [
            "avg": cpuSubmitSamples.reduce(0, +) / Double(max(1, cpuSubmitSamples.count)),
            "p50": percentile(sortedSubmit, 0.50),
            "p95": percentile(sortedSubmit, 0.95)
        ],
        "gpu_exec_ms": [
            "avg": gpuSamples.isEmpty ? -1.0 : gpuSamples.reduce(0, +) / Double(gpuSamples.count),
            "p50": gpuSamples.isEmpty ? -1.0 : percentile(sortedGPU, 0.50),
            "p95": gpuSamples.isEmpty ? -1.0 : percentile(sortedGPU, 0.95),
            "p99": gpuSamples.isEmpty ? -1.0 : percentile(sortedGPU, 0.99)
        ],
        "draw_calls": lastMetrics.drawCalls,
        "cached_glyphs": compositor.atlas.cachedGlyphCount,
        "atlas_resets": compositor.atlas.resetCount,
        "resize_intra_bucket_rebuilds_10_steps": intraBucketRebuilds,
        "resize_cross_bucket_rebuilds_10_steps": crossBucketRebuilds,
        "virtualized_100k_build_ms": virtBuildMs,
        "virtualized_100k_ui_instances": virtScene.totalUIInstances,
        "memory_mb": [
            "steady_state_rss_mb": steadyStateMem.rssMB,
            "steady_state_phys_footprint_mb": steadyStateMem.footprintMB,
            "post_130_readbacks_rss_mb": mem.rssMB,
            "post_130_readbacks_phys_footprint_mb": mem.footprintMB
        ],
        "total_harness_ms": totalMs
    ]
    let jsonData = try JSONSerialization.data(withJSONObject: report, options: [.prettyPrinted, .sortedKeys])
    print(String(data: jsonData, encoding: .utf8) ?? "{}")
}

@MainActor
private func runMarkdown100MBBenchmark() throws {
    guard let device = MTLCreateSystemDefaultDevice() else {
        throw CompositorError.failedToCreateCommandQueue
    }
    let compositor = try Compositor(device: device, symbolRasterizer: MacSymbolRasterizer.rasterizer)
    let ctx = RenderContext(atlas: compositor.atlas)
    let viewport = CGSize(width: 1280, height: 820)

    func benchPreset(_ preset: Markdown100MBLab.SizePreset) throws -> [String: Any] {
        let lab = Markdown100MBLab(initialPreset: preset)
        // Warmup once
        ctx.beginFrame(viewportPt: viewport, scale: 2.0, isLightMode: false, time: 0)
        lab.buildScene(ctx: ctx, rect: CGRect(x: 0, y: 62, width: viewport.width, height: viewport.height - 62), hoveredID: nil, showSwiftUITwin: false, isIdleSuspended: false)
        _ = try compositor.encodeOffscreen(scene: ctx.finishScene())

        // 120 distinct quasi-random scrub positions spanning full 0% -> 100% of the entire varied file!
        // Strictly verifies DOCUMENT-layer glyph quads > 0 (excluding toolbar chrome!) for blank_frames!
        var buildSamples: [Double] = []
        var gpuSamples: [Double] = []
        var blankFrames = 0
        for i in 0..<120 {
            try autoreleasepool {
                let frac: Float
                if i == 0 {
                    frac = 0.0
                } else if i == 119 {
                    frac = 1.0
                } else {
                    frac = Float((Double(i) * 0.6180339887498949).truncatingRemainder(dividingBy: 1.0))
                }
                lab.scroll.snapTo(lab.scroll.maxOffset * frac)

                let t0 = CACurrentMediaTime()
                compositor.atlas.beginFrame(now: t0)
                ctx.beginFrame(viewportPt: viewport, scale: 2.0, isLightMode: false, time: Float(i) * 0.0083)
                lab.buildScene(ctx: ctx, rect: CGRect(x: 0, y: 62, width: viewport.width, height: viewport.height - 62), hoveredID: nil, showSwiftUITwin: false, isIdleSuspended: false)
                let scene = ctx.finishScene()
                let buildMs = (CACurrentMediaTime() - t0) * 1000.0
                let docGlyphQuads = scene.layerGlyphs[RenderLayer.baseChrome.rawValue].reduce(0) { $0 + $1.count }
                if docGlyphQuads < 20 || lab.lastVisibleBlockRange.isEmpty {
                    blankFrames += 1
                }
                let (_, m) = try compositor.encodeOffscreen(scene: scene)
                buildSamples.append(buildMs)
                if m.gpuTimingValid { gpuSamples.append(m.gpuExecMs) }
            }
        }

        // True cold-atlas verification: a brand-new empty GlyphAtlas for EVERY sample (zero warm-line reuse!)
        var coldBuildSamples: [Double] = []
        for i in 0..<10 {
            autoreleasepool {
                let coldAtlas = GlyphAtlas(device: device, symbolRasterizer: MacSymbolRasterizer.rasterizer)
                let coldCtx = RenderContext(atlas: coldAtlas)
                let frac = Float(i) / 9.0
                lab.scroll.snapTo(lab.scroll.maxOffset * frac)
                let t0 = CACurrentMediaTime()
                coldCtx.beginFrame(viewportPt: viewport, scale: 2.0, isLightMode: false, time: Float(i) * 0.0083)
                lab.buildScene(ctx: coldCtx, rect: CGRect(x: 0, y: 62, width: viewport.width, height: viewport.height - 62), hoveredID: nil, showSwiftUITwin: false, isIdleSuspended: false)
                _ = coldCtx.finishScene()
                coldBuildSamples.append((CACurrentMediaTime() - t0) * 1000.0)
            }
        }
        let sortedColdBuild = coldBuildSamples.sorted()

        // 2-level chunk live resize reflow across ALL blocks (real reading-column wrap change: 840pt -> 600pt, including anchor restore!)
        lab.recomputeChunkPrefixSums(widthPt: 840, fontScale: 1.0)
        lab.scroll.snapTo(lab.totalContentHeight * 0.35)
        lab.recomputeChunkPrefixSums(widthPt: 600, fontScale: 1.0)
        let resizeReflowMs = lab.lastReflowMs

        // Multi-core parallel raw UTF-8 ⌘F search across all bytes (neutral systems term; returns unique matching blocks)
        let matchingBlocks = lab.runFullBufferSearchSync(query: "pageCache")
        let searchMs = lab.lastSearchMs

        // Sample resident memory WHILE the live buffer & indexed blocks are still allocated!
        let liveMem = ProcessTelemetry.memoryUsageMB()

        let sortedBuild = buildSamples.sorted()
        let sortedGPU = gpuSamples.sorted()
        return [
            "file_size_mb": Double(lab.rawUTF8.count) / (1024.0 * 1024.0),
            "blocks": lab.blocks.count,
            "lines": lab.totalLines,
            "cold_generate_and_index_ms": lab.coldIndexMs,
            "violent_scrub_120_frames": [
                "blank_frames": blankFrames,
                "distinct_positions": 120,
                "cold_atlas_samples": sortedColdBuild.count,
                "valid_gpu_samples": gpuSamples.count,
                "cpu_build_p50_ms": percentile(sortedBuild, 0.50),
                "cpu_build_p95_ms": percentile(sortedBuild, 0.95),
                "cpu_build_p99_ms": percentile(sortedBuild, 0.99),
                "cold_atlas_cpu_build_p50_ms": percentile(sortedColdBuild, 0.50),
                "cold_atlas_cpu_build_p95_ms": percentile(sortedColdBuild, 0.95),
                "gpu_exec_p50_ms": gpuSamples.isEmpty ? -1.0 : percentile(sortedGPU, 0.50),
                "gpu_exec_p95_ms": gpuSamples.isEmpty ? -1.0 : percentile(sortedGPU, 0.95),
                "gpu_exec_p99_ms": gpuSamples.isEmpty ? -1.0 : percentile(sortedGPU, 0.99)
            ],
            "live_resize_chunk_reflow_840_to_600pt_ms": resizeReflowMs,
            "full_document_parallel_search_query": "pageCache",
            "full_document_parallel_search_matching_blocks": matchingBlocks,
            "full_document_parallel_search_ms": searchMs,
            "live_rss_mb": liveMem.rssMB,
            "live_phys_footprint_mb": liveMem.footprintMB
        ]
    }

    let r10 = try benchPreset(.mb10)
    let r100 = try benchPreset(.mb100)
    let mem = ProcessTelemetry.memoryUsageMB()

    let out: [String: Any] = [
        "device": device.name,
        "resolution_px": "2560x1640",
        "markdown_10mb": r10,
        "markdown_100mb": r100,
        "process_memory_mb": [
            "rss_mb": mem.rssMB,
            "phys_footprint_mb": mem.footprintMB
        ]
    ]
    let jsonData = try JSONSerialization.data(withJSONObject: out, options: [.prettyPrinted, .sortedKeys])
    print(String(data: jsonData, encoding: .utf8) ?? "{}")
}

@MainActor
private func runHeadlessCaptures(outputDir: String) throws {
    let dirURL = URL(fileURLWithPath: outputDir, isDirectory: true)
    try FileManager.default.createDirectory(at: dirURL, withIntermediateDirectories: true)

    guard let device = MTLCreateSystemDefaultDevice() else {
        throw CompositorError.failedToCreateCommandQueue
    }
    let canvas = try ZeroKitCanvasView(frame: NSRect(x: 0, y: 0, width: 1280, height: 820), device: device)
    let swiftUIModel = SwiftUIComparisonModel()
    let controller = ShowcaseController(swiftUIModel: swiftUIModel)
    controller.canvasView = canvas
    canvas.controller = controller

    let cases: [(String, ShowcaseTab, Bool, () -> Void)] = [
        ("01-grid-masonry-dark", .collectionGrid, false, {
            controller.lab6Grid.viewMode = .gallery
            controller.lab6Grid.scroll.snapTo(0)
            _ = controller.lab6Grid.step(dt: 1.0 / 60.0, now: 1.0, device: device)
        }),
        ("02a-lists-100k-feed", .virtualFeedPinch, false, {
            controller.lab3Markdown.switchMode(.feed100k)
            controller.lab3Markdown.searchEditor.setText("")
            controller.lab3Markdown.scroll.snapTo(0)
        }),
        ("02b-lists-100mb-markdown", .virtualFeedPinch, false, {
            controller.lab3Markdown.loadPreset(.mb100)
            controller.lab3Markdown.scroll.updateExtents(content: controller.lab3Markdown.totalContentHeight + 200, viewport: 700)
            controller.lab3Markdown.scroll.snapTo(controller.lab3Markdown.scroll.maxOffset * 0.42)
            controller.lab3Markdown.searchEditor.setText("pageCache")
            _ = controller.lab3Markdown.runFullBufferSearchSync(query: "pageCache")
        }),
        ("03a-grid-masonry-gallery", .collectionGrid, false, {
            controller.lab3Markdown.releaseHeavyBufferIfNeeded()
            controller.lab6Grid.viewMode = .gallery
            controller.lab6Grid.scroll.snapTo(0)
            _ = controller.lab6Grid.step(dt: 1.0 / 60.0, now: 1.0, device: device)
        }),
        ("03b-grid-million-cells-overview", .collectionGrid, false, {
            controller.lab6Grid.viewMode = .millionCells
            controller.lab8Sheet.zoomSpring.snap(to: 0.0)
        }),
        ("03c-grid-million-cells-live", .collectionGrid, false, {
            controller.lab6Grid.viewMode = .millionCells
            controller.lab8Sheet.zoomSpring.snap(to: 1.0)
        }),
        ("04a-glass-dark-live", .liquidGlassMedia, false, {
            controller.glassSceneIndex = 0
            controller.glassBlindTest = false
            controller.glassCardOffset = .zero
        }),
        ("04b-glass-light-prism", .liquidGlassMedia, true, {
            controller.glassSceneIndex = 1
            controller.glassBlindTest = false
            controller.glassCardOffset = .zero
        }),
        ("05a-motion-liquid-metaballs", .beyondCoreAnimation, false, {
            controller.lab7Motion.mode = .metaballs
            controller.lab7Motion.orbPos = SIMD2<Float>(128, -22)
        }),
        ("05b-motion-living-reflow", .beyondCoreAnimation, false, {
            controller.lab7Motion.mode = .reflow
            controller.lab10Living.orbCenter = SIMD2<Float>(635, 420)
            _ = controller.lab10Living.step(dt: 1.0 / 60.0, now: 1.0, device: device)
        }),
        ("05c-motion-swipe-actions", .beyondCoreAnimation, false, {
            controller.lab7Motion.mode = .springChoreography
            _ = controller.lab7Motion.step(dt: 1.0 / 60.0, viewportPt: CGSize(width: 1280, height: 820), now: 1.0)
        }),
        ("05d-motion-shatter-intact", .beyondCoreAnimation, false, {
            controller.lab7Motion.mode = .shardDissolve
            controller.lab7Motion.isDisintegrated = false
            _ = controller.lab7Motion.step(dt: 1.0 / 60.0, viewportPt: CGSize(width: 1280, height: 820), now: 1.0)
        }),
        ("05d-motion-shatter-photo", .beyondCoreAnimation, false, {
            controller.lab7Motion.mode = .shardDissolve
            controller.lab7Motion.isDisintegrated = false
            _ = controller.lab7Motion.step(dt: 1.0 / 60.0, viewportPt: CGSize(width: 1280, height: 820), now: 1.0)
            // Render once to initialize shard home grid, then shatter for dramatic exploded photo preview!
            _ = try? canvas.captureHeadlessSnapshot(scaleOverride: 1.0)
            _ = controller.lab7Motion.handleAction(id: "lab7_toggle_shatter")
            for _ in 0..<18 {
                _ = controller.lab7Motion.step(dt: 1.0 / 60.0, viewportPt: CGSize(width: 1280, height: 820), now: 1.2)
            }
        }),
        ("06a-controls-dark", .macOSControls, false, {}),
        ("06b-controls-light", .macOSControls, true, {}),
        ("06-text-engine-voiceover", .textImeAccessibility, false, {
            controller.focusedEditorID = "lab4_main_editor"
        }),
        ("07-command-palette", .virtualFeedPinch, false, {
            controller.lab3Markdown.switchMode(.feed100k)
            controller.showCommandPalette = true
            controller.commandEditor.setText("")
        }),
        ("08-dev-ghost-click-xray", .livingTextXRay, false, {
            controller.lab10Living.subMode = .ghostClickXRay
            controller.lab10Living.xraySpring.snap(to: 1.0)
        })
    ]

    for (name, tab, isLight, setup) in cases {
        controller.showCommandPalette = false
        controller.activeTab = tab
        canvas.isLightMode = isLight
        setup()
        // Run one warm-up frame so compositor.lastMetrics displayed in the telemetry pill belongs to THIS screen!
        _ = try canvas.captureHeadlessSnapshot(scaleOverride: 2.0)
        let snap = try canvas.captureHeadlessSnapshot(scaleOverride: 2.0)
        let pngURL = dirURL.appendingPathComponent("\(name).png")
        let jsonURL = dirURL.appendingPathComponent("\(name).scene.json")
        try savePNG(snap.image, to: pngURL)
        try snap.scene.dumpSceneJSON().write(to: jsonURL, atomically: true, encoding: .utf8)
        print("Captured \(name): \(snap.image.width)x\(snap.image.height)px | GPU \(String(format: "%.2f", snap.metrics.gpuExecMs))ms | Draws \(snap.metrics.drawCalls) | AX nodes \(snap.scene.hitRegions.count)")
    }

    // Also verify minimum-width 820pt single-view layout (live 820pt split search is captured in --capture-live-dir!)
    let narrowCanvas = try ZeroKitCanvasView(frame: NSRect(x: 0, y: 0, width: 820, height: 640), device: device)
    controller.canvasView = narrowCanvas
    narrowCanvas.controller = controller
    controller.showCommandPalette = false
    controller.showSwiftUIFeedTwin = false
    controller.activeTab = .virtualFeedPinch
    controller.lab3Markdown.switchMode(.feed100k)
    narrowCanvas.isLightMode = false
    _ = try narrowCanvas.captureHeadlessSnapshot(scaleOverride: 2.0)
    let narrowSnap = try narrowCanvas.captureHeadlessSnapshot(scaleOverride: 2.0)
    try savePNG(narrowSnap.image, to: dirURL.appendingPathComponent("09-narrow-820pt-lists.png"))
    print("Captured 09-narrow-820pt-lists: \(narrowSnap.image.width)x\(narrowSnap.image.height)px")
}

@MainActor
private func runEraCaptures(outputDir: String) throws {
    let dirURL = URL(fileURLWithPath: outputDir, isDirectory: true)
    try FileManager.default.createDirectory(at: dirURL, withIntermediateDirectories: true)
    guard let device = MTLCreateSystemDefaultDevice() else { throw CompositorError.failedToCreateCommandQueue }
    let canvas = try ZeroKitCanvasView(frame: NSRect(x: 0, y: 0, width: 1280, height: 820), device: device)
    let swiftUIModel = SwiftUIComparisonModel()
    let controller = ShowcaseController(swiftUIModel: swiftUIModel)
    controller.canvasView = canvas
    canvas.controller = controller

    let eras: [(String, Float)] = [
        ("00-1984-system1", 0.0),
        ("01-1997-platinum", 1.0),
        ("02-2001-aqua", 2.0),
        ("03-2009-snow-leopard", 3.0),
        ("04-2014-yosemite", 4.0),
        ("05-2026-glass", 5.0)
    ]

    // 1. Capture Interactive Time Machine Desktop across all 6 macOS eras (outer chrome locked 2026 Liquid Glass!)
    controller.showEraScrubber = false
    controller.eraProgress = AppleUIEra.maxProgress
    canvas.isLightMode = false
    controller.activeTab = .timeMachine
    _ = controller.lab12TimeMachine.step(dt: 1.0 / 60.0, pointerPt: nil, device: device)
    for (tag, val) in eras {
        controller.lab12TimeMachine.eraProgress = val
        _ = try canvas.captureHeadlessSnapshot(scaleOverride: 2.0)
        let snap = try canvas.captureHeadlessSnapshot(scaleOverride: 2.0)
        try savePNG(snap.image, to: dirURL.appendingPathComponent("timemachine-\(tag).png"))
    }
    // 1a. Capture mid-transition frames (0.5, 1.5, 2.5, 3.5, 4.5) to verify seamless continuous Dock & chrome transitions!
    let midEras: [(String, Float)] = [
        ("mid-05-1984-to-1997", 0.5),
        ("mid-15-1997-to-2001", 1.5),
        ("mid-25-2001-to-2009", 2.5),
        ("mid-35-2009-to-2014", 3.5),
        ("mid-45-2014-to-2026", 4.5)
    ]
    for (tag, val) in midEras {
        controller.lab12TimeMachine.eraProgress = val
        _ = try canvas.captureHeadlessSnapshot(scaleOverride: 2.0)
        let snap = try canvas.captureHeadlessSnapshot(scaleOverride: 2.0)
        try savePNG(snap.image, to: dirURL.appendingPathComponent("timemachine-\(tag).png"))
    }
    // 1b. Capture Sync Style ON (2001 OS X Aqua + 1984 System 1 leaking into host ZeroKit window + About dialog!)
    controller.lab12TimeMachine.eraProgress = 2.0
    controller.lab12TimeMachine.temporalVortexEnabled = true
    controller.lab12TimeMachine.openAboutZeroKit()
    controller.eraProgress = 2.0
    _ = controller.step(dt: 1.0 / 60.0, viewportPt: CGSize(width: 1280, height: 820), now: CACurrentMediaTime())
    _ = try canvas.captureHeadlessSnapshot(scaleOverride: 2.0)
    let sync2001Snap = try canvas.captureHeadlessSnapshot(scaleOverride: 2.0)
    try savePNG(sync2001Snap.image, to: dirURL.appendingPathComponent("timemachine-sync-2001-aqua.png"))
    controller.lab12TimeMachine.aboutVisible = false
    controller.lab12TimeMachine.temporalVortexEnabled = false

    // 1c. Capture Synced Main-Window Tabs across Historical Eras (verifying ZERO black-on-black / broken fills!)
    controller.showEraScrubber = true
    canvas.isLightMode = false
    controller.activeTab = .virtualFeedPinch
    for (tag, val) in [("1984", Float(0.0)), ("1997", Float(1.0)), ("2001", Float(2.0)), ("2009", Float(3.0)), ("2014", Float(4.0))] {
        controller.eraProgress = val
        _ = try canvas.captureHeadlessSnapshot(scaleOverride: 2.0)
        let s = try canvas.captureHeadlessSnapshot(scaleOverride: 2.0)
        try savePNG(s.image, to: dirURL.appendingPathComponent("sync-feed-\(tag).png"))
    }
    controller.lab3Markdown.loadPreset(.mb10)
    for (tag, val) in [("1984", Float(0.0)), ("2001", Float(2.0))] {
        controller.eraProgress = val
        _ = try canvas.captureHeadlessSnapshot(scaleOverride: 2.0)
        let s = try canvas.captureHeadlessSnapshot(scaleOverride: 2.0)
        try savePNG(s.image, to: dirURL.appendingPathComponent("sync-markdown-\(tag).png"))
    }
    controller.activeTab = .collectionGrid
    controller.lab6Grid.viewMode = .gallery
    for (tag, val) in [("1984", Float(0.0)), ("2001", Float(2.0))] {
        controller.eraProgress = val
        _ = try canvas.captureHeadlessSnapshot(scaleOverride: 2.0)
        let s = try canvas.captureHeadlessSnapshot(scaleOverride: 2.0)
        try savePNG(s.image, to: dirURL.appendingPathComponent("sync-grid-\(tag).png"))
    }
    controller.activeTab = .beyondCoreAnimation
    controller.lab7Motion.mode = .reflow
    controller.eraProgress = 0.0
    _ = try canvas.captureHeadlessSnapshot(scaleOverride: 2.0)
    try savePNG(try canvas.captureHeadlessSnapshot(scaleOverride: 2.0).image, to: dirURL.appendingPathComponent("sync-reflow-1984.png"))
    controller.lab7Motion.mode = .springChoreography
    controller.eraProgress = 2.0
    _ = try canvas.captureHeadlessSnapshot(scaleOverride: 2.0)
    try savePNG(try canvas.captureHeadlessSnapshot(scaleOverride: 2.0).image, to: dirURL.appendingPathComponent("sync-swipe-2001.png"))
    controller.activeTab = .textImeAccessibility
    controller.eraProgress = 0.0
    _ = try canvas.captureHeadlessSnapshot(scaleOverride: 2.0)
    try savePNG(try canvas.captureHeadlessSnapshot(scaleOverride: 2.0).image, to: dirURL.appendingPathComponent("sync-text-1984.png"))

    // 2. Capture Controls global 6-era morph (all 6 eras in Dark Mode)
    controller.showEraScrubber = true
    controller.activeTab = .macOSControls
    for (tag, val) in eras {
        controller.eraProgress = val
        canvas.isLightMode = false
        _ = try canvas.captureHeadlessSnapshot(scaleOverride: 2.0)
        let snap = try canvas.captureHeadlessSnapshot(scaleOverride: 2.0)
        try savePNG(snap.image, to: dirURL.appendingPathComponent("controls-\(tag)-dark.png"))
    }

    // 3. Capture Lists (verifying fixed monospace inline code pills!) and Grid (unified Scroll+Resize)
    controller.showEraScrubber = false
    controller.eraProgress = AppleUIEra.maxProgress
    canvas.isLightMode = false
    controller.activeTab = .virtualFeedPinch
    controller.lab3Markdown.loadPreset(.mb10)
    _ = try canvas.captureHeadlessSnapshot(scaleOverride: 2.0)
    let listsSnap = try canvas.captureHeadlessSnapshot(scaleOverride: 2.0)
    try savePNG(listsSnap.image, to: dirURL.appendingPathComponent("lists-fullwidth-markdown.png"))

    controller.activeTab = .collectionGrid
    controller.lab6Grid.viewMode = .gallery
    _ = controller.lab6Grid.step(dt: 1.0 / 60.0, now: 1.0, device: device)
    _ = try canvas.captureHeadlessSnapshot(scaleOverride: 2.0)
    let gridSnap = try canvas.captureHeadlessSnapshot(scaleOverride: 2.0)
    try savePNG(gridSnap.image, to: dirURL.appendingPathComponent("grid-unified-controls.png"))
    print("Captured \(eras.count + 5) Time Machine, Controls & Lists verification PNGs into \(outputDir)")
}

/// Captures REAL live-composited macOS window screenshots (including real SwiftUI `LazyVGrid`
/// and real Apple macOS `.glassEffect()` side-by-side + randomized Blind Test!) via `screencapture -l`.
@MainActor
private func runLiveWindowCaptures(outputDir: String) throws {
    let dirURL = URL(fileURLWithPath: outputDir, isDirectory: true)
    try FileManager.default.createDirectory(at: dirURL, withIntermediateDirectories: true)

    let app = NSApplication.shared
    app.setActivationPolicy(.regular)

    final class LiveCaptureRunner: NSObject, NSApplicationDelegate {
        let body: @MainActor () -> Void
        init(_ body: @escaping @MainActor () -> Void) { self.body = body }
        func applicationDidFinishLaunching(_ notification: Notification) {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) {
                self.body()
                NSApp.terminate(nil)
            }
        }
    }

    let win = ZeroKitWindow(contentRect: NSRect(x: 80, y: 80, width: 1280, height: 820), title: "ZeroKit Showcase")
    let canvas = try ZeroKitCanvasView(frame: NSRect(x: 0, y: 0, width: 1280, height: 820))
    let model = SwiftUIComparisonModel()
    let ctrl = ShowcaseController(swiftUIModel: model)
    var hosting: NSHostingView<SwiftUIComparisonView>?
    var constraints: [NSLayoutConstraint] = []

    func layoutTwin(mode: SwiftUIComparisonModel.Mode) {
        NSLayoutConstraint.deactivate(constraints)
        constraints.removeAll()
        if mode == .hidden {
            hosting?.removeFromSuperview()
            hosting = nil
            return
        }
        let host: NSHostingView<SwiftUIComparisonView>
        if let existing = hosting {
            host = existing
        } else {
            host = NSHostingView(rootView: SwiftUIComparisonView(model: model))
            host.sizingOptions = []
            host.wantsLayer = true
            host.layer?.zPosition = 20
            host.translatesAutoresizingMaskIntoConstraints = false
            canvas.addSubview(host)
            hosting = host
        }
        let topBarH: CGFloat = 62
        let footerBarH: CGFloat = 40
        switch mode {
        case .resizeDuelGrid, .feed10k, .collectionGrid, .controlsShowcase:
            constraints = [
                host.leadingAnchor.constraint(equalTo: canvas.centerXAnchor, constant: 1),
                host.trailingAnchor.constraint(equalTo: canvas.trailingAnchor),
                host.topAnchor.constraint(equalTo: canvas.topAnchor, constant: topBarH),
                host.bottomAnchor.constraint(equalTo: canvas.bottomAnchor, constant: -footerBarH)
            ]
        case .nativeGlassAB:
            // Exact shared responsive geometry matching ShowcaseLabs.swift:
            // stage.minY = 110, stage.maxY = H - 42 -> stage.midY = H/2 + 34
            // cardW = min(440, 0.48 * W - 44.16); blind total width = 2 * cardW + 28 <= 908
            let isBlindOverlay = model.blindTest && !model.blindRevealed
            if isBlindOverlay {
                let wProp = host.widthAnchor.constraint(equalTo: canvas.widthAnchor, multiplier: 0.96, constant: -60.32)
                wProp.priority = .defaultLow
                let wMax = host.widthAnchor.constraint(lessThanOrEqualToConstant: 908)
                wMax.priority = .defaultHigh
                constraints = [
                    host.centerXAnchor.constraint(equalTo: canvas.centerXAnchor),
                    host.centerYAnchor.constraint(equalTo: canvas.centerYAnchor, constant: 34),
                    wProp,
                    wMax,
                    host.heightAnchor.constraint(equalToConstant: 196)
                ]
            } else {
                let wProp = host.widthAnchor.constraint(equalTo: canvas.widthAnchor, multiplier: 0.48, constant: -44.16)
                wProp.priority = .defaultLow
                let wMax = host.widthAnchor.constraint(lessThanOrEqualToConstant: 440)
                wMax.priority = .defaultHigh
                let xConstraint = (model.blindTest && model.blindSwapped)
                    ? host.trailingAnchor.constraint(equalTo: canvas.centerXAnchor, constant: -14)
                    : host.leadingAnchor.constraint(equalTo: canvas.centerXAnchor, constant: 14)
                constraints = [
                    xConstraint,
                    host.centerYAnchor.constraint(equalTo: canvas.centerYAnchor, constant: 34),
                    wProp,
                    wMax,
                    host.heightAnchor.constraint(equalToConstant: 196)
                ]
            }
        case .hidden:
            break
        }
        NSLayoutConstraint.activate(constraints)
    }

    ctrl.canvasView = canvas
    ctrl.hostWindow = win
    ctrl.onSwiftUIModeChanged = { mode in layoutTwin(mode: mode) }
    canvas.controller = ctrl
    win.contentView = canvas
    let runner = LiveCaptureRunner {
        win.makeKeyAndOrderFront(nil)
        app.activate(ignoringOtherApps: true)

        func pump(_ seconds: Double) {
            let end = Date().addingTimeInterval(seconds)
            while Date() < end {
                RunLoop.current.run(mode: .default, before: Date().addingTimeInterval(0.016))
            }
        }

        @MainActor func snapWindow(_ name: String) {
            app.activate(ignoringOtherApps: true)
            win.makeKeyAndOrderFront(nil)
            canvas.requestRender()
            pump(1.55)
            let outPath = dirURL.appendingPathComponent("\(name).png").path
            let proc = Process()
            proc.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
            proc.arguments = ["-x", "-o", "-l", "\(win.windowNumber)", outPath]
            try? proc.run()
            proc.waitUntilExit()
            print("Live window capture \(name): exit=\(proc.terminationStatus) key=\(win.isKeyWindow) naturalIdle=\(canvas.isIdleSuspended) frames=\(canvas.renderedFrameCount) -> \(outPath)")
        }

        // 1. Live Side-by-Side Unified Grid & Resize Duel (ZeroKit Metal Masonry + SwiftUI LazyVGrid with identical photos!)
        ctrl.showSwiftUIGridTwin = true
        canvas.followSystemAppearance = false
        canvas.isLightMode = false
        win.appearance = NSAppearance(named: .darkAqua)
        ctrl.switchTab(.collectionGrid)
        ctrl.syncSwiftUITwin()
        snapWindow("live-01-grid-resize-split")

        // 2. Live Side-by-Side Glass Dark (ZeroKit Metal + Apple macOS .glassEffect() over Tokyo Rain!)
        ctrl.showNativeGlassAB = true
        ctrl.glassBlindTest = false
        ctrl.glassBlindRevealed = false
        ctrl.glassSceneIndex = 0
        canvas.isLightMode = false
        win.appearance = NSAppearance(named: .darkAqua)
        ctrl.switchTab(.liquidGlassMedia)
        snapWindow("live-02-glass-dark-ab")

        // 3. Live Side-by-Side Glass Light (ZeroKit Metal + Apple macOS .glassEffect() in Light Aqua over Optical Caustics!)
        ctrl.glassSceneIndex = 1
        canvas.isLightMode = true
        win.appearance = NSAppearance(named: .aqua)
        ctrl.syncSwiftUITwin()
        snapWindow("live-03-glass-light-ab")

        // 4. Live Randomized Blind Test (strictly gated on macOS 26+ native Liquid Glass availability!)
        if #available(macOS 26.0, *) {
            canvas.isLightMode = false
            win.appearance = NSAppearance(named: .darkAqua)
            ctrl.glassSceneIndex = 0
            ctrl.glassBlindTest = true
            ctrl.glassBlindRevealed = false
            ctrl.glassBlindSwapped = true
            ctrl.syncSwiftUITwin()
            snapWindow("live-04-glass-blind-test")
        }

        // 5. Live Side-by-Side Lists (ZeroKit Metal vs SwiftUI LazyVStack on 100k Feed!)
        ctrl.glassBlindTest = false
        ctrl.showSwiftUIFeedTwin = true
        ctrl.lab3Markdown.switchMode(.feed100k)
        ctrl.switchTab(.virtualFeedPinch)
        ctrl.syncSwiftUITwin()
        snapWindow("live-05-lists-split")

        // 6. Live 820×640 Minimum-Width Split Lists with Active Search Matches (verifies 2-row toolbar never drops search!)
        win.setContentSize(NSSize(width: 820, height: 640))
        ctrl.lab3Markdown.searchEditor.setText("Lofoten")
        ctrl.lab3Markdown.isSearchFocused = true
        ctrl.syncSwiftUITwin()
        snapWindow("live-06-lists-820pt-split-search")

        // 7 & 8. Controls 1:1 Metal vs Live Native SwiftUI (Active Key Window — Dark Aqua & Light Aqua)
        win.setContentSize(NSSize(width: 1280, height: 820))
        canvas.isLightMode = false
        win.appearance = NSAppearance(named: .darkAqua)
        ctrl.switchTab(.macOSControls)
        ctrl.syncSwiftUITwin()
        snapWindow("live-07-controls-dark-ab")

        canvas.isLightMode = true
        win.appearance = NSAppearance(named: .aqua)
        ctrl.syncSwiftUITwin()
        snapWindow("live-08-controls-light-ab")

        win.orderOut(nil)
    }
    app.delegate = runner
    withExtendedLifetime(runner) {
        app.run()
    }
}

@MainActor
private func runAXSelfVerification() throws {
    let app = NSApplication.shared
    app.setActivationPolicy(.accessory)

    let win = ZeroKitWindow(contentRect: NSRect(x: 100, y: 100, width: 1280, height: 820), title: "ZeroKit AX Verify")
    let canvas = try ZeroKitCanvasView(frame: NSRect(x: 0, y: 0, width: 1280, height: 820))
    let model = SwiftUIComparisonModel()
    let controller = ShowcaseController(swiftUIModel: model)
    controller.showSwiftUIDuel = false // Verify pure-Metal 1-NSView accessibility projection
    controller.canvasView = canvas
    controller.hostWindow = win
    canvas.controller = controller
    win.contentView = canvas
    win.orderFrontRegardless()

    // Trigger synchronous layout & render
    canvas.setFrameSize(NSSize(width: 1280, height: 820))

    let children = (canvas.accessibilityChildren() as? [ZeroKitAXElement]) ?? []
    guard !children.isEmpty else {
        fputs("FAIL: No NSAccessibility children projected\n", stderr)
        exit(1)
    }
    guard canvas.subviews.isEmpty else {
        fputs("FAIL: Expected 0 AppKit subviews inside ZeroKitCanvasView, found \(canvas.subviews.count)\n", stderr)
        exit(1)
    }

    // Press Lab 4 tab via NSAccessibility!
    guard let tab4 = children.first(where: { $0.regionID == "tab_text" }) else {
        fputs("FAIL: Missing AX element tab_text\n", stderr)
        exit(1)
    }
    _ = tab4.accessibilityPerformPress()
    canvas.setFrameSize(NSSize(width: 1281, height: 820))
    let lab4Children = (canvas.accessibilityChildren() as? [ZeroKitAXElement]) ?? []
    guard let mainEdAX = lab4Children.first(where: { $0.regionID == "lab4_main_editor" && $0.accessibilityRole() == .textArea }),
          lab4Children.contains(where: { $0.regionID == "lab4_search_field" && $0.accessibilityRole() == .textField }) else {
        fputs("FAIL: Missing AXTextArea/AXTextField after AX tab switch\n", stderr)
        exit(1)
    }
    let charCount = mainEdAX.accessibilityNumberOfCharacters()
    let prefix = mainEdAX.accessibilityString(for: NSRange(location: 0, length: 7)) ?? ""
    guard charCount > 50 && prefix == "ZeroKit" else {
        fputs("FAIL: AXTextArea text protocol mismatch (chars=\(charCount), prefix='\(prefix)')\n", stderr)
        exit(1)
    }
    let totalViews = canvas.totalWindowNSViewCount()
    guard totalViews == 1 else {
        fputs("FAIL: Expected exactly 1 window NSView, found \(totalViews)\n", stderr)
        exit(1)
    }
    print("PASS --verify-ax: \(totalViews) window NSView (0 subviews), \(children.count) Lab-1 AX nodes, AX press -> Lab 4 verified AXTextArea (\(charCount) chars, prefix='\(prefix)') + AXTextField (\(lab4Children.count) nodes).")
}

// MARK: - Interactive macOS Application Delegate

@MainActor
private final class ShatterOverlayWindow: NSWindow {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }
    /// Never let AppKit clamp or shift the borderless full-screen overlay below the macOS menu bar / notch.
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect {
        frameRect
    }
}

@MainActor
private final class ShowcaseAppDelegate: NSObject, NSApplicationDelegate {
    private var window: ZeroKitWindow?
    private var canvasView: ZeroKitCanvasView?
    private var shatterOverlayWindow: ShatterOverlayWindow?
    private var shatterOverlayCanvas: ZeroKitCanvasView?
    private var shatterPassthroughTimer: Timer?
    private var controller: ShowcaseController?
    private var swiftUIModel = SwiftUIComparisonModel()
    private var swiftUIHosting: NSHostingView<SwiftUIComparisonView>?
    private var swiftUIConstraints: [NSLayoutConstraint] = []

    func applicationDidFinishLaunching(_ notification: Notification) {
        setupMainMenu()

        let win = ZeroKitWindow(contentRect: NSRect(x: 0, y: 0, width: 1320, height: 840), title: "ZeroKit — Pure-Metal macOS UI Showcase")

        do {
            // Mount ZeroKitCanvasView directly as contentView -> genuinely 1 NSView in the window!
            let canvas = try ZeroKitCanvasView(frame: NSRect(x: 0, y: 0, width: 1320, height: 840))
            let ctrl = ShowcaseController(swiftUIModel: swiftUIModel)
            if let eraIdx = CommandLine.arguments.firstIndex(of: "--era"), eraIdx + 1 < CommandLine.arguments.count,
               let parsedEra = AppleUIEra.parseCLI(CommandLine.arguments[eraIdx + 1]) {
                ctrl.eraProgress = parsedEra
                ctrl.showEraScrubber = true
            }
            ctrl.canvasView = canvas
            ctrl.hostWindow = win
            ctrl.onSwiftUIModeChanged = { [weak self] mode in
                self?.layoutSwiftUITwin(mode: mode)
            }
            ctrl.onWindowShatterChanged = { [weak self] active in
                self?.setWindowShatterOverlay(active: active)
            }
            swiftUIModel.onBlindPickApple = { [weak ctrl] in
                ctrl?.handleBlindTestPick(pickedApple: true)
            }
            swiftUIModel.onBlindPickZeroKit = { [weak ctrl] in
                ctrl?.handleBlindTestPick(pickedApple: false)
            }
            canvas.controller = ctrl

            win.contentView = canvas
            win.makeKeyAndOrderFront(nil)
            win.makeFirstResponder(canvas)

            self.window = win
            self.canvasView = canvas
            self.controller = ctrl
            // Mount default side-by-side SwiftUI comparison cleanly on launch!
            ctrl.syncSwiftUITwin()
        } catch {
            fputs("Failed to initialize ZeroKit Metal compositor: \(error)\n", stderr)
            NSApp.terminate(nil)
        }

        NSApp.activate(ignoringOtherApps: true)
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }

    private func setWindowShatterOverlay(active: Bool) {
        guard let mainWin = window, let mainCanvas = canvasView, let ctrl = controller else { return }
        if active {
            guard shatterOverlayWindow == nil else { return }
            let screen = mainWin.screen ?? NSScreen.main
            let screenFrame = screen?.frame ?? NSRect(x: 0, y: 0, width: 1728, height: 1117)

            let overlayWin = ShatterOverlayWindow(
                contentRect: screenFrame,
                styleMask: [.borderless],
                backing: .buffered,
                defer: false
            )
            overlayWin.isOpaque = false
            overlayWin.backgroundColor = .clear
            overlayWin.hasShadow = false
            overlayWin.animationBehavior = .none
            overlayWin.level = .floating
            overlayWin.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
            overlayWin.setFrame(screenFrame, display: false)

            do {
                let overlayCanvas = try ZeroKitCanvasView(frame: NSRect(origin: .zero, size: overlayWin.frame.size))
                overlayCanvas.behindWindowMode = .transparentOverlay
                overlayCanvas.followSystemAppearance = mainCanvas.followSystemAppearance
                overlayCanvas.isLightMode = mainCanvas.isLightMode
                // Attach & lay out overlay canvas WITHOUT controller first so AppKit computes exact flipped view coords!
                overlayWin.contentView = overlayCanvas
                overlayCanvas.layoutSubtreeIfNeeded()

                let screenRect = mainWin.convertToScreen(mainCanvas.convert(mainCanvas.bounds, to: nil))
                let overlayRect = overlayCanvas.convert(overlayWin.convertFromScreen(screenRect), from: nil)
                let nativeTrafficCenters = mainWin.nativeStoplightFrames(in: mainCanvas).map {
                    CGPoint(x: $0.midX + overlayRect.origin.x, y: $0.midY + overlayRect.origin.y)
                }

                // Transfer EXCLUSIVE controller ownership to overlayCanvas so mainCanvas NEVER overwrites
                // simulation bounds or double-steps physics while hidden!
                mainCanvas.controller = nil
                self.shatterOverlayWindow = overlayWin
                self.shatterOverlayCanvas = overlayCanvas
                ctrl.canvasView = overlayCanvas

                ctrl.beginWindowShatter(
                    windowOriginPt: overlayRect.origin,
                    windowSizePt: mainCanvas.bounds.size,
                    canvasSizePt: overlayCanvas.bounds.size,
                    trafficLightCentersPt: nativeTrafficCenters.count == 3 ? nativeTrafficCenters : nil
                )

                overlayCanvas.controller = ctrl

                CATransaction.begin()
                CATransaction.setDisableActions(true)
                overlayWin.ignoresMouseEvents = false
                overlayWin.makeKeyAndOrderFront(nil)
                overlayWin.makeFirstResponder(overlayCanvas)
                // Force synchronous Metal presentation of exact pixel-identical Frame 0 BEFORE hiding mainWin!
                _ = overlayCanvas.presentSynchronously(force: true)
                mainWin.alphaValue = 0.0
                mainWin.ignoresMouseEvents = true
                CATransaction.commit()
                overlayCanvas.requestRender(immediateWake: true)
                startShatterPassthroughMonitor()
            } catch {
                mainCanvas.controller = ctrl
                ctrl.canvasView = mainCanvas
                ctrl.beginWindowShatter(windowOriginPt: .zero, windowSizePt: mainCanvas.bounds.size, canvasSizePt: mainCanvas.bounds.size)
            }
        } else {
            stopShatterPassthroughMonitor()
            if let overlayCanvas = shatterOverlayCanvas {
                mainCanvas.followSystemAppearance = overlayCanvas.followSystemAppearance
                mainCanvas.isLightMode = overlayCanvas.isLightMode
                overlayCanvas.controller = nil
            }
            ctrl.canvasView = mainCanvas
            mainCanvas.controller = ctrl
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            mainWin.alphaValue = 1.0
            mainWin.ignoresMouseEvents = false
            mainWin.makeKeyAndOrderFront(nil)
            mainWin.makeFirstResponder(mainCanvas)
            // Force synchronous Metal presentation of intact mainWin BEFORE removing overlayWin!
            _ = mainCanvas.presentSynchronously(force: true)
            shatterOverlayWindow?.orderOut(nil)
            CATransaction.commit()
            shatterOverlayWindow = nil
            shatterOverlayCanvas = nil
            mainCanvas.requestRender(immediateWake: true)
            NSApp.activate(ignoringOtherApps: true)
        }
    }

    /// Dynamically toggles `ignoresMouseEvents` on the transparent full-screen shatter overlay so every
    /// click, drag, and scroll outside an actual interactive ZeroKit control passes straight through to
    /// macOS windows and desktop icons behind it — while hovering any fallen control captures mouse cleanly!
    private func startShatterPassthroughMonitor() {
        stopShatterPassthroughMonitor()
        shatterPassthroughTimer = Timer.scheduledTimer(withTimeInterval: 1.0 / 60.0, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.updateShatterOverlayPassthrough()
            }
        }
        if let timer = shatterPassthroughTimer {
            RunLoop.main.add(timer, forMode: .common)
        }
        updateShatterOverlayPassthrough()
    }

    private func stopShatterPassthroughMonitor() {
        shatterPassthroughTimer?.invalidate()
        shatterPassthroughTimer = nil
    }

    private func updateShatterOverlayPassthrough() {
        guard let overlayWin = shatterOverlayWindow,
              let overlayCanvas = shatterOverlayCanvas,
              let ctrl = controller else { return }

        // While actively dragging a fallen pill or when a modal palette/popover is open, keep capturing mouse.
        if ctrl.windowShatter.isDraggingBody || ctrl.showCommandPalette || ctrl.showTelemetryPopover {
            if overlayWin.ignoresMouseEvents { overlayWin.ignoresMouseEvents = false }
            return
        }

        // Convert global Cocoa screen cursor (NSEvent.mouseLocation requires zero TCC permissions!) to ZeroKit pt.
        let mouseScreen = NSEvent.mouseLocation
        let frame = overlayWin.frame
        let overControl: Bool
        if frame.contains(mouseScreen) {
            let localPt = CGPoint(x: mouseScreen.x - frame.minX, y: frame.maxY - mouseScreen.y)
            if let hit = overlayCanvas.lastScene?.hitTest(pointPt: localPt), hit.isInteractive {
                overControl = true
            } else {
                overControl = false
            }
        } else {
            overControl = false
        }

        let shouldIgnore = !overControl
        if overlayWin.ignoresMouseEvents != shouldIgnore {
            overlayWin.ignoresMouseEvents = shouldIgnore
        }
    }

    private func layoutSwiftUITwin(mode: SwiftUIComparisonModel.Mode) {
        guard let canvas = canvasView else { return }
        NSLayoutConstraint.deactivate(swiftUIConstraints)
        swiftUIConstraints.removeAll()

        if mode == .hidden {
            if let existing = swiftUIHosting {
                let hostOwnedFocus = (window?.firstResponder as? NSView)?.isDescendant(of: existing) == true
                existing.removeFromSuperview()
                swiftUIHosting = nil
                if hostOwnedFocus || window?.firstResponder === window {
                    window?.makeFirstResponder(canvas)
                }
            }
            return
        }
        let host: NSHostingView<SwiftUIComparisonView>
        if let existing = swiftUIHosting {
            host = existing
        } else {
            host = NSHostingView(rootView: SwiftUIComparisonView(model: swiftUIModel))
            host.sizingOptions = []
            host.wantsLayer = true
            host.layer?.zPosition = 20
            host.translatesAutoresizingMaskIntoConstraints = false
            canvas.addSubview(host)
            swiftUIHosting = host
        }
        // Real Auto Layout constraints with sizingOptions=[] so SwiftUI twins never lock or force NSWindow bounds
        let topBarH: CGFloat = 62
        let footerBarH: CGFloat = 40
        switch mode {
        case .resizeDuelGrid, .feed10k, .collectionGrid, .controlsShowcase:
            swiftUIConstraints = [
                host.leadingAnchor.constraint(equalTo: canvas.centerXAnchor, constant: 1),
                host.trailingAnchor.constraint(equalTo: canvas.trailingAnchor),
                host.topAnchor.constraint(equalTo: canvas.topAnchor, constant: topBarH),
                host.bottomAnchor.constraint(equalTo: canvas.bottomAnchor, constant: -footerBarH)
            ]
        case .nativeGlassAB:
            // Exact shared responsive geometry matching ShowcaseLabs.swift:
            // stage.midY = H/2 + 34; cardW = min(440, 0.48 * W - 44.16); blind total width = 2 * cardW + 28 <= 908
            let isBlindOverlay = swiftUIModel.blindTest && !swiftUIModel.blindRevealed
            if isBlindOverlay {
                let wProp = host.widthAnchor.constraint(equalTo: canvas.widthAnchor, multiplier: 0.96, constant: -60.32)
                wProp.priority = .defaultLow
                let wMax = host.widthAnchor.constraint(lessThanOrEqualToConstant: 908)
                wMax.priority = .defaultHigh
                swiftUIConstraints = [
                    host.centerXAnchor.constraint(equalTo: canvas.centerXAnchor),
                    host.centerYAnchor.constraint(equalTo: canvas.centerYAnchor, constant: 34),
                    wProp,
                    wMax,
                    host.heightAnchor.constraint(equalToConstant: 196)
                ]
            } else {
                let wProp = host.widthAnchor.constraint(equalTo: canvas.widthAnchor, multiplier: 0.48, constant: -44.16)
                wProp.priority = .defaultLow
                let wMax = host.widthAnchor.constraint(lessThanOrEqualToConstant: 440)
                wMax.priority = .defaultHigh
                let xConstraint = (swiftUIModel.blindTest && swiftUIModel.blindSwapped)
                    ? host.trailingAnchor.constraint(equalTo: canvas.centerXAnchor, constant: -14)
                    : host.leadingAnchor.constraint(equalTo: canvas.centerXAnchor, constant: 14)
                swiftUIConstraints = [
                    xConstraint,
                    host.centerYAnchor.constraint(equalTo: canvas.centerYAnchor, constant: 34),
                    wProp,
                    wMax,
                    host.heightAnchor.constraint(equalToConstant: 196)
                ]
            }
        case .hidden:
            break
        }
        NSLayoutConstraint.activate(swiftUIConstraints)
    }

    private func setupMainMenu() {
        let mainMenu = NSMenu()
        let appItem = NSMenuItem()
        let appMenu = NSMenu()
        appMenu.addItem(withTitle: "Quit ZeroKit Showcase", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        appItem.submenu = appMenu
        mainMenu.addItem(appItem)

        let editItem = NSMenuItem()
        let editMenu = NSMenu(title: "Edit")
        editMenu.addItem(withTitle: "Undo", action: #selector(ZeroKitCanvasView.undo(_:)), keyEquivalent: "z")
        let redo = editMenu.addItem(withTitle: "Redo", action: #selector(ZeroKitCanvasView.redo(_:)), keyEquivalent: "Z")
        redo.keyEquivalentModifierMask = [.command, .shift]
        editMenu.addItem(.separator())
        editMenu.addItem(withTitle: "Cut", action: #selector(ZeroKitCanvasView.cut(_:)), keyEquivalent: "x")
        editMenu.addItem(withTitle: "Copy", action: #selector(ZeroKitCanvasView.copy(_:)), keyEquivalent: "c")
        editMenu.addItem(withTitle: "Paste", action: #selector(ZeroKitCanvasView.paste(_:)), keyEquivalent: "v")
        editMenu.addItem(withTitle: "Select All", action: #selector(ZeroKitCanvasView.selectAll(_:)), keyEquivalent: "a")
        editItem.submenu = editMenu
        mainMenu.addItem(editItem)

        NSApp.mainMenu = mainMenu
    }

    func applicationWillTerminate(_ notification: Notification) {
        stopShatterPassthroughMonitor()
        controller?.lab3Markdown.benchmarkRunner.stop()
    }
}

private enum AgentInspectError: Error, CustomStringConvertible {
    case invalidTab(String)
    case invalidSubmode(String)
    case invalidActionsJSON(String)

    var description: String {
        switch self {
        case .invalidTab(let t):
            return "Invalid --tab '\(t)'. Valid tabs: grid, lists, glass, motion, canvas, controls, text, timemachine, agent."
        case .invalidSubmode(let s):
            return "Invalid --submode '\(s)'. Valid submodes: feed, 100k, 10mb, 100mb, stream, benchmark, liquid, reflow, reflow3d, reflow_ar, swipe, shatter, shatter_window, vector, edr, sheet, xray, headless, 1984, 1997, 2001, 2009, 2007, 2014, 2026."
        case .invalidActionsJSON(let msg):
            return "Invalid --actions JSON: \(msg)"
        }
    }
}

private func verifyNonBlankFramebuffer(_ image: CGImage) -> (passed: Bool, lumaRange: Double) {
    let w = image.width
    let h = image.height
    guard w > 0, h > 0 else { return (false, 0) }
    let sampleW = min(64, w)
    let sampleH = min(64, h)
    var buf = [UInt8](repeating: 0, count: sampleW * sampleH * 4)
    guard let ctx = CGContext(
        data: &buf,
        width: sampleW,
        height: sampleH,
        bitsPerComponent: 8,
        bytesPerRow: sampleW * 4,
        space: CGColorSpaceCreateDeviceRGB(),
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
    ) else { return (false, 0) }
    ctx.interpolationQuality = .low
    ctx.draw(image, in: CGRect(x: 0, y: 0, width: sampleW, height: sampleH))
    var minLuma = 255.0
    var maxLuma = 0.0
    var nonZeroAlpha = 0
    for i in stride(from: 0, to: buf.count, by: 4) {
        let a = buf[i + 3]
        if a > 0 { nonZeroAlpha += 1 }
        let luma = 0.2126 * Double(buf[i]) + 0.7152 * Double(buf[i + 1]) + 0.0722 * Double(buf[i + 2])
        if luma < minLuma { minLuma = luma }
        if luma > maxLuma { maxLuma = luma }
    }
    let range = max(0, maxLuma - minLuma)
    return (nonZeroAlpha > 0 && range >= 4.0, (range * 10).rounded() / 10)
}

@MainActor
private func runAgentInspect(args: [String]) throws {
    func argValue(_ flag: String) -> String? {
        guard let i = args.firstIndex(of: flag), i + 1 < args.count else { return nil }
        return args[i + 1]
    }

    let tabName = (argValue("--tab") ?? "lists").lowercased()
    let submodeName = (argValue("--submode") ?? "").lowercased()
    let isLight = args.contains("--light")
    let assertInvariants = args.contains("--assert-invariants")
    let recordChrome = args.contains("--record-chrome")
    let screenshotPath = argValue("--screenshot")
    let actionsJSON = argValue("--actions")

    var vpW: CGFloat = 1280
    var vpH: CGFloat = 820
    if let sz = argValue("--size") {
        let parts = sz.lowercased().split(separator: "x")
        if parts.count == 2, let w = Double(parts[0]), let h = Double(parts[1]), w >= 320, h >= 240 {
            vpW = CGFloat(w)
            vpH = CGFloat(h)
        }
    }

    guard let device = MTLCreateSystemDefaultDevice() else {
        throw CompositorError.failedToCreateCommandQueue
    }
    let canvas = try ZeroKitCanvasView(frame: NSRect(x: 0, y: 0, width: vpW, height: vpH), device: device)
    let swiftUIModel = SwiftUIComparisonModel()
    let controller = ShowcaseController(swiftUIModel: swiftUIModel)
    controller.canvasView = canvas
    canvas.controller = controller
    canvas.followSystemAppearance = false
    canvas.isLightMode = isLight
    controller.showCommandPalette = false
    controller.showHeadlessWindowChrome = recordChrome

    switch tabName {
    case "grid": controller.activeTab = .collectionGrid
    case "lists": controller.activeTab = .virtualFeedPinch
    case "glass": controller.activeTab = .liquidGlassMedia
    case "motion": controller.activeTab = .beyondCoreAnimation
    case "canvas", "whiteboard", "tldraw": controller.activeTab = .infiniteCanvas
    case "blueprints", "gallery", "shadcn": controller.activeTab = .blueprints
    case "controls": controller.activeTab = .macOSControls
    case "text": controller.activeTab = .textImeAccessibility
    case "timemachine", "time-machine": controller.activeTab = .timeMachine
    case "agent": controller.activeTab = .idleAndAgent
    default: throw AgentInspectError.invalidTab(tabName)
    }

    if !submodeName.isEmpty {
        switch (controller.activeTab, submodeName) {
        case (.virtualFeedPinch, "feed"), (.virtualFeedPinch, "100k"):
            controller.lab3Markdown.switchMode(.feed100k)
        case (.virtualFeedPinch, "10mb"):
            controller.lab3Markdown.switchMode(.doc10MB)
        case (.virtualFeedPinch, "100mb"):
            controller.lab3Markdown.switchMode(.doc100MB)
        case (.virtualFeedPinch, "stream"):
            controller.lab3Markdown.switchMode(.stream)
        case (.virtualFeedPinch, "benchmark"):
            controller.lab3Markdown.switchMode(.benchmark)
        case (.beyondCoreAnimation, "liquid"):
            controller.lab7Motion.mode = .metaballs
        case (.infiniteCanvas, "stress"):
            controller.lab14Canvas.spawnStressCity(count: 500)
        case (.infiniteCanvas, "gpu"):
            controller.lab14Canvas.gpuBackdropEnabled = true
            controller.canvasGPUWave.time = 1.4
            _ = controller.canvasGPUWave.warmUp(device: canvas.compositor.device)
        case (.blueprints, "table"), (.blueprints, "data-table"):
            controller.lab15Blueprints.active = .dataTable
        case (.blueprints, "settings"), (.blueprints, "themes"):
            controller.lab15Blueprints.active = .settings
        case (.blueprints, "kanban"):
            controller.lab15Blueprints.active = .kanban
        case (.blueprints, "editor"):
            controller.lab15Blueprints.active = .editor
        case (.blueprints, "nodes"), (.blueprints, "node-graph"):
            controller.lab15Blueprints.active = .nodeGraph
        case (.blueprints, "split"), (.blueprints, "split-inspector"):
            controller.lab15Blueprints.active = .splitInspector
        case (.blueprints, "inspect"):
            controller.lab15Blueprints.active = .settings
            controller.inspectorOverlay.isEnabled = true
            controller.lab15Blueprints.isInspectorEnabled = true
        case (.beyondCoreAnimation, "reflow"):
            controller.lab7Motion.mode = .reflow
            controller.lab10Living.set3DMode(false, immediate: true)
            controller.lab10Living.setARMode(false, immediate: true)
        case (.beyondCoreAnimation, "reflow3d"):
            controller.lab7Motion.mode = .reflow
            controller.lab10Living.set3DMode(true, immediate: true)
        case (.beyondCoreAnimation, "reflow_ar"), (.beyondCoreAnimation, "ar"):
            controller.lab7Motion.mode = .reflow
            controller.lab10Living.setARMode(true, immediate: true)
        case (.beyondCoreAnimation, "swipe"):
            controller.lab7Motion.mode = .springChoreography
        case (.beyondCoreAnimation, "shatter"):
            controller.lab7Motion.mode = .shardDissolve
        case (.beyondCoreAnimation, "vector"), (.beyondCoreAnimation, "edr"):
            controller.lab7Motion.mode = .vectorEDR
        case (.beyondCoreAnimation, "shatter_window"):
            controller.lab7Motion.mode = .shardDissolve
            // Prime 1 frame so exact home rects are captured, then shatter all live components!
            _ = try? canvas.captureHeadlessSnapshot(scaleOverride: 2.0)
            controller.beginWindowShatter(windowOriginPt: .zero, windowSizePt: canvas.bounds.size, canvasSizePt: canvas.bounds.size)
        case (.collectionGrid, "sheet"):
            controller.lab6Grid.viewMode = .millionCells
        case (.collectionGrid, "calendar"):
            controller.lab6Grid.viewMode = .calendar
        case (.timeMachine, "1984"): controller.lab12TimeMachine.eraProgress = 0.0
        case (.timeMachine, "1997"): controller.lab12TimeMachine.eraProgress = 1.0
        case (.timeMachine, "2001"): controller.lab12TimeMachine.eraProgress = 2.0
        case (.timeMachine, "2009"), (.timeMachine, "snowleopard"), (.timeMachine, "snow-leopard"), (.timeMachine, "2007"), (.timeMachine, "leopard"): controller.lab12TimeMachine.eraProgress = 3.0
        case (.timeMachine, "2014"): controller.lab12TimeMachine.eraProgress = 4.0
        case (.timeMachine, "2026"): controller.lab12TimeMachine.eraProgress = 5.0
        case (.idleAndAgent, "xray"):
            controller.agentSubMode = .clickXRay
            controller.lab10Living.subMode = .ghostClickXRay
        case (.idleAndAgent, "headless"):
            controller.agentSubMode = .headless
        default:
            throw AgentInspectError.invalidSubmode("\(submodeName)' for tab '\(tabName)")
        }
    }

    var simTime: CFTimeInterval = 1.0
    var snap = try canvas.captureHeadlessSnapshot(scaleOverride: 2.0)
    var actionLog: [[String: Any]] = []
    var failedDiagnoses: [[String: Any]] = []
    var failedActions: [[String: Any]] = []
    var exercisedStreamAnchor = false
    var recordFrameIndex = 0

    func writeFramePNG(_ img: CGImage, to dir: String, index: Int) throws {
        let fm = FileManager.default
        if !fm.fileExists(atPath: dir) {
            try fm.createDirectory(atPath: dir, withIntermediateDirectories: true)
        }
        let path = String(format: "%@/frame_%05d.png", dir, index)
        try savePNG(img, to: URL(fileURLWithPath: path))
    }

    if let actionsJSON {
        guard let data = actionsJSON.data(using: .utf8),
              let parsed = try JSONSerialization.jsonObject(with: data) as? [[String: Any]] else {
            throw AgentInspectError.invalidActionsJSON("Expected a JSON array of action objects.")
        }
        for act in parsed {
            let op = (act["op"] as? String ?? "").lowercased()
            switch op {
            case "set_era":
                let era = Float(act["era"] as? Double ?? 5.0)
                let sync = (act["sync"] as? Bool) ?? false
                controller.lab12TimeMachine.eraProgress = era
                controller.lab12TimeMachine.temporalVortexEnabled = sync
                controller.eraProgress = sync ? era : AppleUIEra.maxProgress
                snap = try canvas.captureHeadlessSnapshot(scaleOverride: 2.0)
                actionLog.append(["op": "set_era", "era": Double(era), "sync": sync, "ok": true])

            case "record":
                guard let dir = act["dir"] as? String, !dir.isEmpty else {
                    let rec: [String: Any] = ["op": "record", "ok": false, "reason": "missingDir"]
                    actionLog.append(rec)
                    failedActions.append(rec)
                    continue
                }
                let frames = max(1, min(1800, act["frames"] as? Int ?? 60))
                let dt = Float(act["dt"] as? Double ?? (1.0 / 30.0))
                let recScale = Float(act["scale"] as? Double ?? 2.0)
                let eraFrom = act["eraFrom"] as? Double
                let eraTo = act["eraTo"] as? Double
                let syncEra = (act["syncEra"] as? Bool) ?? false
                let fromX = act["fromX"] as? Double
                let fromY = act["fromY"] as? Double
                let toX = act["toX"] as? Double
                let toY = act["toY"] as? Double
                for f in 0..<frames {
                    let u = frames > 1 ? Double(f) / Double(frames - 1) : 1.0
                    let smooth = u * u * (3.0 - 2.0 * u)
                    if let ef = eraFrom, let et = eraTo {
                        let e = Float(ef + (et - ef) * smooth)
                        controller.lab12TimeMachine.eraProgress = e
                        controller.lab12TimeMachine.temporalVortexEnabled = syncEra
                        controller.eraProgress = syncEra ? e : AppleUIEra.maxProgress
                    }
                    if let fx = fromX, let fy = fromY, let tx = toX, let ty = toY {
                        let pt = CGPoint(x: fx + (tx - fx) * smooth, y: fy + (ty - fy) * smooth)
                        let hit = snap.scene.hitTest(pointPt: pt)
                        canvas.setSyntheticPointer(pt, hoveredID: hit?.id)
                        controller.handleHover(id: hit?.id, pointerPt: pt)
                    }
                    simTime += Double(dt)
                    _ = controller.step(dt: dt, viewportPt: canvas.bounds.size, now: simTime)
                    snap = try canvas.captureHeadlessSnapshot(scaleOverride: recScale)
                    try writeFramePNG(snap.image, to: dir, index: recordFrameIndex)
                    recordFrameIndex += 1
                }
                actionLog.append(["op": "record", "frames": frames, "totalFrames": recordFrameIndex, "ok": true])

            case "hover":
                if let clear = act["clear"] as? Bool, clear {
                    canvas.setSyntheticPointer(nil, hoveredID: nil)
                    controller.handleHover(id: nil, pointerPt: nil)
                } else if let x = act["x"] as? Double, let y = act["y"] as? Double {
                    let pt = CGPoint(x: x, y: y)
                    let hit = snap.scene.hitTest(pointPt: pt)
                    canvas.setSyntheticPointer(pt, hoveredID: hit?.id)
                    controller.handleHover(id: hit?.id, pointerPt: pt)
                } else if let targetID = act["id"] as? String,
                          let hit = snap.scene.hitRegions.last(where: { $0.id == targetID }) {
                    let pt = hit.screenCenterPt
                    canvas.setSyntheticPointer(pt, hoveredID: targetID)
                    controller.handleHover(id: targetID, pointerPt: pt)
                }
                snap = try canvas.captureHeadlessSnapshot(scaleOverride: 2.0)
                actionLog.append(["op": "hover", "ok": true])

            case "drag":
                guard let fx = act["fromX"] as? Double, let fy = act["fromY"] as? Double,
                      let tx = act["toX"] as? Double, let ty = act["toY"] as? Double else {
                    let rec: [String: Any] = ["op": "drag", "ok": false, "reason": "missingCoords"]
                    actionLog.append(rec)
                    failedActions.append(rec)
                    continue
                }
                let frames = max(2, min(600, act["frames"] as? Int ?? 30))
                let dt = Float(act["dt"] as? Double ?? (1.0 / 30.0))
                let dir = act["dir"] as? String
                let recScale = Float(act["scale"] as? Double ?? 2.0)
                let startPt = CGPoint(x: fx, y: fy)
                canvas.setSyntheticPointer(startPt, hoveredID: nil)
                _ = controller.handlePointerDown(pointPt: startPt, clickCount: 1, modifiers: [])
                for f in 0..<frames {
                    let u = Double(f) / Double(frames - 1)
                    let smooth = u * u * (3.0 - 2.0 * u)
                    let pt = CGPoint(x: fx + (tx - fx) * smooth, y: fy + (ty - fy) * smooth)
                    canvas.setSyntheticPointer(pt, hoveredID: nil)
                    controller.handlePointerDrag(pointPt: pt)
                    simTime += Double(dt)
                    _ = controller.step(dt: dt, viewportPt: canvas.bounds.size, now: simTime)
                    snap = try canvas.captureHeadlessSnapshot(scaleOverride: recScale)
                    if let dir, !dir.isEmpty {
                        try writeFramePNG(snap.image, to: dir, index: recordFrameIndex)
                        recordFrameIndex += 1
                    }
                }
                let endPt = CGPoint(x: tx, y: ty)
                controller.handlePointerUp(pointPt: endPt)
                snap = try canvas.captureHeadlessSnapshot(scaleOverride: recScale)
                actionLog.append(["op": "drag", "frames": frames, "ok": true])

            case "step":
                let frames = max(1, min(600, act["frames"] as? Int ?? 1))
                let dt = Float(act["dt"] as? Double ?? (1.0 / 120.0))
                for _ in 0..<frames {
                    simTime += Double(dt)
                    _ = controller.step(dt: dt, viewportPt: canvas.bounds.size, now: simTime)
                }
                snap = try canvas.captureHeadlessSnapshot(scaleOverride: 2.0)
                actionLog.append(["op": "step", "frames": frames, "dt": Double(dt), "ok": true])

            case "resize":
                let nw = CGFloat(act["width"] as? Double ?? Double(canvas.bounds.width))
                let nh = CGFloat(act["height"] as? Double ?? Double(canvas.bounds.height))
                canvas.frame = NSRect(x: 0, y: 0, width: max(320, nw), height: max(240, nh))
                snap = try canvas.captureHeadlessSnapshot(scaleOverride: 2.0)
                actionLog.append(["op": "resize", "width": Double(canvas.bounds.width), "height": Double(canvas.bounds.height), "ok": true])

            case "scroll":
                let dy = Float(act["dy"] as? Double ?? 0)
                // Deliver a real 2-phase trackpad scroll (began+delta, then terminal ended=true)
                // because SpringPhysics treats ended=true as gesture release with no delta!
                controller.handleVerticalScroll(deltaY: dy, isPrecise: true, began: true, ended: false, viewportPt: canvas.bounds.size)
                controller.handleVerticalScroll(deltaY: 0, isPrecise: true, began: false, ended: true, viewportPt: canvas.bounds.size)
                snap = try canvas.captureHeadlessSnapshot(scaleOverride: 2.0)
                actionLog.append(["op": "scroll", "dy": Double(dy), "ok": true])

            case "type":
                guard let text = act["text"] as? String, !text.isEmpty else {
                    let rec: [String: Any] = ["op": "type", "ok": false, "reason": "missingText"]
                    actionLog.append(rec)
                    failedActions.append(rec)
                    continue
                }
                if controller.activeTextInputContext != nil {
                    controller.mutateActiveTextEditor { ed in
                        ed.insertText(text)
                    }
                    snap = try canvas.captureHeadlessSnapshot(scaleOverride: 2.0)
                    actionLog.append(["op": "type", "text": text, "ok": true])
                } else {
                    let rec: [String: Any] = ["op": "type", "text": text, "ok": false, "reason": "noActiveTextEditor"]
                    actionLog.append(rec)
                    failedActions.append(rec)
                }

            case "key":
                let keyName = (act["key"] as? String ?? "").lowercased()
                var mods: KeyModifiers = []
                if (act["cmd"] as? Bool) == true { mods.insert(.command) }
                if (act["shift"] as? Bool) == true { mods.insert(.shift) }
                if (act["option"] as? Bool) == true { mods.insert(.option) }
                let mapped: (UInt16, String)? = {
                    switch keyName {
                    case "return", "enter": return (36, "\r")
                    case "escape", "esc": return (53, "\u{1B}")
                    case "tab": return (48, "\t")
                    case "backspace", "delete": return (51, "\u{7F}")
                    case "space": return (49, " ")
                    case "up": return (126, "")
                    case "down": return (125, "")
                    case "left": return (123, "")
                    case "right": return (124, "")
                    case "k": return (40, "k")
                    case "f": return (3, "f")
                    case "e": return (14, "e")
                    default: return nil
                    }
                }()
                guard let (keyCode, chars) = mapped else {
                    let rec: [String: Any] = ["op": "key", "key": keyName, "ok": false, "reason": "unsupportedKey"]
                    actionLog.append(rec)
                    failedActions.append(rec)
                    continue
                }
                let activeTextBefore = controller.activeTextInputContext
                let hasTextDelegate = (controller.textInputDelegate != nil)
                var handled: Bool
                if keyCode == 53 && (activeTextBefore != nil || hasTextDelegate) && canvas.hasMarkedText() {
                    canvas.setMarkedText(
                        "",
                        selectedRange: NSRange(location: 0, length: 0),
                        replacementRange: NSRange(location: NSNotFound, length: 0)
                    )
                    handled = true
                } else {
                    handled = controller.handleKeyDown(KeyEvent(keyCode: keyCode, characters: chars, charactersIgnoringModifiers: chars, modifiers: mods))
                }
                if !handled && (keyName == "return" || keyName == "enter") && controller.activeTextInputContext != nil {
                    controller.handleTextInputSubmit()
                    handled = true
                }
                snap = try canvas.captureHeadlessSnapshot(scaleOverride: 2.0)
                if handled {
                    actionLog.append(["op": "key", "key": keyName, "ok": true, "handled": true])
                } else {
                    let rec: [String: Any] = ["op": "key", "key": keyName, "ok": false, "handled": false, "reason": "keyNotHandled"]
                    actionLog.append(rec)
                    failedActions.append(rec)
                }

            case "click", "diagnose_click":
                let targetID = act["id"] as? String
                var clickPt: CGPoint? = nil
                if let tid = targetID {
                    guard let region = snap.scene.hitRegions.first(where: { $0.id == tid }) else {
                        let rec: [String: Any] = ["op": op, "target": tid, "ok": false, "reason": "targetNotInScene"]
                        actionLog.append(rec)
                        failedDiagnoses.append(rec)
                        continue
                    }
                    if abs(region.bodyAngleRad) > 1e-5 {
                        clickPt = region.screenCenterPt
                    } else {
                        let eff = region.clipRectPt.map { region.rectPt.intersection($0) } ?? region.rectPt
                        if eff.isNull || eff.width <= 0.5 || eff.height <= 0.5 {
                            let rec: [String: Any] = ["op": op, "target": tid, "ok": false, "reason": "clippedOutOfViewport"]
                            actionLog.append(rec)
                            failedDiagnoses.append(rec)
                            continue
                        }
                        clickPt = CGPoint(x: eff.midX, y: eff.midY)
                    }
                } else if let x = act["x"] as? Double, let y = act["y"] as? Double {
                    clickPt = CGPoint(x: x, y: y)
                }
                guard let pt = clickPt else {
                    let rec: [String: Any] = ["op": op, "target": targetID ?? "unknown", "ok": false, "reason": "missingTargetOrPoint"]
                    actionLog.append(rec)
                    failedActions.append(rec)
                    continue
                }
                let minZ = canvas.activeModalMinZOrder
                let eligibleRegions = minZ.map { mz in snap.scene.hitRegions.filter { $0.zOrder >= mz } } ?? snap.scene.hitRegions
                var diagDict: [String: Any] = [:]
                var reachable = true
                if let tid = targetID {
                    let diag = RenderScene.diagnoseClick(in: eligibleRegions, at: pt, intendedTargetID: tid)
                    reachable = diag.reachable
                    diagDict = [
                        "target": diag.target,
                        "pointPt": diag.pointPt,
                        "visible": diag.visible,
                        "enabled": diag.enabled,
                        "reachable": diag.reachable,
                        "actualWinner": diag.actualWinner as Any,
                        "interceptedBy": diag.interceptedBy as Any,
                        "reason": diag.reason,
                        "candidateCount": diag.candidateCount
                    ]
                    if !diag.reachable {
                        failedDiagnoses.append(diagDict)
                    }
                }
                if op == "click" && reachable {
                    if targetID == "stream_trigger_above_expand" {
                        exercisedStreamAnchor = true
                    }
                    let hit = snap.scene.hitTest(pointPt: pt, minZOrder: minZ)
                    let consumed = controller.handlePointerDown(pointPt: pt, clickCount: 1, modifiers: [])
                    controller.handlePointerUp(pointPt: pt)
                    if !consumed, let hid = hit?.actionID {
                        controller.handleAction(id: hid, pointPt: pt, modifiers: [], clickCount: 1)
                    }
                    snap = try canvas.captureHeadlessSnapshot(scaleOverride: 2.0)
                }
                actionLog.append([
                    "op": op,
                    "target": targetID ?? "\(Int(pt.x)),\(Int(pt.y))",
                    "ok": reachable,
                    "diagnostic": diagDict
                ])

            default:
                let rec: [String: Any] = ["op": op, "ok": false, "reason": "unsupportedOp"]
                actionLog.append(rec)
                failedActions.append(rec)
            }
        }
    }

    if let screenshotPath {
        try savePNG(snap.image, to: URL(fileURLWithPath: screenshotPath))
    }

    // Query real NSAccessibility hierarchy via ZeroKitAccessibilityBridge
    let axBridge = ZeroKitAccessibilityBridge(hostView: canvas)
    let axChildren = (axBridge.children() as? [ZeroKitAXElement]) ?? []
    var axRoleSet = Set<String>()
    var axTotalNodeCount = 0
    func serializeAX(_ el: ZeroKitAXElement) -> [String: Any] {
        axTotalNodeCount += 1
        let roleRaw = el.accessibilityRole()?.rawValue ?? "AXUnknown"
        axRoleSet.insert(roleRaw)
        let sub = (el.accessibilityChildren() as? [ZeroKitAXElement]) ?? []
        var node: [String: Any] = [
            "id": el.regionID,
            "role": roleRaw,
            "label": el.accessibilityLabel() ?? "",
            "enabled": el.isAccessibilityEnabled(),
            "childCount": sub.count
        ]
        if let val = el.accessibilityValue() as? String, !val.isEmpty {
            node["value"] = val
        }
        if !sub.isEmpty {
            node["children"] = sub.map { serializeAX($0) }
        }
        return node
    }
    let axTreeDTO = axChildren.map { serializeAX($0) }

    let hitRegionsDTO: [[String: Any]] = snap.scene.hitRegions.map { r in
        [
            "id": r.id,
            "role": r.role.rawValue,
            "axRole": ZeroKitAXElement.exportedRoleName(for: r.role),
            "label": r.label,
            "value": r.value ?? "",
            "rect": [
                "x": (Double(r.rectPt.origin.x) * 10).rounded() / 10,
                "y": (Double(r.rectPt.origin.y) * 10).rounded() / 10,
                "w": (Double(r.rectPt.width) * 10).rounded() / 10,
                "h": (Double(r.rectPt.height) * 10).rounded() / 10
            ],
            "zOrder": r.zOrder,
            "isSelected": r.isSelected,
            "isEnabled": r.isEnabled,
            "isInteractive": r.isInteractive
        ]
    }

    var checks: [[String: Any]] = []
    let fbCheck = verifyNonBlankFramebuffer(snap.image)
    checks.append(["name": "non_empty_framebuffer", "passed": fbCheck.passed, "lumaRange": fbCheck.lumaRange])
    let hasAX = !axChildren.isEmpty
    checks.append(["name": "non_empty_ax_projection", "passed": hasAX, "topLevelCount": axChildren.count, "totalNodes": axTotalNodeCount])
    let noGhostFailures = failedDiagnoses.isEmpty
    checks.append(["name": "zero_ghost_click_occlusions", "passed": noGhostFailures, "failures": failedDiagnoses.count])
    let allActionsOK = failedActions.isEmpty
    checks.append(["name": "all_actions_succeeded", "passed": allActionsOK, "failures": failedActions.count])
    let gpuWithinBudget = snap.metrics.cpuEncodeMs < 8.33
    checks.append(["name": "cpu_encode_under_120hz_budget", "passed": gpuWithinBudget, "cpuEncodeMs": snap.metrics.cpuEncodeMs])

    var streamTelemetry: [String: Any]? = nil
    if controller.activeTab == .virtualFeedPinch && controller.lab3Markdown.listMode == .stream {
        let st = controller.lab3Markdown.streamingTranscript
        let diffDecision = st.entries.first(where: { $0.id == "stream_diff_1" })?.diffDecision.rawValue ?? "pending"
        let anchorExercised = exercisedStreamAnchor || st.lastAnchorAdjustCount > 0 || !st.isAutoFollow
        if anchorExercised {
            let anchorOK = st.lastAnchorAdjustCount > 0 && st.maxAnchorDriftPt < 0.5
            checks.append([
                "name": "stream_scroll_anchor_zero_drift",
                "passed": anchorOK,
                "maxAnchorDriftPt": Double(st.maxAnchorDriftPt),
                "anchorAdjustCount": st.lastAnchorAdjustCount,
                "anchorVerified": anchorOK
            ])
        }
        streamTelemetry = [
            "elapsedSec": (st.elapsedSec * 1000).rounded() / 1000,
            "totalStreamedTokens": st.totalStreamedTokens,
            "liveTokensPerSec": st.liveTokensPerSec,
            "scrollOffset": (Double(st.scroll.offset) * 10).rounded() / 10,
            "maxScrollOffset": (Double(st.scroll.maxOffset) * 10).rounded() / 10,
            "maxAnchorDriftPt": Double(st.maxAnchorDriftPt),
            "anchorAdjustCount": st.lastAnchorAdjustCount,
            "anchorVerified": st.lastAnchorAdjustCount > 0 && st.maxAnchorDriftPt < 0.5,
            "isAutoFollow": st.isAutoFollow,
            "diffDecision": diffDecision
        ]
    }

    let allPassed = checks.allSatisfy { ($0["passed"] as? Bool) == true }
    var out: [String: Any] = [
        "tab": tabName,
        "submode": submodeName,
        "viewportPt": ["w": Double(canvas.bounds.width), "h": Double(canvas.bounds.height)],
        "pixelSize": ["w": snap.image.width, "h": snap.image.height],
        "scale": 2.0,
        "isLightMode": canvas.isLightMode,
        "metrics": [
            "cpuEncodeMs": snap.metrics.cpuEncodeMs,
            "gpuExecMs": snap.metrics.gpuExecMs,
            "drawCalls": snap.metrics.drawCalls,
            "uiInstances": snap.metrics.uiInstances,
            "glyphQuads": snap.metrics.glyphQuads
        ],
        "axProjection": [
            "topLevelCount": axChildren.count,
            "totalNodeCount": axTotalNodeCount,
            "exportedRoles": axRoleSet.sorted(),
            "tree": axTreeDTO
        ],
        "hitRegionCount": hitRegionsDTO.count,
        "hitRegions": hitRegionsDTO,
        "actionLog": actionLog,
        "invariants": [
            "allPassed": allPassed,
            "checks": checks
        ]
    ]
    if let streamTelemetry {
        out["streamTelemetry"] = streamTelemetry
    }
    if let screenshotPath {
        out["screenshotPath"] = screenshotPath
    }

    let jsonData = try JSONSerialization.data(withJSONObject: out, options: [.prettyPrinted, .sortedKeys])
    print(String(data: jsonData, encoding: .utf8) ?? "{}")
    if assertInvariants && !allPassed {
        fputs("Agent inspect invariant assertion failed.\n", stderr)
        exit(1)
    }
}

// MARK: - Entry Point

ShowcaseShaderSource.register()

let args = CommandLine.arguments
if args.contains("--agent-inspect") {
    do {
        try MainActor.assumeIsolated { try runAgentInspect(args: args) }
        exit(0)
    } catch {
        fputs("Agent inspect failed: \(error)\n", stderr)
        exit(1)
    }
} else if args.contains("--benchmark") {
    do {
        try MainActor.assumeIsolated { try runHeadlessBenchmark() }
        exit(0)
    } catch {
        fputs("Benchmark failed: \(error)\n", stderr)
        exit(1)
    }
} else if args.contains("--benchmark-markdown") {
    do {
        try MainActor.assumeIsolated { try runMarkdown100MBBenchmark() }
        exit(0)
    } catch {
        fputs("Markdown benchmark failed: \(error)\n", stderr)
        exit(1)
    }
} else if let idx = args.firstIndex(of: "--capture-dir"), idx + 1 < args.count {
    let dir = args[idx + 1]
    do {
        try MainActor.assumeIsolated { try runHeadlessCaptures(outputDir: dir) }
        exit(0)
    } catch {
        fputs("Capture failed: \(error)\n", stderr)
        exit(1)
    }
} else if let idx = args.firstIndex(of: "--capture-eras-dir"), idx + 1 < args.count {
    let dir = args[idx + 1]
    do {
        try MainActor.assumeIsolated { try runEraCaptures(outputDir: dir) }
        exit(0)
    } catch {
        fputs("Era capture failed: \(error)\n", stderr)
        exit(1)
    }
} else if let idx = args.firstIndex(of: "--capture-live-dir"), idx + 1 < args.count {
    let dir = args[idx + 1]
    do {
        try MainActor.assumeIsolated { try runLiveWindowCaptures(outputDir: dir) }
        exit(0)
    } catch {
        fputs("Live capture failed: \(error)\n", stderr)
        exit(1)
    }
} else if args.contains("--verify-ax") {
    do {
        try MainActor.assumeIsolated { try runAXSelfVerification() }
        exit(0)
    } catch {
        fputs("AX verification failed: \(error)\n", stderr)
        exit(1)
    }
} else {
    MainActor.assumeIsolated {
        let app = NSApplication.shared
        app.setActivationPolicy(.regular)
        let delegate = ShowcaseAppDelegate()
        app.delegate = delegate
        withExtendedLifetime(delegate) {
            app.run()
        }
    }
}
