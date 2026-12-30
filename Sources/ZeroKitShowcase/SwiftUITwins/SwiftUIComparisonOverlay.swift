import AppKit
import SwiftUI

/// Live native SwiftUI twins mounted side-by-side in Resize, Lists, and Glass
/// using the EXACT SAME `ShowcasePhotoLibrary` photographs and data fixtures as ZeroKit Metal!
@MainActor
public final class SwiftUIComparisonModel: ObservableObject {
    @Published public var mode: Mode = .hidden
    @Published public var isLightMode: Bool = false
    @Published public var listMode: Markdown100MBLab.ListMode = .feed100k
    @Published public var blindTest: Bool = false
    @Published public var blindSwapped: Bool = false
    @Published public var blindRevealed: Bool = false
    @Published public var swiftUIRenderCount: Int = 0
    @Published public var lastLayoutMs: Double = 0
    @Published public var listsScrollTargetRow: Int? = nil
    @Published public var gridScrollTargetItem: Int? = nil
    @Published public var gridThumbnailSizeNorm: Float = 0.45
    @Published public var gridCategory: CollectionGridLab.Category = .all
    @Published public var isSwiftUIGridTestRunning: Bool = false
    @Published public var swiftUIGridPausedForZeroKitTest: Bool = false
    @Published public var lastSwiftUIGridAvgFPS: Double? = nil
    public weak var markdownLab: Markdown100MBLab?
    public var onBlindPickApple: (() -> Void)?
    public var onBlindPickZeroKit: (() -> Void)?
    public var onControlsChangedFromSwiftUI: (() -> Void)?
    public var onToggleSwiftUIGridTest: (() -> Void)?

    // Shared Controls Showcase state (synced bidirectionally with Lab 11 Metal Controls when Sync is On)
    @Published public var ctrlButtonClicks: Int = 0
    @Published public var ctrlSwitchOn: Bool = true
    @Published public var ctrlSwitchOff: Bool = false
    @Published public var ctrlCheckA: Bool = true
    @Published public var ctrlCheckB: Bool = false
    @Published public var ctrlRadio: Int = 1
    @Published public var ctrlSegmented: Int = 1
    @Published public var ctrlSliderContinuous: Double = 0.62
    @Published public var ctrlSliderDiscrete: Double = 3.0
    @Published public var ctrlPopUp: String = "Metal 3"
    @Published public var ctrlStepper: Int = 42
    @Published public var ctrlTextPrimary: String = "ZeroKit Metal"
    @Published public var ctrlTextSearch: String = ""
    @Published public var ctrlSpinnerAnimating: Bool = false

    // Mirrored Accessibility & Window-State simulation toggles from Lab 11 Controls
    @Published public var ctrlSimContrast: Bool = false
    @Published public var ctrlSimReduceMotion: Bool = false
    @Published public var ctrlSimReduceTransparency: Bool = false
    @Published public var ctrlSimDifferentiate: Bool = false
    @Published public var ctrlSimInactive: Bool = false

    public enum Mode: Equatable {
        case hidden
        case resizeDuelGrid
        case nativeGlassAB
        case feed10k
        case collectionGrid
        case controlsShowcase
    }

    public init() {}
}

public struct SwiftUIComparisonView: View {
    @ObservedObject public var model: SwiftUIComparisonModel

    public init(model: SwiftUIComparisonModel) {
        self.model = model
    }

    public var body: some View {
        Group {
            switch model.mode {
            case .hidden:
                EmptyView()
            case .resizeDuelGrid:
                resizeDuelBody
            case .nativeGlassAB:
                nativeGlassBody
            case .feed10k:
                listsTwinBody
            case .collectionGrid:
                collectionGridTwinBody
            case .controlsShowcase:
                controlsTwinBody
            }
        }
        .preferredColorScheme(model.isLightMode ? .light : .dark)
    }

    // MARK: - Equal-Workload Resize Duel (Exact Same 120 Photographs, Titles & Breakpoints)

    private var resizeDuelBody: some View {
        GeometryReader { geo in
            let cols = max(2, Int((geo.size.width - 24) / 168))
            let gridCols = Array(repeating: GridItem(.flexible(), spacing: 10), count: cols)
            ZStack(alignment: .top) {
                ScrollView {
                    LazyVGrid(columns: gridCols, spacing: 10) {
                        ForEach(0..<120, id: \.self) { idx in
                            SwiftUIDuelCard(index: idx, isLight: model.isLightMode)
                        }
                    }
                    .padding(.horizontal, 14)
                    .padding(.top, 52)
                    .padding(.bottom, 16)
                }

                // Clean header strip matching ZeroKit's left header
                HStack(spacing: 8) {
                    Image(systemName: "swift")
                        .foregroundStyle(.orange)
                    Text("SwiftUI")
                        .font(.system(size: 13.5, weight: .semibold))
                    Text("·  120 cards  ·  \(cols) cols")
                        .font(.system(size: 11.5))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                    Spacer()
                }
                .padding(.horizontal, 14)
                .frame(height: 36)
                .background(.ultraThinMaterial, in: Capsule())
                .overlay(Capsule().stroke(Color.primary.opacity(0.14), lineWidth: 0.75))
                .padding(.top, 6)
                .padding(.horizontal, 16)
            }
            .background(model.isLightMode ? Color(red: 0.961, green: 0.961, blue: 0.969) : Color(red: 0.118, green: 0.118, blue: 0.122))
        }
    }

    // MARK: - Native Apple Liquid Glass Surface (Supports 100% Zero-Tell Shared-Foreground Blind Test)

