import CoreGraphics
import Darwin
import Foundation
import Metal
import QuartzCore
import ZeroKitCore

extension ZeroKitCLI {
    // MARK: - Scenario-Based Performance Harness (`zerokit perf`)

    struct PerfScenarioStats: Codable {
        let scenario: String
        let frames: Int
        let sceneBuildP50Ms: Double
        let sceneBuildP95Ms: Double
        let cpuEncodeP50Ms: Double
        let cpuEncodeP95Ms: Double
        let gpuExecP50Ms: Double
        let gpuExecP95Ms: Double
        let gpuValidSamples: Int
        let drawCalls: Int
        let cachedGlyphs: Int
    }

    struct PerfReport: Codable {
        let device: String
        let scenarios: [PerfScenarioStats]
        let rssMB: Double
        let physFootprintMB: Double
        let passed: Bool
        let regressions: [String]
    }

    static func runPerf(_ args: [String]) -> Int32 {
        var scenario = "all"
        var frames = 90
        var baselinePath: String? = nil
        var saveBaselinePath: String? = nil
        var thresholdPct: Double = 25.0
        var asJSON = false

        var i = 0
        while i < args.count {
            let a = args[i]
            func nextVal(_ flag: String) -> String? {
                guard i + 1 < args.count, !args[i + 1].hasPrefix("--") else {
                    fputs("zerokit perf: \(flag) requires a value.\n", stderr)
                    return nil
                }
                i += 1
                return args[i]
            }
            switch a {
            case "--scenario":
                guard let v = nextVal("--scenario") else { return 2 }
                scenario = v.lowercased()
            case "--frames":
                guard let v = nextVal("--frames"), let n = Int(v), n >= 5, n <= 600 else {
                    fputs("zerokit perf: --frames requires an integer in 5...600.\n", stderr)
                    return 2
                }
                frames = n
            case "--baseline":
                guard let v = nextVal("--baseline") else { return 2 }
                baselinePath = v
            case "--save-baseline":
                guard let v = nextVal("--save-baseline") else { return 2 }
                saveBaselinePath = v
            case "--threshold-pct":
                guard let v = nextVal("--threshold-pct"), let raw = Double(v), raw.isFinite, raw >= 1.0, raw <= 1000.0 else {
                    fputs("zerokit perf: --threshold-pct requires a finite number in 1...1000.\n", stderr)
                    return 2
                }
                thresholdPct = raw
            case "--json":
                asJSON = true
            default:
                fputs("zerokit perf: unknown argument '\(a)'.\n", stderr)
                return 2
            }
            i += 1
        }

        let supportedScenarios = ["glass", "scroll", "resize", "cards"]
        guard scenario == "all" || supportedScenarios.contains(scenario) else {
            fputs("zerokit perf: unknown --scenario '\(scenario)'. Expected: all | \(supportedScenarios.joined(separator: " | ")).\n", stderr)
            return 2
        }

        guard let device = MTLCreateSystemDefaultDevice() else {
            fputs("zerokit perf: no Metal GPU device available.\n", stderr)
            return 1
        }

        do {
            let compositor = try Compositor(device: device)
            let ctx = RenderContext(atlas: compositor.atlas)
            let targets: [String] = (scenario == "all") ? supportedScenarios : [scenario]
            var results: [PerfScenarioStats] = []

            for sc in targets {
                results.append(try runPerfScenario(sc, frames: frames, device: device, compositor: compositor, ctx: ctx))
            }

            var regressions: [String] = []
            if let baselinePath {
                let data: Data
                let baseline: PerfReport
                do {
                    data = try Data(contentsOf: URL(fileURLWithPath: baselinePath))
                    baseline = try JSONDecoder().decode(PerfReport.self, from: data)
                } catch {
                    fputs("zerokit perf: failed to read/decode --baseline '\(baselinePath)': \(error.localizedDescription)\n", stderr)
                    return 1
                }
                var byName: [String: PerfScenarioStats] = [:]
                for entry in baseline.scenarios {
                    if byName[entry.scenario] != nil {
                        fputs("zerokit perf: duplicate scenario '\(entry.scenario)' in baseline '\(baselinePath)'.\n", stderr)
                        return 1
                    }
                    byName[entry.scenario] = entry
                }
                let factor = 1.0 + thresholdPct / 100.0
                for cur in results {
                    guard let base = byName[cur.scenario] else {
                        regressions.append("\(cur.scenario): missing from baseline '\(baselinePath)'")
                        continue
                    }
                    // Include an absolute noise floor (+0.15ms) so sub-0.25ms baselines still catch meaningful regressions without jitter false positives.
                    let buildLimit = max(base.sceneBuildP95Ms * factor, base.sceneBuildP95Ms + 0.15)
                    if cur.sceneBuildP95Ms > buildLimit {
                        regressions.append("\(cur.scenario): sceneBuildP95 \(String(format: "%.2f", cur.sceneBuildP95Ms))ms > limit \(String(format: "%.2f", buildLimit))ms (baseline \(String(format: "%.2f", base.sceneBuildP95Ms))ms)")
                    }
                    let encodeLimit = max(base.cpuEncodeP95Ms * factor, base.cpuEncodeP95Ms + 0.15)
                    if cur.cpuEncodeP95Ms > encodeLimit {
                        regressions.append("\(cur.scenario): cpuEncodeP95 \(String(format: "%.2f", cur.cpuEncodeP95Ms))ms > limit \(String(format: "%.2f", encodeLimit))ms (baseline \(String(format: "%.2f", base.cpuEncodeP95Ms))ms)")
                    }
                    if base.gpuValidSamples > 0 {
                        if cur.gpuValidSamples == 0 {
                            regressions.append("\(cur.scenario): missing valid GPU timing samples (baseline had \(base.gpuValidSamples))")
                        } else {
                            let gpuLimit = max(base.gpuExecP95Ms * factor, base.gpuExecP95Ms + 0.15)
                            if cur.gpuExecP95Ms > gpuLimit {
                                regressions.append("\(cur.scenario): gpuExecP95 \(String(format: "%.2f", cur.gpuExecP95Ms))ms > limit \(String(format: "%.2f", gpuLimit))ms (baseline \(String(format: "%.2f", base.gpuExecP95Ms))ms)")
                            }
                        }
                    }
                    if base.drawCalls > 0 && Double(cur.drawCalls) > Double(base.drawCalls) * factor {
                        regressions.append("\(cur.scenario): drawCalls \(cur.drawCalls) > baseline \(base.drawCalls)")
                    }
                }
            }

            let mem = sampleProcessMemoryMB()
            let report = PerfReport(
                device: device.name,
                scenarios: results,
                rssMB: mem.rssMB,
                physFootprintMB: mem.footprintMB,
                passed: regressions.isEmpty,
                regressions: regressions
            )

            let enc = JSONEncoder()
            enc.outputFormatting = [.prettyPrinted, .sortedKeys]
            let jsonData = try enc.encode(report)
            if let saveBaselinePath {
                if regressions.isEmpty {
                    try jsonData.write(to: URL(fileURLWithPath: saveBaselinePath), options: .atomic)
                } else {
                    fputs("zerokit perf: skipping --save-baseline because regressions were detected (preserving existing baseline).\n", stderr)
                }
            }

            if asJSON {
                print(String(data: jsonData, encoding: .utf8) ?? "{}")
            } else {
                print("ZeroKit Perf (\(device.name)) — RSS \(String(format: "%.1f", mem.rssMB)) MiB | Footprint \(String(format: "%.1f", mem.footprintMB)) MiB")
                for s in results {
                    let padded = s.scenario.padding(toLength: 8, withPad: " ", startingAt: 0)
                    let gpuDesc = s.gpuValidSamples > 0
                        ? String(format: "%.2f/%.2fms", s.gpuExecP50Ms, s.gpuExecP95Ms)
                        : "n/a"
                    print(String(
                        format: "  %@ frames=%3d | build p50/p95=%.2f/%.2fms | encode p50/p95=%.2f/%.2fms | gpu p50/p95=%@ | draws=%d | glyphs=%d",
                        padded, s.frames, s.sceneBuildP50Ms, s.sceneBuildP95Ms,
                        s.cpuEncodeP50Ms, s.cpuEncodeP95Ms, gpuDesc,
                        s.drawCalls, s.cachedGlyphs
                    ))
                }
                if !regressions.isEmpty {
                    print("Regressions vs baseline:")
                    for r in regressions { print("  [FAIL] \(r)") }
                }
            }
            return regressions.isEmpty ? 0 : 1
        } catch {
            fputs("zerokit perf failed: \(error.localizedDescription)\n", stderr)
            return 1
        }
    }

