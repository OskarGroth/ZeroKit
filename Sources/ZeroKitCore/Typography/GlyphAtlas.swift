import CoreGraphics
import CoreText
import Foundation
import Metal
import QuartzCore
import simd

/// Semantic font roles mapped to native Apple system fonts (SF Pro, SF Mono, New York Serif)
/// with automatic CoreText cascade fallback for CJK, Arabic RTL, Devanagari, Thai, and Apple Color Emoji.
public enum FontRole: Int, Hashable, Sendable, CaseIterable {
    case regular = 0
    case medium = 1
    case semibold = 2
    case bold = 3
    case heavy = 4
    case italic = 5
    case mono = 6
    case monoMedium = 7
    case serifMedium = 8
    case serifRegular = 9
    case serifSemibold = 10
    case serifBold = 11

    public var weight: CGFloat {
        switch self {
        case .regular, .italic, .mono, .serifRegular: return 0.0
        case .medium, .monoMedium, .serifMedium: return 0.23
        case .semibold, .serifSemibold: return 0.30
        case .bold, .serifBold: return 0.40
        case .heavy: return 0.56
        }
    }
}

/// Pluggable platform rasterizer for SF Symbols (installed by `ZeroKitMac` or `ZeroKitUIKit`
/// so `ZeroKitCore` remains 100% AppKit-free and UIKit-free).
public typealias SymbolRasterizer = @Sendable (
    _ name: String,
    _ pointSize: CGFloat,
    _ role: FontRole,
    _ scale: CGFloat
) -> CGImage?

public enum LineJoinSeparator: Equatable, Sendable {
    case newline
    case empty
    case text(String)

    public static let space: LineJoinSeparator = .text(" ")

    public var separatorString: String {
        switch self {
        case .newline: return "\n"
        case .empty: return ""
        case .text(let s): return s
        }
    }
}

public struct WrappedLine: Equatable, Sendable {
    public let text: String
    public let trailingJoin: LineJoinSeparator

    public init(text: String, trailingJoin: LineJoinSeparator = .newline) {
        self.text = text
        self.trailingJoin = trailingJoin
    }
}

public struct GlyphEntry: Sendable {
    public let pageIndex: Int
    public let u0: Float
    public let v0: Float
    public let u1: Float
    public let v1: Float
    public let bearingXPt: Float
    public let bearingYPt: Float
    public let widthPt: Float
    public let heightPt: Float
    public let isColor: Bool
    public let isR8: Bool
}

public struct SymbolEntry: Sendable {
    public let pageIndex: Int
    public let u0: Float
    public let v0: Float
    public let u1: Float
    public let v1: Float
    public let widthPt: Float
    public let heightPt: Float
    public let isR8: Bool
}

public struct PositionedGlyph: Sendable {
    public let entry: GlyphEntry
    public let xPt: Float
    public let yPt: Float
}

public struct ShapedLine: Sendable {
    public let glyphs: [PositionedGlyph]
    public let widthPt: Float
    public let ascentPt: Float
    public let descentPt: Float
    public let heightPt: Float
}

/// Zero-allocation UTF-16-exact string key so canonically equivalent strings with different
/// UTF-16 code units (e.g. precomposed "é" vs decomposed "e\u{0301}") never alias.
internal struct UTF16ExactStringKey: Hashable {
    let text: String
    let utf16Hash: UInt64
    let utf16Count: Int

    init(_ text: String) {
        self.text = text
        var hash: UInt64 = 0xcbf29ce484222325
        let prime: UInt64 = 0x100000001b3
        var count = 0
        for cu in text.utf16 {
            hash ^= UInt64(cu)
            hash &*= prime
            count += 1
        }
        self.utf16Hash = hash
        self.utf16Count = count
    }

    static func == (lhs: UTF16ExactStringKey, rhs: UTF16ExactStringKey) -> Bool {
        guard lhs.utf16Hash == rhs.utf16Hash, lhs.utf16Count == rhs.utf16Count else { return false }
        return lhs.text.utf16.elementsEqual(rhs.text.utf16)
    }

    func hash(into hasher: inout Hasher) {
        hasher.combine(utf16Hash)
        hasher.combine(utf16Count)
    }
}

/// Generational multi-page CoreText + SF Symbols + Color Emoji GPU texture atlas.
///
/// Highlights:
/// - Zero `import AppKit` / `import UIKit`.
/// - Separate `.r8Unorm` (1 B/px) monochrome glyph pages and lazy `.rgba8Unorm` color emoji /
///   SF Symbol pages (up to 8 pages, `softMaxPages = 4`) with `0.35s` cross-canvas GPU-safe
///   page retirement (zero mid-frame atlas reset stalls).
/// - Full multilingual shaping via CoreText (Latin, CJK, Arabic RTL, Devanagari, Thai, Color Emoji).
/// - O(1) width / wrap / truncate caches with 4pt width bucketing for silky-smooth live resize.
public final class GlyphAtlas {
    public let device: MTLDevice
    public let pageSize: Int
    public private(set) var pages: [MTLTexture] = []
    public private(set) var generation: UInt64 = 1
    public private(set) var resetCount: Int = 0
    /// Monotonic count of individual glyph bitmap uploads (`MTLTexture.replace`) performed by this atlas.
    public private(set) var uploadCount: Int = 0
    public var systemTextScale: CGFloat = 1.0
    private let stateLock = NSLock()
    private var _symbolRasterizer: SymbolRasterizer?
    private var _styledSymbolRasterizer: StyledSymbolRasterizer?
    private var _cachedGlyphCountAtomic: Int = 0

    /// Platform SF Symbol rasterizer (thread-safe across concurrent multi-window compositor initialization).
    public var symbolRasterizer: SymbolRasterizer? {
        get {
            stateLock.lock()
            defer { stateLock.unlock() }
            return _symbolRasterizer
        }
        set {
            stateLock.lock()
            _symbolRasterizer = newValue
            stateLock.unlock()
        }
    }

    /// Extended platform SF Symbol rasterizer supporting `.hierarchical`, `.palette`, and `.multicolor`.
    public var styledSymbolRasterizer: StyledSymbolRasterizer? {
        get {
            stateLock.lock()
            defer { stateLock.unlock() }
            return _styledSymbolRasterizer
        }
        set {
            stateLock.lock()
            _styledSymbolRasterizer = newValue
            stateLock.unlock()
            symbolCache.removeAll(keepingCapacity: true)
        }
    }

    /// Atomically installs `rasterizer` only if none is currently set.
    public func installSymbolRasterizerIfAbsent(_ rasterizer: @escaping SymbolRasterizer) {
        stateLock.lock()
        if _symbolRasterizer == nil {
            _symbolRasterizer = rasterizer
        }
        stateLock.unlock()
    }

    /// Atomically installs `styledSymbolRasterizer` only if none is currently set.
    public func installStyledSymbolRasterizerIfAbsent(_ rasterizer: @escaping StyledSymbolRasterizer) {
        stateLock.lock()
        let didInstall = (_styledSymbolRasterizer == nil)
        if didInstall {
            _styledSymbolRasterizer = rasterizer
        }
        stateLock.unlock()
        if didInstall {
            symbolCache.removeAll(keepingCapacity: true)
        }
    }

    private let padding: Int = 2
    private let softMaxPages: Int = 4
    private let hardMaxPages: Int = 8
    private var pendingRecycle: Bool = false

    private struct RetiredPageBatch {
        let textures: [MTLTexture]
        let retiredAt: CFTimeInterval
    }
    private var retiredPages: [RetiredPageBatch] = []
    private let retirementRetentionSeconds: CFTimeInterval = 0.35

    private struct FontKey: Hashable {
        let role: FontRole
        let sizeTenths: Int
    }
    private struct GlyphKey: Hashable {
        let fontID: UInt32
        let sizeTenths: Int
        let scaleTenths: Int
        let glyph: CGGlyph
        let subpixelPhase: UInt8
    }
    private struct DescriptorFontKey: Hashable {
        let descriptor: FontDescriptor
        let sizeTenths: Int
    }
    private struct DescriptorLineKey: Hashable {
        let text: UTF16ExactStringKey
        let descriptor: FontDescriptor
        let sizeTenths: Int
        let scaleTenths: Int
        let isRTL: Bool
        let trackingBits: UInt32
    }
    private struct FontIdentityKey: Hashable {
        let postScriptName: String
        let symbolicTraits: UInt32
        let mA: UInt64
        let mB: UInt64
        let mC: UInt64
        let mD: UInt64
        let mTX: UInt64
        let mTY: UInt64
    }
    private struct SymbolKey: Hashable {
        let name: String
        let role: FontRole
        let sizeTenths: Int
        let scaleTenths: Int
        let renderingMode: CanvasSymbolRenderingMode
    }
    private struct LineKey: Hashable {
        let text: UTF16ExactStringKey
        let role: FontRole
        let sizeTenths: Int
        let scaleTenths: Int
        let isRTL: Bool
        let trackingTenths: Int
    }
    private struct WidthKey: Hashable {
        let text: UTF16ExactStringKey
        let role: FontRole
        let sizeTenths: Int
        let trackingTenths: Int
    }
    private struct WrapKey: Hashable {
        let text: UTF16ExactStringKey
        let role: FontRole
        let sizeTenths: Int
        let widthBucket: Int
        let maxLines: Int
        let trackingTenths: Int
    }
    private struct TruncateKey: Hashable {
        let text: UTF16ExactStringKey
        let role: FontRole
        let sizeTenths: Int
        let widthBucket: Int
        let trackingTenths: Int
    }