    @ViewBuilder
    private var nativeGlassBody: some View {
        let isBlind = model.blindTest && !model.blindRevealed
        if isBlind {
            // In Blind Test mode, BOTH Surface A (left) and Surface B (right) execute the EXACT SAME
            // foreground SwiftUI view (identical typography, badge, spacing, and neutral button).
            // ONLY the underlying glass substrate differs: Apple's `.glassEffect(.regular)` on one slot
            // and `Color.clear` revealing ZeroKit's pure-Metal Liquid Glass directly beneath on the other!
            HStack(spacing: 28) {
                blindCardSlot(letter: "A", isAppleSlot: model.blindSwapped)
                blindCardSlot(letter: "B", isAppleSlot: !model.blindSwapped)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            standardNativeGlassCard
        }
    }

    @ViewBuilder
    private func blindCardSlot(letter: String, isAppleSlot: Bool) -> some View {
        let fg = VStack(spacing: 14) {
            HStack(spacing: 8) {
                Image(systemName: "sparkles")
                    .font(.system(size: 15, weight: .semibold))
                Text("Surface \(letter)")
                    .font(.system(size: 15, weight: .semibold))
                    .lineLimit(1)
                Spacer()
                Text("BLIND TEST")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(Color.primary.opacity(0.68))
                    .padding(.horizontal, 9)
                    .padding(.vertical, 4)
                    .background(Color.primary.opacity(0.11), in: Capsule())
                    .overlay(Capsule().stroke(Color.primary.opacity(0.24), lineWidth: 0.6))
            }
            Text("Compare refraction, edge catchlights, and blur clarity over the photograph beneath. Pick which card you think is Apple's native system glass.")
                .font(.system(size: 12))
                .foregroundStyle(Color.primary.opacity(0.76))
                .lineSpacing(2)
                .frame(maxWidth: .infinity, alignment: .leading)

            Spacer(minLength: 0)

            HStack(spacing: 10) {
                Button {
                    if isAppleSlot {
                        model.onBlindPickApple?()
                    } else {
                        model.onBlindPickZeroKit?()
                    }
                } label: {
                    Label("Pick Surface \(letter)", systemImage: "checkmark.circle")
                        .font(.system(size: 12, weight: .semibold))
                        .frame(width: 146, height: 34)
                        .background(Color.primary.opacity(0.10), in: Capsule())
                        .overlay(Capsule().stroke(Color.primary.opacity(0.24), lineWidth: 0.75))
                }
                .buttonStyle(.plain)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(20)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)

        if isAppleSlot {
            if #available(macOS 26.0, *) {
                fg.glassEffect(.regular, in: RoundedRectangle(cornerRadius: 24, style: .continuous))
            } else {
                fg.background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 24, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 24, style: .continuous).stroke(.white.opacity(0.26), lineWidth: 0.75))
            }
        } else {
            fg.background(Color.clear)
        }
    }

    @ViewBuilder
    private var standardNativeGlassCard: some View {
        let content = VStack(spacing: 14) {
            HStack(spacing: 8) {
                Image(systemName: "sparkles")
                    .font(.system(size: 15, weight: .semibold))
                Text(nativeGlassHeaderTitle)
                    .font(.system(size: 15, weight: .semibold))
                    .lineLimit(1)
                Spacer()
                Text(nativeGlassBadgeTitle)
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(Color.orange)
                    .padding(.horizontal, 9)
                    .padding(.vertical, 4)
                    .background(Color.orange.opacity(0.16), in: Capsule())
                    .overlay(Capsule().stroke(Color.orange.opacity(0.32), lineWidth: 0.6))
            }
            Text("Apple's native SwiftUI surface floating over the exact same photograph for direct visual comparison.")
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
                .lineSpacing(2)
                .frame(maxWidth: .infinity, alignment: .leading)

            Spacer(minLength: 0)

            HStack(spacing: 10) {
                Label("Regular Glass", systemImage: "sparkles")
                    .font(.system(size: 12, weight: .semibold))
                    .padding(.horizontal, 14)
                    .padding(.vertical, 8)
                    .modifier(NativeGlassCapsuleModifier())

                Label("System API", systemImage: "cube.transparent")
                    .font(.system(size: 11.5, weight: .semibold))
                    .padding(.horizontal, 13)
                    .padding(.vertical, 8)
                    .modifier(NativeGlassCapsuleModifier())
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(20)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)

        if #available(macOS 26.0, *) {
            content
                .glassEffect(.regular, in: RoundedRectangle(cornerRadius: 24, style: .continuous))
        } else {
            content
                .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 24, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 24, style: .continuous).stroke(.white.opacity(0.26), lineWidth: 0.75))
        }
    }

    private var nativeGlassHeaderTitle: String {
        if #available(macOS 26.0, *) {
            return "macOS Liquid Glass"
        }
        return "macOS Material Fallback"
    }

    private var nativeGlassBadgeTitle: String {
        if #available(macOS 26.0, *) {
            return "APPLE · SWIFTUI"
        }
        return "MATERIAL (<26)"
    }

    // MARK: - Equal-Workload Lists Twin (Matches 100k Activity Feed OR Rich Markdown Mode!)

    @ViewBuilder
    private var listsTwinBody: some View {
        if model.listMode == .feed100k {
            feed100kTwinBody
        } else {
            markdownTwinBody
        }
    }

    private var feed100kTwinBody: some View {
        let authors: [(String, String, Color)] = [
            ("Maja Lindqvist", "ML", .blue),
            ("Erik Solberg", "ES", .teal),
            ("Sora Takahashi", "ST", .pink),
            ("Jonas Berg", "JB", .orange),
            ("Amara Osei", "AO", .purple),
            ("Daniel Park", "DP", .cyan),
            ("Klara Holm", "KH", .green),
            ("Theo Martin", "TM", .red)
        ]
        let channels = ["#editorial", "#photography", "#product", "#architecture", "#field-notes", "#releases"]
        let shortMsgs = [
            "Uploaded the final color-graded selects from Lofoten — the twilight fjord reflections came out razor sharp.",
            "Can we push the Copenhagen print proof deadline to Thursday morning so everyone can review the paper stock?",
            "Just landed in Kyoto ahead of the autumn mist shoot. Scouting Higashiyama alleys at 5:30 AM tomorrow.",
            "The new studio travertine plinth arrived today — afternoon light hits the courtyard arch around 3:15 PM.",
            "Left two quick copy edits on the October issue layout; the two-column serif spread reads cleanly now.",
            "Anyone grabbing pour-over at the roastery downstairs before the 10:00 design critique?"
        ]
        let longMsgs = [
            "Finished cataloging all forty-eight location plates from the northern coastal trip. The contrast between wet volcanic basalt sand and Atlantic surf holds up beautifully even on matte uncoated paper — added full EXIF metadata and GPS notes to the shared archive.",
            "Walked through the revised exhibition catalog with the print house this afternoon. Opening with the rainy Yanaka lantern alley on the dark cover and pairing it with the ivory glass-prism study inside gives the whole monograph a quiet visual rhythm.",
            "Wrapped up the spring lighting tests in the Gothenburg greenhouse. Shooting the monstera fronds right after misting gave us crisp micro-droplets with natural rim highlights and zero artificial fill."
        ]

        let codeSnippets: [(String, String)] = [
            ("Swift", "let visible = indexRange(offsetY: scrollY, height: viewportH)\nfor item in visible { renderRow(item, into: canvas) }"),
            ("SQL", "SELECT issue_id, photographer, location FROM archive_plates\nWHERE published_at >= '2026-09-01' ORDER BY rating DESC;"),
            ("TypeScript", "export function formatExposure(shutter: number, iso: number) {\n  return `1/${Math.round(1 / shutter)}s · ISO ${iso}`;\n}")
        ]

        return ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(spacing: 10) {
                    ForEach(0..<100_000, id: \.self) { row in
                        activityFeedRow(
                            row: row,
                            authors: authors,
                            channels: channels,
                            shortMsgs: shortMsgs,
                            longMsgs: longMsgs,
                            codeSnippets: codeSnippets
                        )
                        .id(row)
                    }
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
            }
            .safeAreaInset(edge: .top, spacing: 0) {
                HStack(spacing: 8) {
                    Image(systemName: "swift").foregroundStyle(.orange)
                    Text("SwiftUI · 100k Activity Feed (LazyVStack)")
                        .font(.system(size: 12, weight: .semibold))
                        .lineLimit(1)
                    Spacer()
                }
                .padding(.horizontal, 14)
                .frame(height: 36)
                .background(.ultraThinMaterial, in: Capsule())
                .overlay(Capsule().stroke(Color.primary.opacity(0.14), lineWidth: 0.75))
                .padding(.top, 6)
                .padding(.bottom, 4)
                .padding(.horizontal, 14)
            }
            .onChange(of: model.listsScrollTargetRow) { _, target in
                if let target {
                    proxy.scrollTo(target, anchor: .top)
                }
            }
        }
        .background(model.isLightMode ? Color(red: 0.961, green: 0.961, blue: 0.969) : Color(red: 0.118, green: 0.118, blue: 0.122))
    }

    @ViewBuilder
    private func activityFeedRow(
        row: Int,
        authors: [(String, String, Color)],
        channels: [String],
        shortMsgs: [String],
        longMsgs: [String],
        codeSnippets: [(String, String)]
    ) -> some View {
        let author = authors[(row * 7 + row / 13) % authors.count]
        let channel = channels[(row * 3 + row / 19) % channels.count]
        let m = row % 11
        let isPhoto = (m == 3 || m == 9)
        let isCode = (m == 5)
        let isLong = (m == 1 || m == 6 || m == 8)
        let mins = (row * 3) + 1
        let timeStr = mins < 60 ? "\(mins)m ago" : (mins < 1440 ? "\(mins / 60)h ago" : "\(mins / 1440)d ago")

        HStack(alignment: .top, spacing: 12) {
            Text(author.1)
                .font(.system(size: 11.5, weight: .semibold))
                .foregroundStyle(author.2)
                .frame(width: 32, height: 32)
                .background(author.2.opacity(0.20), in: Circle())

            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 6) {
                    Text(author.0).font(.system(size: 13, weight: .semibold))
                    Text(channel).font(.system(size: 11.5, weight: .medium)).foregroundStyle(.blue)
                    Text("·  \(timeStr)").font(.system(size: 11.5)).foregroundStyle(.secondary)
                    Spacer()
                    Text("#\(row + 1)").font(.system(size: 10.5, design: .monospaced)).foregroundStyle(.secondary)
                }
                if isPhoto, let asset = ShowcasePhotoLibrary.shared.asset(at: row / 3) {
                    Text("Shared a new contact sheet frame from \(asset.location):")
                        .font(.system(size: 12.5)).foregroundStyle(.secondary)
                    ZStack(alignment: .bottomLeading) {
                        Image(nsImage: asset.nsImage)
                            .resizable()
                            .scaledToFill()
                            .frame(maxWidth: 320, minHeight: 146, maxHeight: 146)
                            .clipped()
                        LinearGradient(colors: [.clear, .black.opacity(0.70)], startPoint: .center, endPoint: .bottom)
                            .frame(height: 54)
                        Text("\(asset.title) · \(asset.location)")
                            .font(.system(size: 11.5, weight: .semibold))
                            .foregroundStyle(.white.opacity(0.95))
                            .padding(.horizontal, 12)
                            .padding(.bottom, 8)
                    }
                    .frame(maxWidth: 320, minHeight: 146, maxHeight: 146)
                    .clipShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
                } else if isCode {
                    let snip = codeSnippets[row % codeSnippets.count]
                    Text("Pushed a quick \(snip.0) update for the archive exporter:")
                        .font(.system(size: 12.5)).foregroundStyle(.secondary)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(snip.0).font(.system(size: 10, weight: .semibold)).foregroundStyle(.secondary)
                        Text(swiftUIHighlightCode(snip.1, isLight: model.isLightMode))
                            .font(.system(size: 11, design: .monospaced))
                    }
                    .padding(10)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 8))
                } else {
                    Text(isLong ? longMsgs[row % longMsgs.count] : shortMsgs[row % shortMsgs.count])
                        .font(.system(size: 12.5))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(model.isLightMode ? Color.white.opacity(0.88) : Color.white.opacity(0.05), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).stroke(Color.primary.opacity(0.10), lineWidth: 0.6))
    }

    private var collectionGridTwinBody: some View {
        let library = ShowcasePhotoLibrary.shared.assets
        let aspects: [CGFloat] = [1.52, 1.25, 0.78, 1.38, 0.74, 1.12, 1.62, 0.84, 1.32, 0.72, 1.48, 1.04]
        let filteredIndices: [Int] = (0..<2000).filter { idx in
            let isVid = (idx % 3 == 1)
            switch model.gridCategory {
            case .all: return true
            case .photos: return !isVid
            case .video: return isVid
            }
        }
        return GeometryReader { geo in
            if model.swiftUIGridPausedForZeroKitTest {
                VStack(spacing: 10) {
                    Image(systemName: "pause.circle.fill")
                        .font(.system(size: 28, weight: .medium))
                        .foregroundStyle(.secondary)
                    Text("SwiftUI paused during ZeroKit 5s test")
                        .font(.system(size: 13.5, weight: .semibold))
                    Text("Isolates the shared main thread so SwiftUI layout doesn't cap ZeroKit's FPS.")
                        .font(.system(size: 11.5))
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                        .frame(maxWidth: 280)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(model.isLightMode ? Color(red: 0.961, green: 0.961, blue: 0.969) : Color(red: 0.118, green: 0.118, blue: 0.122))
            } else {
            let pad: CGFloat = 14
            let innerW = max(160, geo.size.width - pad * 2)
            let maxFitCols = max(2, min(10, Int(floor((innerW + 10.0) / 86.0))))
            let spanCols = Float(max(1, maxFitCols - 2))
            let cols = max(2, min(maxFitCols, Int(round(Float(maxFitCols) - model.gridThumbnailSizeNorm * spanCols))))
            let gap: CGFloat = cols >= 7 ? 8 : 12
            let colW = max(56, floor((innerW - CGFloat(cols - 1) * gap) / CGFloat(cols)))
            let minH: CGFloat = cols >= 7 ? 62 : 104
            let maxH: CGFloat = cols >= 7 ? 156 : 300
            let showCaptions = colW >= 112
            let radius: CGFloat = cols >= 7 ? 8 : 14

            // Shortest-column masonry bucketing matching ZeroKit Metal's exact 2,000-item layout
            let columns: [[(idx: Int, h: CGFloat, asset: ShowcasePhotoLibrary.PhotoAsset?, isVid: Bool)]] = {
                var buckets = Array(repeating: [(idx: Int, h: CGFloat, asset: ShowcasePhotoLibrary.PhotoAsset?, isVid: Bool)](), count: cols)
                var heights = Array(repeating: CGFloat(0), count: cols)
                for idx in filteredIndices {
                    var best = 0
                    for c in 1..<cols where heights[c] < heights[best] { best = c }
                    let asset = library.isEmpty ? nil : library[idx % library.count]
                    let jitter: CGFloat = [1.0, 0.84, 1.12, 0.90][(idx / max(1, library.count)) % 4]
                    let aspect = asset.map { max(0.68, min(1.78, CGFloat($0.naturalAspect) * jitter)) } ?? aspects[idx % aspects.count]
                    let cardH = max(minH, min(maxH, colW / aspect))
                    buckets[best].append((idx, cardH, asset, idx % 3 == 1))
                    heights[best] += cardH + gap
                }
                return buckets
            }()

            ScrollViewReader { proxy in
                ScrollView {
                    HStack(alignment: .top, spacing: gap) {
                        ForEach(0..<cols, id: \.self) { colIdx in
                            LazyVStack(spacing: gap) {
                                ForEach(columns[colIdx], id: \.idx) { entry in
                                    ZStack(alignment: .bottomLeading) {
                                        Color.clear
                                            .frame(width: colW, height: entry.h)
                                            .overlay {
                                                if let asset = entry.asset {
                                                    Image(nsImage: asset.nsImage)
                                                        .resizable()
                                                        .scaledToFill()
                                                } else {
                                                    Color.blue.opacity(0.25)
                                                }
                                            }
                                            .clipped()
                                        if showCaptions {
                                            LinearGradient(colors: [.clear, .black.opacity(0.78)], startPoint: .center, endPoint: .bottom)
                                                .frame(height: 62)
                                        }
                                        if entry.isVid {
                                            VStack {
                                                HStack {
                                                    Image(systemName: "play.circle.fill")
                                                        .font(.system(size: cols >= 7 ? 12 : 16))
                                                        .foregroundStyle(.white.opacity(0.92))
                                                        .padding(cols >= 7 ? 5 : 8)
                                                    Spacer()
                                                }
                                                Spacer()
                                            }
                                        }
                                        if showCaptions {
                                            VStack(alignment: .leading, spacing: 2) {
                                                Text(entry.asset?.title ?? "Plate #\(entry.idx + 1)")
                                                    .font(.system(size: 12, weight: .semibold))
                                                    .foregroundStyle(.white)
                                                    .lineLimit(1)
                                                Text(entry.asset?.location ?? "")
                                                    .font(.system(size: 10.5))
                                                    .foregroundStyle(.white.opacity(0.76))
                                                    .lineLimit(1)
                                            }
                                            .padding(.horizontal, 10)
                                            .padding(.bottom, 8)
                                        }
                                    }
                                    .frame(width: colW, height: entry.h)
                                    .clipShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
                                    .overlay(RoundedRectangle(cornerRadius: radius, style: .continuous).stroke(Color.white.opacity(0.14), lineWidth: 0.65))
                                    .id(entry.idx)
                                }
                            }
                            .frame(width: colW)
                        }
                    }
                    .padding(.horizontal, pad)
                    .padding(.vertical, 10)
                }
                .safeAreaInset(edge: .top, spacing: 0) {
                    HStack(spacing: 8) {
                        Image(systemName: "swift").foregroundStyle(.orange)
                        Text("SwiftUI · Masonry (\(cols) cols)")
                            .font(.system(size: 12, weight: .semibold))
                            .lineLimit(1)
                        Spacer()
                        if let fps = model.lastSwiftUIGridAvgFPS, !model.isSwiftUIGridTestRunning {
                            Text(String(format: "%.0f fps", fps))
                                .font(.system(size: 10.5, weight: .semibold, design: .monospaced))
                                .foregroundStyle(.orange)
                                .lineLimit(1)
                                .fixedSize()
                        } else {
                            Text("\(filteredIndices.count.formatted()) items")
                                .font(.system(size: 10.5, design: .monospaced))
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                                .fixedSize()
                        }
                        Button {
                            model.onToggleSwiftUIGridTest?()
                        } label: {
                            HStack(spacing: 4) {
                                Image(systemName: model.isSwiftUIGridTestRunning ? "stop.fill" : "play.fill")
                                    .font(.system(size: 9.5, weight: .semibold))
                                Text(model.isSwiftUIGridTestRunning ? "Stop" : "Test SwiftUI")
                                    .font(.system(size: 11, weight: .semibold))
                                    .lineLimit(1)
                            }
                            .fixedSize()
                            .foregroundStyle(model.isSwiftUIGridTestRunning ? .white : .primary)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 4)
                            .background(
                                model.isSwiftUIGridTestRunning ? Color.orange : Color.primary.opacity(0.08),
                                in: Capsule()
                            )
                        }
                        .buttonStyle(.plain)
                    }
                    .padding(.leading, 14)
                    .padding(.trailing, 8)
                    .frame(height: 36)
                    .background(.ultraThinMaterial, in: Capsule())
                    .overlay(Capsule().stroke(Color.primary.opacity(0.14), lineWidth: 0.75))
                    .padding(.top, 6)
                    .padding(.bottom, 4)
                    .padding(.horizontal, 14)
                }
                .onChange(of: model.gridScrollTargetItem) { _, target in
                    if let target, !filteredIndices.isEmpty {
                        let mappedIdx = min(filteredIndices.count - 1, max(0, Int(Double(target) / 1999.0 * Double(filteredIndices.count - 1))))
                        proxy.scrollTo(filteredIndices[mappedIdx], anchor: .top)
                    }
                }
            }
            .background(model.isLightMode ? Color(red: 0.961, green: 0.961, blue: 0.969) : Color(red: 0.118, green: 0.118, blue: 0.122))
            }
        }
    }

    private var markdownTwinBody: some View {
        let blockCount = model.markdownLab?.blocks.count ?? 0
        let docLabel: String = {
            if let lab = model.markdownLab, lab.isCustomFile {
                return "\(lab.documentDisplayName) (\(lab.formattedDocumentSize))"
            }
            return model.listMode == .doc100MB ? "100 MB Markdown" : "10 MB Markdown"
        }()
        // Note: SwiftUI.List eagerly walks all 543k row descriptors on macOS (+320 MB/s -> >3 GB OOM before frame 1);
        // ScrollView + LazyVStack is the only SwiftUI container that opens 100 MB without crashing!
        return ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 8) {
                    ForEach(0..<blockCount, id: \.self) { i in
                        if let blk = model.markdownLab?.twinBlock(at: i) {
                            SwiftUIMarkdownBlockRow(block: blk, isLight: model.isLightMode)
                                .id(i)
                        }
                    }
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
            }
            .safeAreaInset(edge: .top, spacing: 0) {
                HStack {
                    Image(systemName: "swift").foregroundStyle(.orange)
                    Text("SwiftUI · \(docLabel) (LazyVStack)")
                        .font(.system(size: 12, weight: .semibold))
                        .lineLimit(1)
                    Spacer()
                    if blockCount > 0 {
                        Text("\(blockCount.formatted()) blocks")
                            .font(.system(size: 10.5, design: .monospaced))
                            .foregroundStyle(.secondary)
                    }
                }
                .padding(.horizontal, 14)
                .frame(height: 36)
                .background(.ultraThinMaterial, in: Capsule())
                .overlay(Capsule().stroke(Color.primary.opacity(0.14), lineWidth: 0.75))
                .padding(.top, 6)
                .padding(.bottom, 4)
                .padding(.horizontal, 14)
            }
            .onChange(of: model.listsScrollTargetRow) { _, target in
                if let target, target < blockCount {
                    proxy.scrollTo(target, anchor: .top)
                }
            }
        }
        .background(model.isLightMode ? Color(red: 0.961, green: 0.961, blue: 0.969) : Color(red: 0.118, green: 0.118, blue: 0.122))
    }
}