    private static func runPerfScenario(
        _ name: String,
        frames: Int,
        device: MTLDevice,
        compositor: Compositor,
        ctx: RenderContext
    ) throws -> PerfScenarioStats {
        let vp = CGSize(width: 1280, height: 800)
        var buildSamples: [Double] = []
        var encodeSamples: [Double] = []
        var gpuSamples: [Double] = []
        var lastDraws = 0

        // Diverse synthetic textures exercising 8-slot multi-texture card batching.
        var cardTextures: [MTLTexture] = []
        if name == "cards" {
            for t in 0..<16 {
                let desc = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: 64, height: 64, mipmapped: false)
                desc.usage = [.shaderRead]
                if let tex = device.makeTexture(descriptor: desc) {
                    var px = [UInt8](repeating: 0, count: 64 * 64 * 4)
                    let r = UInt8((t * 37 + 40) & 0xFF)
                    let g = UInt8((t * 73 + 80) & 0xFF)
                    let b = UInt8((t * 113 + 120) & 0xFF)
                    for p in stride(from: 0, to: px.count, by: 4) {
                        px[p] = b; px[p + 1] = g; px[p + 2] = r; px[p + 3] = 255
                    }
                    tex.replace(region: MTLRegionMake2D(0, 0, 64, 64), mipmapLevel: 0, withBytes: px, bytesPerRow: 64 * 4)
                    cardTextures.append(tex)
                }
            }
        }