    private struct FontMeta {
        let fontID: UInt32
        let isColor: Bool
        let sizeTenths: Int
        /// Retain the `CTFont` for as long as its `ObjectIdentifier` lives in `fontMetaByObjectID`
        /// so ARC can never free it and hand the same pointer address to a different font later!
        let retainedFont: CTFont
    }
    private var fontCache: [FontKey: CTFont] = [:]
    private var descriptorFontCache: [DescriptorFontKey: CTFont] = [:]
    private var descriptorLineCache: [DescriptorLineKey: ShapedLine] = [:]
    private var fontIDByIdentity: [FontIdentityKey: UInt32] = [:]
    private var fontMetaByObjectID: [ObjectIdentifier: FontMeta] = [:]
    private var nextFontID: UInt32 = 1
    private var observedFontRegistrationGen: UInt64 = FontRegistry.registrationGeneration
    private var isMarkedVolatile: Bool = false
    public private(set) var volatilePurgeRecoveries: Int = 0
    private struct ShelfCursor {
        var pageIndex: Int = -1
        var cursorX: Int = 2
        var cursorY: Int = 2
        var rowHeight: Int = 0
        var clearedY: Int = 0
        var pageCount: Int = 0
    }
    private var monoShelf = ShelfCursor()
    private var rgbaShelf = ShelfCursor()
    private var zeroRowScratch: [UInt8] = []
    private var glyphPixelScratch: [UInt8] = []
    private var monoUploadScratch: [UInt8] = []
    private var scratchGlyphs: [CGGlyph] = []
    private var scratchPositions: [CGPoint] = []
    private var monoAdvanceCache: [FontKey: CGFloat] = [:]
    private var glyphCache: [GlyphKey: GlyphEntry] = [:]
    private static let emptyGlyphEntry = GlyphEntry(
        pageIndex: -1, u0: 0, v0: 0, u1: 0, v1: 0,
        bearingXPt: 0, bearingYPt: 0, widthPt: 0, heightPt: 0,
        isColor: false, isR8: true
    )
    private var symbolCache: [SymbolKey: SymbolEntry] = [:]
    private var shapedLineCache: [LineKey: ShapedLine] = [:]
    private var shapedLineCachePrev: [LineKey: ShapedLine] = [:]
    private var fullWidthCache: [WidthKey: CGFloat] = [:]
    private var fullWidthCachePrev: [WidthKey: CGFloat] = [:]
    private var wrapCache: [WrapKey: [WrappedLine]] = [:]
    private var wrapCachePrev: [WrapKey: [WrappedLine]] = [:]
    private var truncateCache: [TruncateKey: String] = [:]
    private var truncateCachePrev: [TruncateKey: String] = [:]

    private let colorSpace = CGColorSpace(name: CGColorSpace.displayP3) ?? CGColorSpaceCreateDeviceRGB()

    public var cachedGlyphCount: Int {
        stateLock.lock()
        defer { stateLock.unlock() }
        return _cachedGlyphCountAtomic
    }
    public var cachedSymbolCount: Int { symbolCache.count }
    public var pageCount: Int { pages.count }
    public func texture(forPage index: Int) -> MTLTexture? {
        guard index >= 0, index < pages.count else { return nil }
        return pages[index]
    }

    public init(device: MTLDevice, pageSize: Int = 2048, symbolRasterizer: SymbolRasterizer? = nil) {
        self.device = device
        self.pageSize = pageSize
        self.symbolRasterizer = symbolRasterizer
        appendNewPage(isR8: true)
    }

    /// Marks all active atlas pages `.volatile` during extended idle (allowing macOS to reclaim VRAM
    /// under pressure) and restores `.nonVolatile` on wake. Returns `true` if macOS purged any page
    /// and the atlas was cleanly reset for on-demand re-rasterization.
    @discardableResult
    public func setIdlePurgeable(_ volatile: Bool) -> Bool {
        if volatile {
            guard !isMarkedVolatile else { return false }
            for tex in pages {
                _ = tex.setPurgeableState(.volatile)
            }
            isMarkedVolatile = true
            return false
        } else {
            guard isMarkedVolatile else { return false }
            isMarkedVolatile = false
            var anyPurged = false
            for tex in pages {
                let prev = tex.setPurgeableState(.nonVolatile)
                if prev == .empty {
                    anyPurged = true
                }
            }
            if anyPurged {
                volatilePurgeRecoveries += 1
                recycleAllPages(now: CACurrentMediaTime())
            }
            return anyPurged
        }
    }

    /// Call once per frame before encoding geometry to safely retire old atlas pages
    /// only after in-flight command buffers across all canvases have completed.
    public func beginFrame(now: CFTimeInterval = CACurrentMediaTime()) {
        if isMarkedVolatile {
            _ = setIdlePurgeable(false)
        }
        if !retiredPages.isEmpty {
            retiredPages.removeAll { (now - $0.retiredAt) >= retirementRetentionSeconds }
        }
        if pendingRecycle {
            recycleAllPages(now: now)
        }
    }