private func swiftUIHighlightCode(_ code: String, isLight: Bool) -> AttributedString {
    var result = AttributedString(code)
    result.foregroundColor = isLight ? Color.black.opacity(0.86) : Color.white.opacity(0.88)

    let kwColor = isLight ? Color(red: 0.65, green: 0.14, blue: 0.56) : Color(red: 0.99, green: 0.44, blue: 0.69)
    let strColor = isLight ? Color(red: 0.77, green: 0.10, blue: 0.09) : Color(red: 0.99, green: 0.50, blue: 0.44)
    let cmtColor = isLight ? Color(red: 0.42, green: 0.47, blue: 0.53) : Color(red: 0.52, green: 0.58, blue: 0.65)
    let numColor = isLight ? Color(red: 0.11, green: 0.00, blue: 0.81) : Color(red: 0.82, green: 0.75, blue: 0.41)
    let typeColor = isLight ? Color(red: 0.05, green: 0.42, blue: 0.58) : Color(red: 0.47, green: 0.83, blue: 0.96)

    func applyRegex(_ pattern: String, color: Color) {
        guard let re = try? NSRegularExpression(pattern: pattern) else { return }
        let ns = code as NSString
        for m in re.matches(in: code, range: NSRange(location: 0, length: ns.length)) {
            if let r = Range(m.range, in: code),
               let ar0 = AttributedString.Index(r.lowerBound, within: result),
               let ar1 = AttributedString.Index(r.upperBound, within: result) {
                result[ar0..<ar1].foregroundColor = color
            }
        }
    }

    applyRegex(#"\b[A-Z][A-Za-z0-9_]*\b"#, color: typeColor)
    applyRegex(#"\b(let|var|const|func|function|return|if|else|for|while|in|guard|struct|class|enum|interface|type|export|private|public|readonly|import|from|new|async|await|switch|case|break|continue|true|false|nil|null|SELECT|FROM|WHERE|ORDER|BY|DESC)\b"#, color: kwColor)
    applyRegex(#"\b[0-9]+(\.[0-9]+)?\b"#, color: numColor)
    applyRegex(#"(`[^`]*`|"[^"]*"|'[^']*')"#, color: strColor)
    applyRegex(#"//[^\n]*"#, color: cmtColor)
    return result
}

private struct SwiftUIMarkdownBlockRow: View {
    let block: Markdown100MBLab.MarkdownTwinBlock
    let isLight: Bool

    private func renderedInlineMarkdown(_ raw: String) -> AttributedString {
        var opts = AttributedString.MarkdownParsingOptions()
        opts.interpretedSyntax = .inlineOnlyPreservingWhitespace
        guard var attr = try? AttributedString(markdown: raw, options: opts) else {
            return AttributedString(raw)
        }
        for run in attr.runs {
            if run.inlinePresentationIntent?.contains(.code) == true {
                attr[run.range].font = .system(size: 11.5, design: .monospaced)
                attr[run.range].backgroundColor = isLight ? Color.black.opacity(0.07) : Color.white.opacity(0.11)
            }
        }
        return attr
    }

    var body: some View {
        Group {
            switch block.kind {
            case .h1:
                Text(block.text.replacingOccurrences(of: "^#+\\s*", with: "", options: .regularExpression))
                    .font(.system(size: 19, weight: .bold))
                    .padding(.top, 8)
            case .h2:
                Text(block.text.replacingOccurrences(of: "^#+\\s*", with: "", options: .regularExpression))
                    .font(.system(size: 15.5, weight: .semibold))
                    .padding(.top, 6)
            case .h3:
                Text(block.text.replacingOccurrences(of: "^#+\\s*", with: "", options: .regularExpression))
                    .font(.system(size: 13.5, weight: .semibold))
                    .foregroundStyle(.blue)
                    .padding(.top, 4)
            case .codeBlock:
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text(block.lang.isEmpty ? "Code" : block.lang)
                            .font(.system(size: 10.5, weight: .semibold))
                            .foregroundStyle(.secondary)
                        Spacer()
                    }
                    Text(swiftUIHighlightCode(block.text, isLight: isLight))
                        .font(.system(size: 11.5, design: .monospaced))
                        .lineLimit(nil)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 8))
                .overlay(RoundedRectangle(cornerRadius: 8).stroke(Color.primary.opacity(0.10), lineWidth: 0.5))
            case .quote:
                HStack(alignment: .top, spacing: 10) {
                    RoundedRectangle(cornerRadius: 1.5)
                        .fill(Color.blue.opacity(0.65))
                        .frame(width: 3)
                    Text(renderedInlineMarkdown(block.text.replacingOccurrences(of: "^>\\s*", with: "", options: .regularExpression)))
                        .font(.system(size: 12.5))
                        .italic()
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(.vertical, 4)
            case .divider:
                Divider().padding(.vertical, 4)
            case .bullet, .paragraph:
                Text(renderedInlineMarkdown(block.text))
                    .font(.system(size: 12.5))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct SwiftUIDuelCard: View {
    let index: Int
    let isLight: Bool

    var body: some View {
        let asset = ShowcasePhotoLibrary.shared.asset(at: index)
        let title = asset?.title ?? "Editorial Study"
        let subtitle = asset.map { "\($0.photographer) · \($0.location)" } ?? "Studio Archive"

        VStack(alignment: .leading, spacing: 6) {
            ZStack(alignment: .topTrailing) {
                if let asset {
                    Image(nsImage: asset.nsImage)
                        .resizable()
                        .scaledToFill()
                        .frame(height: 74)
                        .frame(maxWidth: .infinity)
                        .clipped()
                } else {
                    Color.secondary.opacity(0.25).frame(height: 74)
                }

                Image(systemName: index % 3 == 0 ? "camera.aperture" : "photo")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(.white)
                    .padding(5)
                    .background(.black.opacity(0.42), in: Circle())
                    .padding(6)
            }
            .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))

            Text(title)
                .font(.system(size: 12, weight: .semibold))
                .lineLimit(1)
            Text(subtitle)
                .font(.system(size: 10.5))
                .foregroundStyle(.secondary)
                .lineLimit(1)
        }
        .padding(8)
        .frame(height: 136, alignment: .top)
        .background(isLight ? Color.white.opacity(0.88) : Color.white.opacity(0.065), in: RoundedRectangle(cornerRadius: 13, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 13, style: .continuous).stroke(Color.primary.opacity(0.12), lineWidth: 0.75))
        .shadow(color: .black.opacity(isLight ? 0.08 : 0.26), radius: 6, x: 0, y: 3)
    }
}

extension SwiftUIComparisonView {
    // MARK: - 1:1 Native macOS 27 Controls Twin (Mirrors Lab11_MacOSControls Row-for-Row)

    var controlsTwinBody: some View {
        let notify: () -> Void = { model.onControlsChangedFromSwiftUI?() }
        return GeometryReader { geo in
            let contentW = min(520.0, max(260.0, geo.size.width - 40.0))
            let sliderW = min(320.0, contentW - 58.0)
            let fieldW = min(190.0, floor((contentW - 12.0) * 0.5))
            let progW = min(240.0, contentW - 130.0)

            ZStack(alignment: .top) {
                ScrollView {
                    VStack(alignment: .leading, spacing: 0) {
                        // 1. BUTTONS
                        controlsSectionHeader("BUTTONS")
                        HStack(spacing: 10) {
                            Button("Primary") { model.ctrlButtonClicks += 1; notify() }
                                .buttonStyle(.borderedProminent)
                            Button("Secondary") { model.ctrlButtonClicks += 1; notify() }
                                .buttonStyle(.bordered)
                            Button("Delete") { model.ctrlButtonClicks += 1; notify() }
                                .buttonStyle(.borderedProminent)
                                .tint(.red)
                            Button("Disabled") {}
                                .buttonStyle(.bordered)
                                .disabled(true)
                            if contentW > 380 {
                                Text("Clicks: \(model.ctrlButtonClicks)")
                                    .font(.system(size: 11, design: .monospaced))
                                    .foregroundStyle(.secondary)
                            }
                        }
                        .frame(height: 24, alignment: .leading)
                        .padding(.bottom, 18)

                        // 2. SWITCHES
                        controlsSectionHeader("SWITCHES")
                        HStack(spacing: 20) {
                            Toggle("Enabled", isOn: Binding(get: { model.ctrlSwitchOn }, set: { model.ctrlSwitchOn = $0; notify() }))
                                .toggleStyle(.switch)
                            Toggle("Off", isOn: Binding(get: { model.ctrlSwitchOff }, set: { model.ctrlSwitchOff = $0; notify() }))
                                .toggleStyle(.switch)
                            if contentW > 370 {
                                Toggle("Disabled", isOn: .constant(true))
                                    .toggleStyle(.switch)
                                    .disabled(true)
                            }
                        }
                        .frame(height: 24, alignment: .leading)
                        .padding(.bottom, 18)

                        // 3. CHECKBOXES & RADIO GROUP
                        controlsSectionHeader("CHECKBOXES & RADIO GROUP")
                        HStack(spacing: 16) {
                            Toggle("Checked", isOn: Binding(get: { model.ctrlCheckA }, set: { model.ctrlCheckA = $0; notify() }))
                                .toggleStyle(.checkbox)
                            Toggle("Unchecked", isOn: Binding(get: { model.ctrlCheckB }, set: { model.ctrlCheckB = $0; notify() }))
                                .toggleStyle(.checkbox)
                            if contentW > 300 {
                                Toggle("Mixed", sources: [
                                    Binding(get: { true }, set: { _ in }),
                                    Binding(get: { false }, set: { _ in })
                                ], isOn: \.self)
                                .toggleStyle(.checkbox)
                            }
                            if contentW > 380 {
                                Toggle("Disabled", isOn: .constant(true))
                                    .toggleStyle(.checkbox)
                                    .disabled(true)
                            }
                        }
                        .frame(height: 20, alignment: .leading)
                        .padding(.bottom, 8)

                        Picker("", selection: Binding(get: { model.ctrlRadio }, set: { model.ctrlRadio = $0; notify() })) {
                            Text("Option A").tag(0)
                            Text("Option B").tag(1)
                            Text("Option C").tag(2)
                        }
                        .pickerStyle(.radioGroup)
                        .horizontalRadioGroupLayout()
                        .labelsHidden()
                        .frame(height: 20, alignment: .leading)
                        .padding(.bottom, 16)

                        // 4. SEGMENTED CONTROL
                        controlsSectionHeader("SEGMENTED CONTROL")
                        Picker("", selection: Binding(get: { model.ctrlSegmented }, set: { model.ctrlSegmented = $0; notify() })) {
                            ForEach(0..<MacOSControlsLab.segmentTitles.count, id: \.self) { idx in
                                Text(MacOSControlsLab.segmentTitles[idx]).tag(idx)
                            }
                        }
                        .pickerStyle(.segmented)
                        .labelsHidden()
                        .fixedSize()
                        .frame(height: 24, alignment: .leading)
                        .padding(.bottom, 18)

                        // 5. SLIDERS
                        controlsSectionHeader("SLIDERS")
                        HStack(spacing: 12) {
                            Slider(value: Binding(get: { model.ctrlSliderContinuous }, set: { model.ctrlSliderContinuous = $0; notify() }), in: 0...1)
                                .frame(width: sliderW)
                            Text(String(format: "%.0f%%", model.ctrlSliderContinuous * 100))
                                .font(.system(size: 11.5, design: .monospaced))
                                .foregroundStyle(.secondary)
                        }
                        .frame(height: 20, alignment: .leading)
                        .padding(.bottom, 8)

                        HStack(spacing: 12) {
                            Slider(value: Binding(get: { model.ctrlSliderDiscrete }, set: { model.ctrlSliderDiscrete = $0; notify() }), in: 0...5, step: 1)
                                .frame(width: sliderW)
                            Text("Step \(Int(round(model.ctrlSliderDiscrete)))")
                                .font(.system(size: 11.5, design: .monospaced))
                                .foregroundStyle(.secondary)
                        }
                        .frame(height: 24, alignment: .leading)
                        .padding(.bottom, 14)

                        // 6. POP-UP MENU & STEPPER
                        controlsSectionHeader("POP-UP MENU & STEPPER")
                        HStack(spacing: 24) {
                            Picker("", selection: Binding(get: { model.ctrlPopUp }, set: { model.ctrlPopUp = $0; notify() })) {
                                ForEach(MacOSControlsLab.popUpOptions, id: \.self) { opt in
                                    Text(opt).tag(opt)
                                }
                            }
                            .pickerStyle(.menu)
                            .labelsHidden()
                            .frame(width: 156, height: 24, alignment: .leading)
                            .padding(.leading, -6)

                            Stepper("Value: \(model.ctrlStepper)", value: Binding(get: { model.ctrlStepper }, set: { model.ctrlStepper = $0; notify() }), in: 0...100)
                        }
                        .frame(height: 24, alignment: .leading)
                        .padding(.bottom, 18)

                        // 7. TEXT FIELDS
                        controlsSectionHeader("TEXT FIELDS")
                        HStack(spacing: 12) {
                            TextField("Placeholder...", text: Binding(get: { model.ctrlTextPrimary }, set: { model.ctrlTextPrimary = $0; notify() }))
                                .textFieldStyle(.roundedBorder)
                                .frame(width: fieldW)
                            TextField("Search controls...", text: Binding(get: { model.ctrlTextSearch }, set: { model.ctrlTextSearch = $0; notify() }))
                                .textFieldStyle(.roundedBorder)
                                .frame(width: fieldW)
                        }
                        .frame(height: 24, alignment: .leading)
                        .padding(.bottom, 18)

                        // 8. PROGRESS INDICATORS
                        controlsSectionHeader("PROGRESS INDICATORS")
                        HStack(spacing: 16) {
                            ProgressView(value: model.ctrlSliderContinuous)
                                .frame(width: progW)
                            if model.ctrlSpinnerAnimating && !model.ctrlSimReduceMotion {
                                ProgressView()
                                    .controlSize(.small)
                            } else {
                                Image(systemName: "pause.circle")
                                    .font(.system(size: 14))
                                    .foregroundStyle(.secondary)
                                    .frame(width: 16, height: 16)
                            }
                            Button(model.ctrlSpinnerAnimating ? "Pause" : "Spin") {
                                model.ctrlSpinnerAnimating.toggle()
                                notify()
                            }
                            .buttonStyle(.bordered)
                            .frame(width: 64, height: 24)
                        }
                        .frame(height: 24, alignment: .leading)
                    }
                    .padding(.horizontal, 18)
                    .padding(.top, 84)
                    .padding(.bottom, 20)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .transaction { txn in
                    if model.ctrlSimReduceMotion {
                        txn.animation = nil
                    }
                }
                .saturation(model.ctrlSimInactive ? 0.0 : 1.0)
                .opacity(model.ctrlSimInactive ? 0.84 : 1.0)
                .background(
                    SwiftUIAXAppearanceBridge(
                        isLight: model.isLightMode,
                        highContrast: model.ctrlSimContrast
                    )
                )

                // Exact matching floating header pill + AX status line on SwiftUI side
                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 8) {
                        Image(systemName: "swift")
                            .foregroundStyle(.orange)
                        Text("SwiftUI")
                            .font(.system(size: 13.5, weight: .semibold))
                        Text("·  Native AppKit PlatformViewHosts")
                            .font(.system(size: 11.5))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                        Spacer()
                    }
                    .padding(.horizontal, 14)
                    .frame(height: 36)
                    .background {
                        if model.ctrlSimReduceTransparency {
                            Capsule().fill(model.isLightMode ? Color(red: 0.92, green: 0.92, blue: 0.94) : Color(red: 0.16, green: 0.16, blue: 0.18))
                        } else {
                            Capsule().fill(.ultraThinMaterial)
                        }
                    }
                    .overlay(Capsule().stroke(Color.primary.opacity(model.ctrlSimContrast ? 0.45 : 0.14), lineWidth: model.ctrlSimContrast ? 1.0 : 0.75))

                    HStack(spacing: 6) {
                        Text(axSummaryText)
                            .font(.system(size: 10.5))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                        Spacer()
                    }
                    .frame(height: 24)
                    .padding(.horizontal, 4)
                }
                .padding(.top, 6)
                .padding(.horizontal, 16)
            }
            .background(model.isLightMode ? Color(red: 0.961, green: 0.961, blue: 0.969) : Color(red: 0.118, green: 0.118, blue: 0.122))
        }
    }

    private var axSummaryText: String {
        var active: [String] = []
        if model.ctrlSimContrast { active.append("Contrast") }
        if model.ctrlSimReduceMotion { active.append("Reduce Motion") }
        if model.ctrlSimReduceTransparency { active.append("Reduce Transp.") }
        if model.ctrlSimDifferentiate { active.append("On/Off Labels") }
        if model.ctrlSimInactive { active.append("Inactive") }
        if active.isEmpty {
            return "System AX: Default · toggle Simulated AX on left to test both panes"
        }
        return "Simulated AX: " + active.joined(separator: " · ") + (model.ctrlSimDifferentiate ? " (On/Off: macOS System Settings for SwiftUI)" : "")
    }

    private func controlsSectionHeader(_ title: String) -> some View {
        Text(title)
            .font(.system(size: 11, weight: .semibold))
            .foregroundStyle(model.ctrlSimContrast ? .primary : .secondary)
            .frame(height: 18, alignment: .topLeading)
    }
}

private struct SwiftUIAXAppearanceBridge: NSViewRepresentable {
    let isLight: Bool
    let highContrast: Bool

    func makeNSView(context: Context) -> NSView {
        let v = NSView()
        applyAppearance(to: v)
        return v
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        applyAppearance(to: nsView)
    }

    private func applyAppearance(to view: NSView) {
        let name: NSAppearance.Name
        if highContrast {
            name = isLight ? .accessibilityHighContrastAqua : .accessibilityHighContrastDarkAqua
        } else {
            name = isLight ? .aqua : .darkAqua
        }
        let target = NSAppearance(named: name)
        if view.superview?.appearance?.name != name {
            view.superview?.appearance = target
        }
    }
}

private struct NativeGlassCapsuleModifier: ViewModifier {
    func body(content: Content) -> some View {
        if #available(macOS 26.0, *) {
            content.glassEffect(.regular, in: Capsule())
        } else {
            content
                .background(.ultraThinMaterial, in: Capsule())
                .overlay(Capsule().stroke(.white.opacity(0.28), lineWidth: 0.75))
        }
    }
}