        let warmup = 6
        for f in 0..<(frames + warmup) {
            try autoreleasepool {
                let activeVP: CGSize = (name == "resize")
                    ? CGSize(width: 960 + CGFloat((f % 20) * 16), height: 640 + CGFloat((f % 20) * 10))
                    : vp
                compositor.atlas.beginFrame(now: CACurrentMediaTime())
                let t0 = CACurrentMediaTime()
                ctx.beginFrame(viewportPt: activeVP, scale: 2.0, isLightMode: false, time: Float(f) * 0.008333)
                ctx.backdrop.style = .solid
                ctx.backdrop.baseColor = SIMD4<Float>(0.08, 0.09, 0.11, 1.0)

                switch name {
                case "glass":
                    for i in 0..<18 {
                        let col = i % 6
                        let row = i / 6
                        let r = CGRect(x: 32 + CGFloat(col) * 204, y: 40 + CGFloat(row) * 240, width: 188, height: 220)
                        ctx.addRect(r, radiusPt: 18, fill: SIMD4<Float>(Float(col) * 0.15 + 0.1, Float(row) * 0.25 + 0.15, 0.45, 1.0))
                    }
                    for i in 0..<6 {
                        let pill = CGRect(x: 80 + CGFloat(i) * 185, y: 310 + CGFloat(sin(Double(f) * 0.06 + Double(i)) * 28), width: 168, height: 112)
                        ctx.addLiquidGlass(pill, radiusPt: 22, layer: .glassChrome)
                        ctx.drawText("Glass \(i + 1)", xPt: Float(pill.minX + 18), yPt: Float(pill.minY + 42), role: .semibold, sizePt: 14, color: SIMD4<Float>(0.95, 0.95, 0.95, 1.0), layer: .glassChrome, vibrancy: .plusLighter)
                    }

                case "scroll":
                    let scrollOffset = Float(f) * 18.0
                    let rowH: CGFloat = 34
                    let first = Int(scrollOffset / Float(rowH))
                    let visible = Int(activeVP.height / rowH) + 3
                    for idx in first..<(first + visible) {
                        let y = CGFloat(idx) * rowH - CGFloat(scrollOffset)
                        let r = CGRect(x: 24, y: y, width: activeVP.width - 48, height: rowH - 4)
                        ctx.addRect(r, radiusPt: 6, fill: idx % 2 == 0 ? SIMD4<Float>(0.13, 0.14, 0.17, 1) : SIMD4<Float>(0.11, 0.12, 0.15, 1))
                        ctx.drawText("Row #\(idx) — Direct-to-Metal 120 Hz scroll workload", xPt: Float(r.minX + 14), yPt: Float(r.minY + 8), role: .regular, sizePt: 13, color: SIMD4<Float>(1, 1, 1, 0.90))
                    }

                case "cards":
                    let cols = 8
                    let cellW: CGFloat = 148
                    let cellH: CGFloat = 112
                    for i in 0..<48 {
                        let c = i % cols
                        let r = i / cols
                        let rect = CGRect(x: 24 + CGFloat(c) * (cellW + 10), y: 24 + CGFloat(r) * (cellH + 10), width: cellW, height: cellH)
                        if !cardTextures.isEmpty {
                            let tex = cardTextures[i % cardTextures.count]
                            ctx.addTexture(tex, in: rect, radiusPt: 12, layer: .cards)
                        }
                    }

                default: // "resize"
                    let cols = max(2, Int(activeVP.width / 210))
                    let cardW = (activeVP.width - CGFloat(cols + 1) * 16) / CGFloat(cols)
                    for i in 0..<24 {
                        let c = i % cols
                        let r = i / cols
                        let rect = CGRect(x: 16 + CGFloat(c) * (cardW + 16), y: 24 + CGFloat(r) * 124, width: cardW, height: 108)
                        ctx.addRect(rect, radiusPt: 12, fill: SIMD4<Float>(0.14, 0.16, 0.20, 1))
                        ctx.drawText("Tile \(i)", xPt: Float(rect.minX + 12), yPt: Float(rect.minY + 14), role: .semibold, sizePt: 14, color: SIMD4<Float>(1, 1, 1, 0.90))
                    }
                }

                let scene = ctx.finishScene()
                let buildMs = (CACurrentMediaTime() - t0) * 1000.0
                let (_, m) = try compositor.encodeOffscreen(scene: scene)
                lastDraws = m.drawCalls
                if f >= warmup {
                    buildSamples.append(buildMs)
                    encodeSamples.append(m.cpuEncodeMs)
                    if m.gpuTimingValid { gpuSamples.append(m.gpuExecMs) }
                }
            }
        }