    private func appendNewPage(isR8: Bool) {
        // Monochrome glyphs use 1 B/px `.r8Unorm` (Page 0 = 512x512 = 256 KB; Page 1+ = 2048x2048 = 4 MiB vs 16 MiB!).
        // Color emoji & SF Symbols lazily allocate `.rgba8Unorm` (Page 0 = 512x512 = 1 MiB) ONLY when used!
        // Shelf rows are zeroed LAZILY on demand so unused atlas rows never fault into dirty `phys_footprint`.
        let existingCount = isR8 ? monoShelf.pageCount : rgbaShelf.pageCount
        let texSize = existingCount == 0 ? min(512, pageSize) : pageSize
        let desc = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: isR8 ? .r8Unorm : .rgba8Unorm,
            width: texSize,
            height: texSize,
            mipmapped: false
        )
        desc.usage = [.shaderRead]
        desc.storageMode = device.zkCPUAccessibleTextureStorageMode
        guard let tex = device.makeTexture(descriptor: desc) else { return }
        let idx = pages.count
        pages.append(tex)
        if isR8 {
            monoShelf.pageIndex = idx
            monoShelf.cursorX = padding
            monoShelf.cursorY = padding
            monoShelf.rowHeight = 0
            monoShelf.clearedY = 0
            monoShelf.pageCount += 1
        } else {
            rgbaShelf.pageIndex = idx
            rgbaShelf.cursorX = padding
            rgbaShelf.cursorY = padding
            rgbaShelf.rowHeight = 0
            rgbaShelf.clearedY = 0
            rgbaShelf.pageCount += 1
        }
    }

    private func ensureRowsCleared(page: MTLTexture, isR8: Bool, upToY targetY: Int) {
        let curCleared = isR8 ? monoShelf.clearedY : rgbaShelf.clearedY
        let limitY = min(page.height, targetY)
        guard limitY > curCleared else { return }
        let bpp = isR8 ? 1 : 4
        let rowBytes = page.width * bpp
        if zeroRowScratch.count < rowBytes {
            zeroRowScratch = [UInt8](repeating: 0, count: rowBytes)
        }
        zeroRowScratch.withUnsafeBytes { ptr in
            guard let base = ptr.baseAddress else { return }
            for y in curCleared..<limitY {
                page.replace(
                    region: MTLRegionMake2D(0, y, page.width, 1),
                    mipmapLevel: 0,
                    withBytes: base,
                    bytesPerRow: rowBytes
                )
            }
        }
        if isR8 {
            monoShelf.clearedY = limitY
        } else {
            rgbaShelf.clearedY = limitY
        }
    }

    /// Invalidates all cached glyph pages and increments `generation` so stale `RenderScene`s
    /// cannot sample recycled atlas coordinates (useful after custom font registration or memory pressure).
    public func invalidateAllGlyphs() {
        recycleAllPages(now: CACurrentMediaTime())
    }

    private func syncFontRegistrationGenerationIfNeeded() {
        let gen = FontRegistry.registrationGeneration
        guard gen != observedFontRegistrationGen else { return }
        observedFontRegistrationGen = gen
        fontCache.removeAll(keepingCapacity: true)
        descriptorFontCache.removeAll(keepingCapacity: true)
        descriptorLineCache.removeAll(keepingCapacity: true)
        shapedLineCache.removeAll(keepingCapacity: true)
        shapedLineCachePrev.removeAll(keepingCapacity: true)
        fullWidthCache.removeAll(keepingCapacity: true)
        fullWidthCachePrev.removeAll(keepingCapacity: true)
        wrapCache.removeAll(keepingCapacity: true)
        wrapCachePrev.removeAll(keepingCapacity: true)
        truncateCache.removeAll(keepingCapacity: true)
        truncateCachePrev.removeAll(keepingCapacity: true)
        monoAdvanceCache.removeAll(keepingCapacity: true)
    }

    private func recycleAllPages(now: CFTimeInterval) {
        if !pages.isEmpty {
            retiredPages.append(RetiredPageBatch(textures: pages, retiredAt: now))
        }
        pages.removeAll(keepingCapacity: true)
        monoShelf = ShelfCursor()
        rgbaShelf = ShelfCursor()
        glyphCache.removeAll(keepingCapacity: true)
        stateLock.lock()
        _cachedGlyphCountAtomic = 0
        stateLock.unlock()
        symbolCache.removeAll(keepingCapacity: true)
        shapedLineCache.removeAll(keepingCapacity: true)
        shapedLineCachePrev.removeAll(keepingCapacity: true)
        descriptorLineCache.removeAll(keepingCapacity: true)
        fontCache.removeAll(keepingCapacity: true)
        descriptorFontCache.removeAll(keepingCapacity: true)
        fontIDByIdentity.removeAll(keepingCapacity: true)
        fontMetaByObjectID.removeAll(keepingCapacity: true)
        nextFontID = 1
        observedFontRegistrationGen = FontRegistry.registrationGeneration
        generation &+= 1
        resetCount += 1
        pendingRecycle = false
        appendNewPage(isR8: true)
    }

    @inline(__always)
    private static func clampedScaledFontSize(_ sizePt: CGFloat, textScale: CGFloat) -> CGFloat {
        let raw = (sizePt.isFinite ? sizePt : 13.0) * (textScale.isFinite ? max(0.5, min(4.0, textScale)) : 1.0)
        return max(6.0, min(512.0, raw.isFinite ? raw : 13.0))
    }

    @inline(__always)
    private static func clampedTrackingTenths(_ trackingPt: Float) -> Int {
        guard trackingPt.isFinite else { return 0 }
        let clamped = max(-100.0, min(100.0, trackingPt))
        return Int((clamped * 10.0).rounded())
    }

    public func font(role: FontRole, sizePt: CGFloat) -> CTFont {
        syncFontRegistrationGenerationIfNeeded()
        let scaledSize = Self.clampedScaledFontSize(sizePt, textScale: systemTextScale)
        let key = FontKey(role: role, sizeTenths: Int((scaledSize * 10).rounded()))
        if let cached = fontCache[key] { return cached }

        let created = FontDescriptor(role: role).makeCTFont(sizePt: scaledSize)
        fontCache[key] = created
        return created
    }

    /// Resolves a cached `CTFont` for any `FontDescriptor` (custom `.ttf`/`.otf` family,
    /// real SF Mono, real New York, SF Pro Rounded, variable-font axes, or tabular numerals).
    public func font(descriptor: FontDescriptor, sizePt: CGFloat) -> CTFont {
        syncFontRegistrationGenerationIfNeeded()
        let scaledSize = Self.clampedScaledFontSize(sizePt, textScale: systemTextScale)
        let key = DescriptorFontKey(descriptor: descriptor, sizeTenths: Int((scaledSize * 10).rounded()))
        if let cached = descriptorFontCache[key] { return cached }
        if descriptorFontCache.count >= 512 {
            descriptorFontCache.removeAll(keepingCapacity: true)
        }
        let created = descriptor.makeCTFont(sizePt: scaledSize)
        descriptorFontCache[key] = created
        return created
    }

    public func lineHeight(descriptor: FontDescriptor, sizePt: CGFloat, multiplier: CGFloat = 1.32) -> Float {
        let scaledSize = Self.clampedScaledFontSize(sizePt, textScale: systemTextScale)
        let mult = multiplier.isFinite ? max(0.5, min(4.0, multiplier)) : 1.32
        let ctFont = font(descriptor: descriptor, sizePt: sizePt)
        let natural = CTFontGetAscent(ctFont) + CTFontGetDescent(ctFont) + CTFontGetLeading(ctFont)
        return Float(max(natural, scaledSize * mult).rounded(.up))
    }

    /// Returns the offset from `yPt` to the optical cap-height vertical center (`ascent - capHeight * 0.5`),
    /// so `yPt = centerYPt - centeredOriginYOffset(...)` centers single-line text optically to the subpixel.
    public func centeredOriginYOffset(descriptor: FontDescriptor, sizePt: CGFloat) -> Float {
        let ctFont = font(descriptor: descriptor, sizePt: sizePt)
        return Float(CTFontGetAscent(ctFont) - CTFontGetCapHeight(ctFont) * 0.5)
    }

    /// Text-aware optical vertical centering offset that accounts for CoreText fallback-font line ascent
    /// expansion (e.g., CJK or Emoji mixed with Latin) while preserving a zero-cost fast path for ASCII.
    public func centeredOriginYOffset(text: String, descriptor: FontDescriptor, sizePt: CGFloat, scale: Float = 2.0) -> Float {
        let ctFont = font(descriptor: descriptor, sizePt: sizePt)
        if text.isEmpty || text.utf8.allSatisfy({ $0 < 0x80 }) {
            return Float(CTFontGetAscent(ctFont) - CTFontGetCapHeight(ctFont) * 0.5)
        }
        let shaped = shapeLine(text: text, descriptor: descriptor, sizePt: sizePt, scale: scale)
        return shaped.ascentPt - Float(CTFontGetCapHeight(ctFont)) * 0.5
    }

    public func measureWidth(text: String, descriptor: FontDescriptor, sizePt: CGFloat, trackingPt: Float = 0) -> CGFloat {
        guard !text.isEmpty else { return 0 }
        let ctFont = font(descriptor: descriptor, sizePt: sizePt)
        var attrs: [NSAttributedString.Key: Any] = [NSAttributedString.Key(kCTFontAttributeName as String): ctFont]
        let clampedTrack = trackingPt.isFinite ? max(-100.0, min(100.0, trackingPt)) : 0
        if clampedTrack != 0 {
            attrs[NSAttributedString.Key(kCTKernAttributeName as String)] = CGFloat(clampedTrack)
        }
        let attr = NSAttributedString(string: text, attributes: attrs)
        let line = CTLineCreateWithAttributedString(attr)
        return CGFloat(CTLineGetTypographicBounds(line, nil, nil, nil))
    }

    public func shapeLine(
        text: String,
        descriptor: FontDescriptor,
        sizePt: CGFloat,
        scale: Float,
        isRTL: Bool = false,
        trackingPt: Float = 0
    ) -> ShapedLine {
        guard !text.isEmpty else {
            return ShapedLine(glyphs: [], widthPt: 0, ascentPt: 0, descentPt: 0, heightPt: 0)
        }
        syncFontRegistrationGenerationIfNeeded()
        if isMarkedVolatile {
            _ = setIdlePurgeable(false)
        }
        let scaledSize = Self.clampedScaledFontSize(sizePt, textScale: systemTextScale)
        let safeScale = max(1.0, scale.isFinite ? scale : 2.0)
        let sizeTenths = Int((scaledSize * 10).rounded())
        let scaleTenths = Int((safeScale * 10).rounded())
        let clampedTrack = trackingPt.isFinite ? max(-100.0, min(100.0, trackingPt)) : 0
        let normalizedTrack: Float = (clampedTrack == 0) ? 0.0 : clampedTrack
        let key = DescriptorLineKey(
            text: UTF16ExactStringKey(text),
            descriptor: descriptor,
            sizeTenths: sizeTenths,
            scaleTenths: scaleTenths,
            isRTL: isRTL,
            trackingBits: normalizedTrack.bitPattern
        )
        if let cached = descriptorLineCache[key] {
            return cached
        }
        let ctFont = font(descriptor: descriptor, sizePt: sizePt)
        var attrs: [NSAttributedString.Key: Any] = [NSAttributedString.Key(kCTFontAttributeName as String): ctFont]
        if normalizedTrack != 0 {
            attrs[NSAttributedString.Key(kCTKernAttributeName as String)] = CGFloat(normalizedTrack)
        }
        var writingDir: CTWritingDirection = isRTL ? .rightToLeft : .leftToRight
        let paraStyle = withUnsafePointer(to: &writingDir) { ptr -> CTParagraphStyle in
            var setting = CTParagraphStyleSetting(
                spec: .baseWritingDirection,
                valueSize: MemoryLayout<CTWritingDirection>.size,
                value: ptr
            )
            return CTParagraphStyleCreate(&setting, 1)
        }
        attrs[NSAttributedString.Key(kCTParagraphStyleAttributeName as String)] = paraStyle
        let attrStr = NSAttributedString(string: text, attributes: attrs)
        let ctLine = CTLineCreateWithAttributedString(attrStr)
        let shaped = shapeCTLine(ctLine, scale: safeScale)
        if descriptorLineCache.count >= 800 {
            descriptorLineCache.removeAll(keepingCapacity: true)
        }
        descriptorLineCache[key] = shaped
        return shaped
    }

    /// Shapes a pre-built CoreText `CTLine` into subpixel-quantized atlas `PositionedGlyph` entries.
    public func shapeCTLine(_ ctLine: CTLine, scale: Float, scaleTenths: Int? = nil) -> ShapedLine {
        _ = scaleTenths
        let safeScale = max(1.0, scale.isFinite ? scale : 2.0)
        let resolvedScaleTenths = Int((safeScale * 10).rounded())
        var ascent: CGFloat = 0
        var descent: CGFloat = 0
        var leading: CGFloat = 0
        let width = CTLineGetTypographicBounds(ctLine, &ascent, &descent, &leading)
        let runs = CTLineGetGlyphRuns(ctLine) as NSArray
        var positioned: [PositionedGlyph] = []
        let phaseSteps: Float = safeScale >= 1.5 ? 2.0 : 4.0
        let phaseStepScale: UInt8 = safeScale >= 1.5 ? 2 : 1
        for runAny in runs {
            let run = runAny as! CTRun
            let count = CTRunGetGlyphCount(run)
            guard count > 0 else { continue }
            let runAttrs = CTRunGetAttributes(run) as NSDictionary
            guard let runFontAny = runAttrs[kCTFontAttributeName as String] else { continue }
            let runFont = runFontAny as! CTFont
            let meta = fontMeta(for: runFont)
            let glyphsPtr = CTRunGetGlyphsPtr(run)
            let posPtr = CTRunGetPositionsPtr(run)
            if glyphsPtr == nil {
                if scratchGlyphs.count < count { scratchGlyphs = [CGGlyph](repeating: 0, count: count) }
                CTRunGetGlyphs(run, CFRange(location: 0, length: count), &scratchGlyphs)
            }
            if posPtr == nil {
                if scratchPositions.count < count { scratchPositions = [CGPoint](repeating: .zero, count: count) }
                CTRunGetPositions(run, CFRange(location: 0, length: count), &scratchPositions)
            }
            for i in 0..<count {
                let g = glyphsPtr != nil ? glyphsPtr![i] : scratchGlyphs[i]
                let pos = posPtr != nil ? posPtr![i] : scratchPositions[i]
                let rawPx = Float(pos.x) * safeScale
                let basePx = floorf(rawPx + 0.002)
                let frac = max(0, rawPx - basePx)
                let phase = UInt8(min(Int(phaseSteps) - 1, max(0, Int(floorf(frac * phaseSteps))))) &* phaseStepScale
                if let entry = rasterizeGlyphIfNeeded(glyph: g, ctFont: runFont, meta: meta, scale: safeScale, scaleTenths: resolvedScaleTenths, subpixelPhase: phase) {
                    positioned.append(PositionedGlyph(entry: entry, xPt: basePx / safeScale, yPt: Float(pos.y)))
                }
            }
        }
        return ShapedLine(
            glyphs: positioned,
            widthPt: Float(width),
            ascentPt: Float(ascent),
            descentPt: Float(descent),
            heightPt: Float(ascent + descent + leading)
        )
    }

    /// Lays out a multi-style `AttributedText` paragraph using CoreText `CTFramesetter`,
    /// preserving mixed fonts, weights, colors, inline background pills, underlines, strikethroughs, and links.
    public func layoutAttributedText(
        _ attributed: AttributedText,
        maxWidthPt: CGFloat,
        scale: Float,
        lineSpacingPt: Float = 3.0,
        isRTL: Bool = false
    ) -> AttributedLayout {
        guard !attributed.isEmpty, maxWidthPt > 4 else {
            return AttributedLayout(lines: [], links: [], totalWidthPt: 0, totalHeightPt: 0)
        }
        if isMarkedVolatile {
            _ = setIdlePurgeable(false)
        }
        let safeScale = max(1.0, scale.isFinite ? scale : 2.0)
        let scaleTenths = Int((safeScale * 10).rounded())
        let phaseSteps: Float = safeScale >= 1.5 ? 2.0 : 4.0
        let phaseStepScale: UInt8 = safeScale >= 1.5 ? 2 : 1
        let spanIndexKey = NSAttributedString.Key("dev.zerokit.spanIndex")

        let mutable = NSMutableAttributedString()
        var writingDir: CTWritingDirection = isRTL ? .rightToLeft : .leftToRight
        var lineBreak: CTLineBreakMode = .byWordWrapping
        let paraStyle: CTParagraphStyle = withUnsafePointer(to: &writingDir) { dirPtr in
            withUnsafePointer(to: &lineBreak) { lbPtr in
                var settings = [
                    CTParagraphStyleSetting(
                        spec: .baseWritingDirection,
                        valueSize: MemoryLayout<CTWritingDirection>.size,
                        value: dirPtr
                    ),
                    CTParagraphStyleSetting(
                        spec: .lineBreakMode,
                        valueSize: MemoryLayout<CTLineBreakMode>.size,
                        value: lbPtr
                    )
                ]
                return CTParagraphStyleCreate(&settings, settings.count)
            }
        }

        for (idx, span) in attributed.spans.enumerated() where !span.text.isEmpty {
            let ctFont = font(descriptor: span.font, sizePt: span.sizePt)
            var attrs: [NSAttributedString.Key: Any] = [
                NSAttributedString.Key(kCTFontAttributeName as String): ctFont,
                NSAttributedString.Key(kCTParagraphStyleAttributeName as String): paraStyle,
                spanIndexKey: NSNumber(value: idx)
            ]
            if Self.clampedTrackingTenths(span.trackingPt) != 0 {
                attrs[NSAttributedString.Key(kCTKernAttributeName as String)] = CGFloat(span.trackingPt)
            }
            mutable.append(NSAttributedString(string: span.text, attributes: attrs))
        }

        let framesetter = CTFramesetterCreateWithAttributedString(mutable)
        let constraint = CGSize(width: maxWidthPt, height: CGFloat.greatestFiniteMagnitude)
        let suggested = CTFramesetterSuggestFrameSizeWithConstraints(framesetter, CFRange(location: 0, length: 0), nil, constraint, nil)
        let frameH = max(suggested.height + 64, 64)
        let path = CGPath(rect: CGRect(x: 0, y: 0, width: maxWidthPt, height: frameH), transform: nil)
        let frame = CTFramesetterCreateFrame(framesetter, CFRange(location: 0, length: 0), path, nil)
        let ctLines = CTFrameGetLines(frame) as NSArray
        var lineOrigins = [CGPoint](repeating: .zero, count: ctLines.count)
        if !lineOrigins.isEmpty {
            CTFrameGetLineOrigins(frame, CFRange(location: 0, length: ctLines.count), &lineOrigins)
        }
        let fullNSString = mutable.string as NSString

        var outLines: [AttributedLayout.Line] = []
        var outLinks: [AttributedLinkRect] = []
        var cursorY: Float = 0
        var maxLineW: Float = 0

        for lineIdx in 0..<ctLines.count {
            let ctLine = ctLines[lineIdx] as! CTLine
            let lineOriginXPt = lineOrigins[lineIdx].x
            let lineOriginX = Float(lineOriginXPt)
            var ascent: CGFloat = 0
            var descent: CGFloat = 0
            var leading: CGFloat = 0
            let lineW = Float(CTLineGetTypographicBounds(ctLine, &ascent, &descent, &leading))
            let lineH = max(Float(ascent + descent + leading), 12.0)
            let baselineY = cursorY + Float(ascent)
            let cfLineRange = CTLineGetStringRange(ctLine)
            let lineRange = cfLineRange.location..<(cfLineRange.location + cfLineRange.length)
            maxLineW = max(maxLineW, lineOriginX + lineW)

            let runs = CTLineGetGlyphRuns(ctLine) as NSArray
            var outRuns: [AttributedLayout.RunDraw] = []
            for runAny in runs {
                let run = runAny as! CTRun
                let count = CTRunGetGlyphCount(run)
                guard count > 0 else { continue }
                let runAttrs = CTRunGetAttributes(run) as NSDictionary
                guard let runFontAny = runAttrs[kCTFontAttributeName as String] else { continue }
                let runFont = runFontAny as! CTFont
                let spanIdx = (runAttrs[spanIndexKey] as? NSNumber)?.intValue ?? 0
                let span = (spanIdx >= 0 && spanIdx < attributed.spans.count) ? attributed.spans[spanIdx] : TextSpan("")
                let meta = fontMeta(for: runFont)

                let glyphsPtr = CTRunGetGlyphsPtr(run)
                let posPtr = CTRunGetPositionsPtr(run)
                if glyphsPtr == nil {
                    if scratchGlyphs.count < count { scratchGlyphs = [CGGlyph](repeating: 0, count: count) }
                    CTRunGetGlyphs(run, CFRange(location: 0, length: count), &scratchGlyphs)
                }
                if posPtr == nil {
                    if scratchPositions.count < count { scratchPositions = [CGPoint](repeating: .zero, count: count) }
                    CTRunGetPositions(run, CFRange(location: 0, length: count), &scratchPositions)
                }

                var runGlyphs: [PositionedGlyph] = []
                runGlyphs.reserveCapacity(count)
                for i in 0..<count {
                    let g = glyphsPtr != nil ? glyphsPtr![i] : scratchGlyphs[i]
                    let pos = posPtr != nil ? posPtr![i] : scratchPositions[i]
                    let rawPx = (lineOriginX + Float(pos.x)) * safeScale
                    let basePx = floorf(rawPx + 0.002)
                    let frac = max(0, rawPx - basePx)
                    let phase = UInt8(min(Int(phaseSteps) - 1, max(0, Int(floorf(frac * phaseSteps))))) &* phaseStepScale
                    if let entry = rasterizeGlyphIfNeeded(glyph: g, ctFont: runFont, meta: meta, scale: safeScale, scaleTenths: scaleTenths, subpixelPhase: phase) {
                        runGlyphs.append(PositionedGlyph(entry: entry, xPt: basePx / safeScale, yPt: Float(pos.y)))
                    }
                }

                var runAsc: CGFloat = 0
                var runDesc: CGFloat = 0
                var runLead: CGFloat = 0
                let runW = CGFloat(CTRunGetTypographicBounds(run, CFRange(location: 0, length: 0), &runAsc, &runDesc, &runLead))
                let firstPos = posPtr != nil ? posPtr![0] : scratchPositions[0]
                let cfRunRange = CTRunGetStringRange(run)
                let runRange = cfRunRange.location..<(cfRunRange.location + cfRunRange.length)
                let runRect = CGRect(
                    x: lineOriginXPt + firstPos.x,
                    y: CGFloat(baselineY) - runAsc,
                    width: max(0, runW),
                    height: max(1, runAsc + runDesc)
                )
                outRuns.append(AttributedLayout.RunDraw(
                    glyphs: runGlyphs,
                    color: span.color,
                    sizePt: span.sizePt,
                    backgroundColor: span.backgroundColor,
                    backgroundCornerRadiusPt: span.backgroundCornerRadiusPt,
                    underline: span.underline,
                    strikethrough: span.strikethrough,
                    linkID: span.linkID,
                    rectPt: runRect,
                    baselineYPt: baselineY,
                    utf16Range: runRange
                ))
                if let lid = span.linkID, runRect.width > 0.5 {
                    let clampedLoc = max(0, min(fullNSString.length, cfRunRange.location))
                    let clampedLen = max(0, min(fullNSString.length - clampedLoc, cfRunRange.length))
                    let visibleText = clampedLen > 0
                        ? fullNSString.substring(with: NSRange(location: clampedLoc, length: clampedLen))
                        : ""
                    outLinks.append(AttributedLinkRect(linkID: lid, text: visibleText, rectPt: runRect, utf16Range: runRange))
                }
            }

            outLines.append(AttributedLayout.Line(
                baselineYPt: baselineY,
                topYPt: cursorY,
                heightPt: lineH,
                widthPt: lineW,
                utf16Range: lineRange,
                runs: outRuns
            ))
            cursorY += lineH + (lineIdx + 1 < ctLines.count ? max(0, lineSpacingPt) : 0)
        }

        return AttributedLayout(
            lines: outLines,
            links: outLinks,
            totalWidthPt: maxLineW,
            totalHeightPt: cursorY
        )
    }

    @inline(__always)
    private static func normDoubleBits(_ v: CGFloat) -> UInt64 {
        let d = Double(v)
        return (d == 0.0 ? 0.0 : d).bitPattern
    }

    private func fontID(for ctFont: CTFont) -> UInt32 {
        let ps = CTFontCopyPostScriptName(ctFont) as String
        let traits = CTFontGetSymbolicTraits(ctFont).rawValue
        let m = CTFontGetMatrix(ctFont)
        let key = FontIdentityKey(
            postScriptName: ps,
            symbolicTraits: traits,
            mA: Self.normDoubleBits(m.a),
            mB: Self.normDoubleBits(m.b),
            mC: Self.normDoubleBits(m.c),
            mD: Self.normDoubleBits(m.d),
            mTX: Self.normDoubleBits(m.tx),
            mTY: Self.normDoubleBits(m.ty)
        )
        if let id = fontIDByIdentity[key] { return id }
        let id = nextFontID
        nextFontID &+= 1
        fontIDByIdentity[key] = id
        return id
    }

    public func lineHeight(role: FontRole, sizePt: CGFloat, multiplier: CGFloat = 1.32) -> Float {
        let scaledSize = Self.clampedScaledFontSize(sizePt, textScale: systemTextScale)
        let mult = multiplier.isFinite ? max(0.5, min(4.0, multiplier)) : 1.32
        let ctFont = font(role: role, sizePt: sizePt)
        let natural = CTFontGetAscent(ctFont) + CTFontGetDescent(ctFont) + CTFontGetLeading(ctFont)
        return Float(max(natural, scaledSize * mult).rounded(.up))
    }

    /// Returns the offset from `yPt` to the optical cap-height vertical center (`ascent - capHeight * 0.5`),
    /// so `yPt = centerYPt - centeredOriginYOffset(...)` centers single-line text optically to the subpixel.
    public func centeredOriginYOffset(role: FontRole, sizePt: CGFloat) -> Float {
        let ctFont = font(role: role, sizePt: sizePt)
        return Float(CTFontGetAscent(ctFont) - CTFontGetCapHeight(ctFont) * 0.5)
    }

    /// Text-aware optical vertical centering offset that accounts for CoreText fallback-font line ascent
    /// expansion (e.g., CJK or Emoji mixed with Latin) while preserving a zero-cost fast path for ASCII.
    public func centeredOriginYOffset(text: String, role: FontRole, sizePt: CGFloat, scale: Float = 2.0) -> Float {
        let ctFont = font(role: role, sizePt: sizePt)
        if text.isEmpty || text.utf8.allSatisfy({ $0 < 0x80 }) {
            return Float(CTFontGetAscent(ctFont) - CTFontGetCapHeight(ctFont) * 0.5)
        }
        let shaped = shapeLine(text: text, role: role, sizePt: sizePt, scale: scale)
        return shaped.ascentPt - Float(CTFontGetCapHeight(ctFont)) * 0.5
    }

    public func measureWidth(text: String, role: FontRole, sizePt: CGFloat, trackingPt: Float = 0) -> CGFloat {
        guard !text.isEmpty else { return 0 }
        let scaledSize = Self.clampedScaledFontSize(sizePt, textScale: systemTextScale)
        let sizeTenths = Int((scaledSize * 10).rounded())
        let trackingTenths = Self.clampedTrackingTenths(trackingPt)

        // O(1) fixed-pitch ASCII fast path for `.mono` / `.monoMedium` (~2 ns vs ~3,000 ns CTLine!)
        if trackingTenths == 0 && (role == .mono || role == .monoMedium) {
            var isPrintableASCII = true
            var asciiCount = 0
            for b in text.utf8 {
                if b < 0x20 || b > 0x7E { isPrintableASCII = false; break }
                asciiCount &+= 1
            }
            if isPrintableASCII {
                let fKey = FontKey(role: role, sizeTenths: sizeTenths)
                let adv: CGFloat
                if let cachedAdv = monoAdvanceCache[fKey] {
                    adv = cachedAdv
                } else {
                    let ctFont = font(role: role, sizePt: sizePt)
                    let attr = NSAttributedString(string: "M", attributes: [NSAttributedString.Key(kCTFontAttributeName as String): ctFont])
                    let line = CTLineCreateWithAttributedString(attr)
                    adv = CGFloat(CTLineGetTypographicBounds(line, nil, nil, nil))
                    monoAdvanceCache[fKey] = adv
                }
                return CGFloat(asciiCount) * adv
            }
        }

        let key = WidthKey(text: UTF16ExactStringKey(text), role: role, sizeTenths: sizeTenths, trackingTenths: trackingTenths)
        if let cached = fullWidthCache[key] { return cached }
        if let cachedPrev = fullWidthCachePrev[key] {
            fullWidthCache[key] = cachedPrev
            return cachedPrev
        }

        let ctFont = font(role: role, sizePt: sizePt)
        var attrs: [NSAttributedString.Key: Any] = [NSAttributedString.Key(kCTFontAttributeName as String): ctFont]
        if trackingTenths != 0 {
            attrs[NSAttributedString.Key(kCTKernAttributeName as String)] = NSNumber(value: trackingPt)
        }
        let attr = NSAttributedString(string: text, attributes: attrs)
        let line = CTLineCreateWithAttributedString(attr)
        let width = CGFloat(CTLineGetTypographicBounds(line, nil, nil, nil))
        if fullWidthCache.count >= 2400 {
            fullWidthCachePrev = fullWidthCache
            fullWidthCache.removeAll(keepingCapacity: true)
        }
        fullWidthCache[key] = width
        return width
    }

    /// Maps an X offset in points along a single rendered line to a UTF-16 character index.
    public func characterIndex(in text: String, atXPt xPt: CGFloat, role: FontRole, sizePt: CGFloat) -> Int {
        guard !text.isEmpty else { return 0 }
        if xPt <= 0 { return 0 }
        let ctFont = font(role: role, sizePt: sizePt)
        let attr = NSAttributedString(string: text, attributes: [NSAttributedString.Key(kCTFontAttributeName as String): ctFont])
        let line = CTLineCreateWithAttributedString(attr)
        let idx = CTLineGetStringIndexForPosition(line, CGPoint(x: xPt, y: 0))
        if idx == kCFNotFound { return (text as NSString).length }
        return max(0, min((text as NSString).length, idx))
    }

    /// Maps a UTF-16 character offset in a single line to its horizontal point offset.
    public func xOffset(in text: String, utf16Index: Int, role: FontRole, sizePt: CGFloat) -> CGFloat {
        guard !text.isEmpty else { return 0 }
        let clamped = max(0, min((text as NSString).length, utf16Index))
        let ctFont = font(role: role, sizePt: sizePt)
        let attr = NSAttributedString(string: text, attributes: [NSAttributedString.Key(kCTFontAttributeName as String): ctFont])
        let line = CTLineCreateWithAttributedString(attr)
        return CTLineGetOffsetForStringIndex(line, clamped, nil)
    }

    public func truncateSingleLine(text: String, role: FontRole, sizePt: CGFloat, maxWidthPt: CGFloat, trackingPt: Float = 0) -> String {
        guard !text.isEmpty, maxWidthPt > 4 else { return "" }
        if measureWidth(text: text, role: role, sizePt: sizePt, trackingPt: trackingPt) <= maxWidthPt { return text }

        let scaledSize = max(6.0, sizePt * systemTextScale)
        let bucket = max(1, Int((maxWidthPt / 4.0).rounded(.down)))
        let trackingTenths = Int((trackingPt * 10).rounded())
        let key = TruncateKey(
            text: UTF16ExactStringKey(text),
            role: role,
            sizeTenths: Int((scaledSize * 10).rounded()),
            widthBucket: bucket,
            trackingTenths: trackingTenths
        )
        if let cached = truncateCache[key] { return cached }
        if let cachedPrev = truncateCachePrev[key] {
            truncateCache[key] = cachedPrev
            return cachedPrev
        }

        let ellipsis = "…"
        let ellW = measureWidth(text: ellipsis, role: role, sizePt: sizePt, trackingPt: trackingPt)
        let bucketFloorW = CGFloat(bucket) * 4.0
        let targetW = min(maxWidthPt, bucketFloorW)
        let avail = max(0, targetW - ellW)
        let ctFont = font(role: role, sizePt: sizePt)
        var attrs: [NSAttributedString.Key: Any] = [NSAttributedString.Key(kCTFontAttributeName as String): ctFont]
        if trackingTenths != 0 {
            attrs[NSAttributedString.Key(kCTKernAttributeName as String)] = NSNumber(value: trackingPt)
        }
        let attr = NSAttributedString(string: text, attributes: attrs)
        let typesetter = CTTypesetterCreateWithAttributedString(attr)
        let ns = text as NSString
        var safeCount = max(0, min(ns.length, CTTypesetterSuggestClusterBreak(typesetter, 0, Double(avail))))
        var result = (safeCount > 0 ? ns.substring(to: safeCount).trimmingCharacters(in: .whitespaces) : "") + ellipsis
        // Exact grapheme-cluster backward guard against ligature/kerning overshoot
        while safeCount > 0 {
            let candidateLine = CTLineCreateWithAttributedString(NSAttributedString(string: result, attributes: attrs))
            if CGFloat(CTLineGetTypographicBounds(candidateLine, nil, nil, nil)) <= targetW {
                break
            }
            let seq = ns.rangeOfComposedCharacterSequence(at: safeCount - 1)
            safeCount = seq.location
            result = (safeCount > 0 ? ns.substring(to: safeCount).trimmingCharacters(in: .whitespaces) : "") + ellipsis
        }

        if truncateCache.count >= 1600 {
            truncateCachePrev = truncateCache
            truncateCache.removeAll(keepingCapacity: true)
        }
        truncateCache[key] = result
        return result
    }

    /// Wraps text preserving explicit line breaks and recording join separators for clean copy-paste.
    public func wrapLines(
        text: String,
        role: FontRole,
        sizePt: CGFloat,
        maxWidthPt: CGFloat,
        maxLines: Int = 0,
        trackingPt: Float = 0
    ) -> [WrappedLine] {
        guard !text.isEmpty else { return [WrappedLine(text: "", trailingJoin: .newline)] }
        let safeMaxW = max(16.0, min(1_000_000.0, maxWidthPt.isFinite ? maxWidthPt : 1_000_000.0))
        if !text.contains("\n"), measureWidth(text: text, role: role, sizePt: sizePt, trackingPt: trackingPt) <= safeMaxW {
            return [WrappedLine(text: text, trailingJoin: .newline)]
        }

        let scaledSize = Self.clampedScaledFontSize(sizePt, textScale: systemTextScale)
        let bucket = max(1, Int((safeMaxW / 4.0).rounded(.down)))
        let trackingTenths = Self.clampedTrackingTenths(trackingPt)
        let key = WrapKey(
            text: UTF16ExactStringKey(text),
            role: role,
            sizeTenths: Int((scaledSize * 10).rounded()),
            widthBucket: bucket,
            maxLines: maxLines,
            trackingTenths: trackingTenths
        )
        if let cached = wrapCache[key] { return cached }
        if let cachedPrev = wrapCachePrev[key] {
            wrapCache[key] = cachedPrev
            return cachedPrev
        }

        let ctFont = font(role: role, sizePt: sizePt)
        var baseAttrs: [NSAttributedString.Key: Any] = [NSAttributedString.Key(kCTFontAttributeName as String): ctFont]
        if trackingTenths != 0 {
            baseAttrs[NSAttributedString.Key(kCTKernAttributeName as String)] = NSNumber(value: trackingPt)
        }
        var out: [WrappedLine] = []
        let paragraphs = text.split(separator: "\n", omittingEmptySubsequences: false)

        outer: for (pIdx, paraSub) in paragraphs.enumerated() {
            let para = String(paraSub)
            if para.isEmpty {
                out.append(WrappedLine(text: "", trailingJoin: .newline))
                if maxLines > 0, out.count >= maxLines { break outer }
                continue
            }
            let attr = NSAttributedString(string: para, attributes: baseAttrs)
            let typesetter = CTTypesetterCreateWithAttributedString(attr)
            let ns = para as NSString
            var start = 0
            while start < ns.length {
                if maxLines > 0, out.count == maxLines - 1 {
                    let rem = ns.substring(from: start)
                    let fitted = truncateSingleLine(text: rem, role: role, sizePt: sizePt, maxWidthPt: safeMaxW, trackingPt: trackingPt)
                    out.append(WrappedLine(text: fitted, trailingJoin: .newline))
                    break outer
                }
                var count = CTTypesetterSuggestLineBreak(typesetter, start, Double(safeMaxW))
                if count <= 0 { count = 1 }
                let end = min(ns.length, start + count)
                let raw = ns.substring(with: NSRange(location: start, length: end - start))
                let isLastInPara = (end >= ns.length)
                let trimmed = isLastInPara ? raw : raw.replacingOccurrences(of: "\\s+$", with: "", options: .regularExpression)
                let join: LineJoinSeparator = isLastInPara ? .newline : (trimmed.count < raw.count ? .space : .empty)
                out.append(WrappedLine(text: trimmed, trailingJoin: join))
                start = end
            }
            if pIdx < paragraphs.count - 1, maxLines > 0, out.count >= maxLines { break }
        }

        if wrapCache.count >= 1600 {
            wrapCachePrev = wrapCache
            wrapCache.removeAll(keepingCapacity: true)
        }
        wrapCache[key] = out
        return out
    }

    /// Exact UTF-16 line-break ranges for a single paragraph (no newline inside `paraText`).
    /// Preserves exact UTF-16 source indices even across multiple trailing spaces or tabs.
    public func wrapParagraphRanges(
        paraText: String,
        role: FontRole,
        sizePt: CGFloat,
        maxWidthPt: CGFloat
    ) -> [(text: String, localUTF16Range: Range<Int>)] {
        let ns = paraText as NSString
        guard ns.length > 0 else { return [("", 0..<0)] }
        let safeMaxW = max(16.0, maxWidthPt)
        let ctFont = font(role: role, sizePt: sizePt)
        let attr = NSAttributedString(string: paraText, attributes: [NSAttributedString.Key(kCTFontAttributeName as String): ctFont])
        let typesetter = CTTypesetterCreateWithAttributedString(attr)
        var out: [(text: String, localUTF16Range: Range<Int>)] = []
        var start = 0
        while start < ns.length {
            var count = CTTypesetterSuggestLineBreak(typesetter, start, Double(safeMaxW))
            if count <= 0 { count = 1 }
            let end = min(ns.length, start + count)
            let raw = ns.substring(with: NSRange(location: start, length: end - start))
            out.append((raw, start..<end))
            start = end
        }
        return out
    }

    /// Shapes a single line into cached atlas glyph quads (Retina 1x/2x, full multilingual + Emoji).
    public func shapeLine(
        text: String,
        role: FontRole,
        sizePt: CGFloat,
        scale: Float,
        isRTL: Bool = false,
        trackingPt: Float = 0
    ) -> ShapedLine {
        if isMarkedVolatile {
            _ = setIdlePurgeable(false)
        }
        guard !text.isEmpty else {
            return ShapedLine(glyphs: [], widthPt: 0, ascentPt: Float(sizePt * 0.8), descentPt: Float(sizePt * 0.2), heightPt: Float(sizePt * 1.2))
        }
        let scaledSize = max(6.0, sizePt * systemTextScale)
        let safeScale = max(1.0, scale)
        let trackingTenths = Int((trackingPt * 10).rounded())
        let key = LineKey(
            text: UTF16ExactStringKey(text),
            role: role,
            sizeTenths: Int((scaledSize * 10).rounded()),
            scaleTenths: Int((safeScale * 10).rounded()),
            isRTL: isRTL,
            trackingTenths: trackingTenths
        )
        if let cached = shapedLineCache[key] { return cached }
        if let cachedPrev = shapedLineCachePrev[key] {
            shapedLineCache[key] = cachedPrev
            return cachedPrev
        }

        let ctFont = font(role: role, sizePt: sizePt)
        var attrs: [NSAttributedString.Key: Any] = [NSAttributedString.Key(kCTFontAttributeName as String): ctFont]
        if trackingTenths != 0 {
            attrs[NSAttributedString.Key(kCTKernAttributeName as String)] = NSNumber(value: trackingPt)
        }
        if isRTL {
            var dir: CTWritingDirection = .rightToLeft
            let setting = withUnsafePointer(to: &dir) { ptr in
                CTParagraphStyleSetting(
                    spec: .baseWritingDirection,
                    valueSize: MemoryLayout<CTWritingDirection>.size,
                    value: ptr
                )
            }
            let paraStyle = withUnsafePointer(to: setting) { ptr in
                CTParagraphStyleCreate(ptr, 1)
            }
            attrs[NSAttributedString.Key(kCTParagraphStyleAttributeName as String)] = paraStyle
        }
        let attr = NSAttributedString(string: text, attributes: attrs)
        let line = CTLineCreateWithAttributedString(attr)

        var ascent: CGFloat = 0
        var descent: CGFloat = 0
        var leading: CGFloat = 0
        let width = CGFloat(CTLineGetTypographicBounds(line, &ascent, &descent, &leading))

        let runs = CTLineGetGlyphRuns(line) as? [CTRun] ?? []
        var positioned: [PositionedGlyph] = []
        positioned.reserveCapacity(text.count)

        let phaseSteps: Float = safeScale >= 2.0 ? 2.0 : 4.0
        let phaseStepScale: UInt8 = safeScale >= 2.0 ? 2 : 1
        let scaleTenths = Int((safeScale * 10).rounded())

        for run in runs {
            let count = CTRunGetGlyphCount(run)
            guard count > 0 else { continue }
            let runAttrs = CTRunGetAttributes(run) as NSDictionary
            let runFont: CTFont
            if let rawFont = runAttrs[kCTFontAttributeName as String],
               CFGetTypeID(rawFont as CFTypeRef) == CTFontGetTypeID() {
                runFont = rawFont as! CTFont
            } else {
                runFont = ctFont
            }
            let meta = fontMeta(for: runFont)

            let glyphsPtr = CTRunGetGlyphsPtr(run)
            let posPtr = CTRunGetPositionsPtr(run)
            if glyphsPtr == nil {
                if scratchGlyphs.count < count { scratchGlyphs = [CGGlyph](repeating: 0, count: count) }
                CTRunGetGlyphs(run, CFRange(location: 0, length: count), &scratchGlyphs)
            }
            if posPtr == nil {
                if scratchPositions.count < count { scratchPositions = [CGPoint](repeating: .zero, count: count) }
                CTRunGetPositions(run, CFRange(location: 0, length: count), &scratchPositions)
            }

            for i in 0..<count {
                let g = glyphsPtr != nil ? glyphsPtr![i] : scratchGlyphs[i]
                let pos = posPtr != nil ? posPtr![i] : scratchPositions[i]
                // Quantize horizontal position to integer device pixel + 2-phase (Retina, 0.25pt) or 4-phase (1×) subpixel shift
                let rawPx = Float(pos.x) * safeScale
                let basePx = floorf(rawPx + 0.002)
                let frac = max(0, rawPx - basePx)
                let phase = UInt8(min(Int(phaseSteps) - 1, max(0, Int(floorf(frac * phaseSteps))))) &* phaseStepScale
                if let entry = rasterizeGlyphIfNeeded(glyph: g, ctFont: runFont, meta: meta, scale: safeScale, scaleTenths: scaleTenths, subpixelPhase: phase) {
                    positioned.append(PositionedGlyph(
                        entry: entry,
                        xPt: basePx / safeScale,
                        yPt: Float(pos.y)
                    ))
                }
            }
        }

        let shaped = ShapedLine(
            glyphs: positioned,
            widthPt: Float(width),
            ascentPt: Float(ascent),
            descentPt: Float(descent),
            heightPt: Float(ascent + descent + leading)
        )
        if shapedLineCache.count >= 1600 {
            shapedLineCachePrev = shapedLineCache
            shapedLineCache.removeAll(keepingCapacity: true)
        }
        shapedLineCache[key] = shaped
        return shaped
    }

    private func fontMeta(for ctFont: CTFont) -> FontMeta {
        let oid = ObjectIdentifier(ctFont)
        if let cached = fontMetaByObjectID[oid] {
            return cached
        }
        let fid = fontID(for: ctFont)
        let traits = CTFontGetSymbolicTraits(ctFont)
        let isColor: Bool
        if traits.contains(.traitColorGlyphs) {
            isColor = true
        } else {
            let psName = CTFontCopyPostScriptName(ctFont) as String
            isColor = psName.localizedCaseInsensitiveContains("Emoji")
        }
        let meta = FontMeta(
            fontID: fid,
            isColor: isColor,
            sizeTenths: Int((CTFontGetSize(ctFont) * 10).rounded()),
            retainedFont: ctFont
        )
        if fontMetaByObjectID.count >= 512 {
            // Safe bulk eviction: drops both keys and retained fonts together so no stale ObjectIdentifier can ever survive.
            fontMetaByObjectID.removeAll(keepingCapacity: true)
        }
        fontMetaByObjectID[oid] = meta
        return meta
    }

    private func rasterizeGlyphIfNeeded(
        glyph: CGGlyph,
        ctFont: CTFont,
        meta: FontMeta,
        scale: Float,
        scaleTenths: Int,
        subpixelPhase: UInt8
    ) -> GlyphEntry? {
        if isMarkedVolatile {
            _ = setIdlePurgeable(false)
        }
        let isColor = meta.isColor
        let effectivePhase: UInt8 = isColor ? 0 : (subpixelPhase & 3)

        let key = GlyphKey(
            fontID: meta.fontID,
            sizeTenths: meta.sizeTenths,
            scaleTenths: scaleTenths,
            glyph: glyph,
            subpixelPhase: effectivePhase
        )
        if let cached = glyphCache[key] {
            return cached.pageIndex >= 0 ? cached : nil
        }

        var g = glyph
        var rect = CGRect.zero
        CTFontGetBoundingRectsForGlyphs(ctFont, .horizontal, &g, &rect, 1)
        guard rect.width > 0.01 && rect.height > 0.01 else {
            glyphCache[key] = Self.emptyGlyphEntry
            stateLock.lock()
            _cachedGlyphCountAtomic = glyphCache.count
            stateLock.unlock()
            return nil
        }

        let cgScale = CGFloat(scale)
        let padPx = 2
        // Snap glyph bitmap bounds to exact integer device pixels (+1px on maxX for subpixel shift)
        let minXPx = Int(floor(rect.minX * cgScale)) - padPx
        let minYPx = Int(floor(rect.minY * cgScale)) - padPx
        let maxXPx = Int(ceil(rect.maxX * cgScale)) + padPx + (isColor ? 0 : 1)
        let maxYPx = Int(ceil(rect.maxY * cgScale)) + padPx
        let pixW = max(2, maxXPx - minXPx)
        let pixH = max(2, maxYPx - minYPx)
        guard pixW < pageSize - 8 && pixH < pageSize - 8 else { return nil }

        let bytesPerRow = pixW * 4
        let byteCount = pixH * bytesPerRow
        if glyphPixelScratch.count < byteCount {
            glyphPixelScratch = [UInt8](repeating: 0, count: byteCount)
        }
        if isColor {
            glyphPixelScratch.withUnsafeMutableBytes { ptr in
                if let base = ptr.baseAddress { memset(base, 0, byteCount) }
            }
            let ok = glyphPixelScratch.withUnsafeMutableBytes { ptr -> Bool in
                guard let cgCtx = CGContext(
                    data: ptr.baseAddress,
                    width: pixW,
                    height: pixH,
                    bitsPerComponent: 8,
                    bytesPerRow: bytesPerRow,
                    space: colorSpace,
                    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
                ) else { return false }
                cgCtx.setAllowsAntialiasing(true)
                cgCtx.setShouldAntialias(true)
                cgCtx.interpolationQuality = .high
                cgCtx.scaleBy(x: cgScale, y: cgScale)
                cgCtx.textMatrix = .identity
                var drawPt = CGPoint(x: -CGFloat(minXPx) / cgScale, y: -CGFloat(minYPx) / cgScale)
                CTFontDrawGlyphs(ctFont, &g, &drawPt, 1, cgCtx)
                return true
            }
            guard ok else { return nil }
        } else {
            // True Apple macOS CoreGraphics optical stem smoothing:
            // Draw black ink onto an opaque white RGB surface with Font Smoothing + Subpixel Positioning enabled
            // (CoreGraphics only engages macOS stem smoothing on opaque RGB contexts), then invert luminance to alpha!
            glyphPixelScratch.withUnsafeMutableBytes { ptr in
                if let base = ptr.baseAddress { memset(base, 0xFF, byteCount) }
            }
            let subpxShiftPt = (CGFloat(effectivePhase) * 0.25) / cgScale
            let ok = glyphPixelScratch.withUnsafeMutableBytes { ptr -> Bool in
                guard let cgCtx = CGContext(
                    data: ptr.baseAddress,
                    width: pixW,
                    height: pixH,
                    bitsPerComponent: 8,
                    bytesPerRow: bytesPerRow,
                    space: colorSpace,
                    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
                ) else { return false }
                cgCtx.setAllowsAntialiasing(true)
                cgCtx.setShouldAntialias(true)
                cgCtx.setAllowsFontSmoothing(true)
                cgCtx.setShouldSmoothFonts(true)
                cgCtx.setAllowsFontSubpixelPositioning(true)
                cgCtx.setShouldSubpixelPositionFonts(true)
                cgCtx.setAllowsFontSubpixelQuantization(false)
                cgCtx.setShouldSubpixelQuantizeFonts(false)
                cgCtx.scaleBy(x: cgScale, y: cgScale)
                cgCtx.textMatrix = .identity
                cgCtx.setFillColor(red: 0, green: 0, blue: 0, alpha: 1)
                var drawPt = CGPoint(x: -CGFloat(minXPx) / cgScale + subpxShiftPt, y: -CGFloat(minYPx) / cgScale)
                CTFontDrawGlyphs(ctFont, &g, &drawPt, 1, cgCtx)
                return true
            }
            guard ok else { return nil }
            let countPx = pixW * pixH
            if monoUploadScratch.count < countPx {
                monoUploadScratch = [UInt8](repeating: 0, count: countPx)
            }
            glyphPixelScratch.withUnsafeBufferPointer { srcBuf in
                monoUploadScratch.withUnsafeMutableBufferPointer { dstBuf in
                    guard let pBase = srcBuf.baseAddress, let dBase = dstBuf.baseAddress else { return }
                    for p in 0..<countPx {
                        let off = p &* 4
                        let r = UInt32(pBase[off])
                        let gr = UInt32(pBase[off &+ 1])
                        let b = UInt32(pBase[off &+ 2])
                        if r == 255 && gr == 255 && b == 255 {
                            dBase[p] = 0
                        } else {
                            let lum = (77 &* r &+ 150 &* gr &+ 29 &* b) >> 8
                            dBase[p] = UInt8(255 &- lum)
                        }
                    }
                }
            }
        }

        let useR8 = !isColor
        let slot: AtlasSlot?
        if useR8 {
            slot = allocateSlot(widthPx: pixW, heightPx: pixH, pixels: monoUploadScratch, isR8: true)
        } else {
            slot = allocateSlot(widthPx: pixW, heightPx: pixH, pixels: glyphPixelScratch, isR8: false)
        }
        guard let slot else { return nil }
        let entry = GlyphEntry(
            pageIndex: slot.pageIndex,
            u0: slot.u0,
            v0: slot.v0,
            u1: slot.u1,
            v1: slot.v1,
            bearingXPt: Float(minXPx) / scale,
            bearingYPt: Float(minYPx) / scale,
            widthPt: Float(pixW) / scale,
            heightPt: Float(pixH) / scale,
            isColor: isColor,
            isR8: useR8
        )
        glyphCache[key] = entry
        stateLock.lock()
        _cachedGlyphCountAtomic = glyphCache.count
        stateLock.unlock()
        return entry
    }

    /// Rasterizes an SF Symbol via the platform-installed rasterizer into `.r8Unorm` (for `.monochrome`)
    /// or `.rgba8Unorm` color atlas pages (for `.hierarchical`, `.palette`, and `.multicolor`).
    public func symbolEntry(
        name: String,
        pointSize: CGFloat,
        role: FontRole = .medium,
        scale: Float,
        renderingMode: CanvasSymbolRenderingMode = .monochrome
    ) -> SymbolEntry? {
        if isMarkedVolatile {
            _ = setIdlePurgeable(false)
        }
        let scaledSize = max(6.0, pointSize * systemTextScale)
        let safeScale = max(1.0, scale)
        let styled = styledSymbolRasterizer
        let effectiveMode: CanvasSymbolRenderingMode = (renderingMode.isColorSurface && styled != nil) ? renderingMode : .monochrome
        let key = SymbolKey(
            name: name,
            role: role,
            sizeTenths: Int((scaledSize * 10).rounded()),
            scaleTenths: Int((safeScale * 10).rounded()),
            renderingMode: effectiveMode
        )
        if let cached = symbolCache[key] { return cached }

        let cgImage: CGImage?
        let useColorSurface: Bool
        if effectiveMode.isColorSurface, let styled {
            cgImage = styled(name, scaledSize, role, CGFloat(safeScale), effectiveMode)
            useColorSurface = true
        } else if let rasterizer = symbolRasterizer {
            cgImage = rasterizer(name, scaledSize, role, CGFloat(safeScale))
            useColorSurface = false
        } else if let styled {
            cgImage = styled(name, scaledSize, role, CGFloat(safeScale), .monochrome)
            useColorSurface = false
        } else {
            return nil
        }
        guard let cgImage else { return nil }
        let pixW = cgImage.width
        let pixH = cgImage.height
        guard pixW > 0, pixH > 0, pixW < pageSize - 8, pixH < pageSize - 8 else { return nil }

        let bytesPerRow = pixW * 4
        var rgba = [UInt8](repeating: 0, count: pixH * bytesPerRow)
        let drew = rgba.withUnsafeMutableBytes { rawBuf -> Bool in
            guard let base = rawBuf.baseAddress,
                  let cgCtx = CGContext(
                      data: base,
                      width: pixW,
                      height: pixH,
                      bitsPerComponent: 8,
                      bytesPerRow: bytesPerRow,
                      space: colorSpace,
                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
                  ) else { return false }
            let rect = CGRect(x: 0, y: 0, width: pixW, height: pixH)
            cgCtx.draw(cgImage, in: rect)
            return true
        }
        guard drew else { return nil }

        let slot: AtlasSlot?
        let isR8 = !useColorSurface
        if isR8 {
            // Extract alpha channel into 1 B/px `.r8Unorm` mono atlas page (4x less VRAM than `.rgba8Unorm`)
            let countPx = pixW * pixH
            var r8 = [UInt8](repeating: 0, count: countPx)
            rgba.withUnsafeBufferPointer { src in
                r8.withUnsafeMutableBufferPointer { dst in
                    guard let sBase = src.baseAddress, let dBase = dst.baseAddress else { return }
                    for p in 0..<countPx {
                        dBase[p] = sBase[p &* 4 &+ 3]
                    }
                }
            }
            slot = allocateSlot(widthPx: pixW, heightPx: pixH, pixels: r8, isR8: true)
        } else {
            slot = allocateSlot(widthPx: pixW, heightPx: pixH, pixels: rgba, isR8: false)
        }
        guard let slot else { return nil }
        let entry = SymbolEntry(
            pageIndex: slot.pageIndex,
            u0: slot.u0,
            v0: slot.v0,
            u1: slot.u1,
            v1: slot.v1,
            widthPt: Float(CGFloat(pixW) / CGFloat(safeScale)),
            heightPt: Float(CGFloat(pixH) / CGFloat(safeScale)),
            isR8: isR8
        )
        symbolCache[key] = entry
        return entry
    }

    private struct AtlasSlot {
        let pageIndex: Int
        let u0: Float
        let v0: Float
        let u1: Float
        let v1: Float
    }

    private func allocateSlot(widthPx: Int, heightPx: Int, pixels: [UInt8], isR8: Bool) -> AtlasSlot? {
        let activeIdx = isR8 ? monoShelf.pageIndex : rgbaShelf.pageIndex
        if activeIdx < 0 || activeIdx >= pages.count {
            if pages.count >= softMaxPages { pendingRecycle = true }
            if pages.count >= hardMaxPages { return nil }
            appendNewPage(isR8: isR8)
        }
        var shelf = isR8 ? monoShelf : rgbaShelf
        guard shelf.pageIndex >= 0 && shelf.pageIndex < pages.count else { return nil }
        var curSize = pages[shelf.pageIndex].width
        if shelf.cursorX + widthPx + padding > curSize {
            shelf.cursorX = padding
            shelf.cursorY += shelf.rowHeight + padding
            shelf.rowHeight = 0
        }
        if shelf.cursorY + heightPx + padding > curSize || (widthPx + padding * 2 > curSize) {
            if pages.count >= softMaxPages {
                pendingRecycle = true
            }
            if pages.count >= hardMaxPages {
                return nil
            }
            appendNewPage(isR8: isR8)
            shelf = isR8 ? monoShelf : rgbaShelf
            guard shelf.pageIndex >= 0 && shelf.pageIndex < pages.count else { return nil }
            curSize = pages[shelf.pageIndex].width
            guard widthPx + padding * 2 <= curSize && heightPx + padding * 2 <= curSize else { return nil }
        }
        let page = pages[shelf.pageIndex]
        if isR8 { monoShelf = shelf } else { rgbaShelf = shelf }
        ensureRowsCleared(page: page, isR8: isR8, upToY: shelf.cursorY + heightPx + padding)
        let bpp = isR8 ? 1 : 4
        page.replace(
            region: MTLRegionMake2D(shelf.cursorX, shelf.cursorY, widthPx, heightPx),
            mipmapLevel: 0,
            withBytes: pixels,
            bytesPerRow: widthPx * bpp
        )
        uploadCount += 1
        let inv = 1.0 / Float(page.width)
        let slot = AtlasSlot(
            pageIndex: shelf.pageIndex,
            u0: Float(shelf.cursorX) * inv,
            v0: Float(shelf.cursorY) * inv,
            u1: Float(shelf.cursorX + widthPx) * inv,
            v1: Float(shelf.cursorY + heightPx) * inv
        )
        shelf.cursorX += widthPx + padding
        shelf.rowHeight = max(shelf.rowHeight, heightPx)
        if isR8 {
            monoShelf.cursorX = shelf.cursorX
            monoShelf.cursorY = shelf.cursorY
            monoShelf.rowHeight = shelf.rowHeight
        } else {
            rgbaShelf.cursorX = shelf.cursorX
            rgbaShelf.cursorY = shelf.cursorY
            rgbaShelf.rowHeight = shelf.rowHeight
        }
        return slot
    }
}