        func pct(_ arr: [Double], _ p: Double) -> Double {
            guard !arr.isEmpty else { return 0 }
            let s = arr.sorted()
            return s[min(s.count - 1, max(0, Int((Double(s.count - 1) * p).rounded())))]
        }

        return PerfScenarioStats(
            scenario: name,
            frames: frames,
            sceneBuildP50Ms: pct(buildSamples, 0.50),
            sceneBuildP95Ms: pct(buildSamples, 0.95),
            cpuEncodeP50Ms: pct(encodeSamples, 0.50),
            cpuEncodeP95Ms: pct(encodeSamples, 0.95),
            gpuExecP50Ms: pct(gpuSamples, 0.50),
            gpuExecP95Ms: pct(gpuSamples, 0.95),
            gpuValidSamples: gpuSamples.count,
            drawCalls: lastDraws,
            cachedGlyphs: compositor.atlas.cachedGlyphCount
        )
    }

    private static func sampleProcessMemoryMB() -> (rssMB: Double, footprintMB: Double) {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size) / 4
        let kr = withUnsafeMutablePointer(to: &info) { ptr in
            ptr.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { intPtr in
                task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), intPtr, &count)
            }
        }
        guard kr == KERN_SUCCESS else { return (0, 0) }
        return (
            Double(info.resident_size) / (1024.0 * 1024.0),
            Double(info.phys_footprint) / (1024.0 * 1024.0)
        )
    }
}
