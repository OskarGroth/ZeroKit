import CoreGraphics
import CoreText
import Foundation
import simd

/// Apple system font design families resolved natively via CoreText (zero AppKit / UIKit imports).
/// Compatibility aliases for typography and attributed text types.
public typealias ZeroKitFontDesign = FontDesign
public typealias ZeroKitFontDescriptor = FontDescriptor
public typealias ZeroKitFontRegistry = FontRegistry
public typealias ZeroKitSymbolRenderingMode = CanvasSymbolRenderingMode
public typealias ZeroKitTextSpan = TextSpan
public typealias ZeroKitAttributedText = AttributedText
public typealias ZeroKitAttributedLinkRect = AttributedLinkRect
public typealias ZeroKitAttributedLayout = AttributedLayout

public enum FontDesign: Int, Hashable, Sendable, CaseIterable {
    case `default` = 0      // SF Pro
    case monospaced = 1     // SF Mono
    case serif = 2          // New York
    case rounded = 3        // SF Pro Rounded
}

/// First-class font descriptor supporting Apple system designs (SF Pro, real SF Mono, real New York,
/// SF Pro Rounded), custom bundled `.ttf`/`.otf` font families, variable-font axes, italic/oblique,
/// and OpenType typographic features (`tnum` tabular figures, ligatures).
public struct FontDescriptor: Hashable, Sendable {
    public var familyName: String?
    public var design: ZeroKitFontDesign
    public var weight: CGFloat
    public var italic: Bool
    public var tabularDigits: Bool
    public var enableLigatures: Bool
    /// Optional OpenType variable-font axis overrides keyed by 4-char tag (e.g. `0x77676874` = `'wght'`).
    public var variationAxes: [UInt32: Float]

    public init(
        familyName: String? = nil,
        design: ZeroKitFontDesign = .default,
        weight: CGFloat = 0.0,
        italic: Bool = false,
        tabularDigits: Bool = false,
        enableLigatures: Bool = true,
        variationAxes: [UInt32: Float] = [:]
    ) {
        self.familyName = familyName
        self.design = design
        self.weight = weight.isFinite ? max(-1.0, min(1.0, weight)) : 0.0
        self.italic = italic
        self.tabularDigits = tabularDigits
        self.enableLigatures = enableLigatures
        self.variationAxes = variationAxes
    }

    public init(role: FontRole, tabularDigits: Bool = false) {
        switch role {
        case .mono:
            self.init(design: .monospaced, weight: 0.0, tabularDigits: tabularDigits)
        case .monoMedium:
            self.init(design: .monospaced, weight: 0.23, tabularDigits: tabularDigits)
        case .serifRegular:
            self.init(design: .serif, weight: 0.0, tabularDigits: tabularDigits)
        case .serifMedium:
            self.init(design: .serif, weight: 0.23, tabularDigits: tabularDigits)
        case .serifSemibold:
            self.init(design: .serif, weight: 0.30, tabularDigits: tabularDigits)
        case .serifBold:
            self.init(design: .serif, weight: 0.40, tabularDigits: tabularDigits)
        case .italic:
            self.init(design: .default, weight: 0.0, italic: true, tabularDigits: tabularDigits)
        default:
            self.init(design: .default, weight: role.weight, tabularDigits: tabularDigits)
        }
    }

    public static func system(
        weight: CGFloat = 0.0,
        design: ZeroKitFontDesign = .default,
        italic: Bool = false,
        tabularDigits: Bool = false
    ) -> ZeroKitFontDescriptor {
        ZeroKitFontDescriptor(
            familyName: nil,
            design: design,
            weight: weight,
            italic: italic,
            tabularDigits: tabularDigits
        )
    }

    public static func custom(
        family: String,
        weight: CGFloat = 0.0,
        italic: Bool = false,
        tabularDigits: Bool = false,
        variationAxes: [UInt32: Float] = [:]
    ) -> ZeroKitFontDescriptor {
        ZeroKitFontDescriptor(
            familyName: family,
            design: .default,
            weight: weight,
            italic: italic,
            tabularDigits: tabularDigits,
            variationAxes: variationAxes
        )
    }

    /// Four-character OpenType variation axis tag helper (e.g. `ZeroKitFontDescriptor.axisTag("wght")`).
    public static func axisTag(_ fourCC: String) -> UInt32 {
        let bytes = Array(fourCC.utf8.prefix(4))
        guard bytes.count == 4 else { return 0 }
        return (UInt32(bytes[0]) << 24) | (UInt32(bytes[1]) << 16) | (UInt32(bytes[2]) << 8) | UInt32(bytes[3])
    }

    /// Resolves a pure CoreText `CTFont` honoring custom family names, real Apple system designs
    /// (SF Pro, SF Mono, New York, SF Pro Rounded), weights, italics, tabular digits, and variable axes.
    public func makeCTFont(sizePt: CGFloat) -> CTFont {
        let clampedSize = max(6.0, min(512.0, sizePt.isFinite ? sizePt : 13.0))
        var font: CTFont

        if let customFamily = familyName, !customFamily.isEmpty {
            var traits: [CFString: Any] = [kCTFontWeightTrait: weight]
            if italic {
                traits[kCTFontSymbolicTrait] = CTFontSymbolicTraits.traitItalic.rawValue
            }
            let attrs: [CFString: Any] = [
                kCTFontFamilyNameAttribute: customFamily as CFString,
                kCTFontTraitsAttribute: traits as CFDictionary
            ]
            let desc = CTFontDescriptorCreateWithAttributes(attrs as CFDictionary)
            let candidate = CTFontCreateWithFontDescriptor(desc, clampedSize, nil)
            if (CTFontCopyFamilyName(candidate) as String).localizedCaseInsensitiveContains(customFamily) {
                font = candidate
            } else {
                // Allow passing an exact PostScript name (e.g. "JetBrainsMono-Medium")
                font = CTFontCreateWithName(customFamily as CFString, clampedSize, nil)
            }
        } else {
            if let platformFont = ZeroKitFontRegistry.resolvePlatformSystemFont(design: design, weight: weight, sizePt: clampedSize) {
                font = platformFont
            } else {
                let base = CTFontCreateUIFontForLanguage(.system, clampedSize, nil)
                    ?? CTFontCreateWithName("HelveticaNeue" as CFString, clampedSize, nil)
                var baseDesc = CTFontCopyFontDescriptor(base)
                // Apply official Apple system design (SF Mono, New York, SF Pro Rounded) via CoreText UI design attribute
                let designKey = "NSCTFontUIUsageAttribute" as CFString
                let designValue: CFString?
                switch design {
                case .default:
                    designValue = nil
                case .monospaced:
                    designValue = "CTFontMonospacedUsage" as CFString
                case .serif:
                    designValue = "CTFontSerifUsage" as CFString
                case .rounded:
                    designValue = "CTFontRoundedUsage" as CFString
                }
                if let dv = designValue {
                    let designed = CTFontDescriptorCreateCopyWithAttributes(baseDesc, [
                        designKey: dv,
                        kCTFontTraitsAttribute: [kCTFontWeightTrait: weight] as CFDictionary
                    ] as CFDictionary)
                    let candidate = CTFontCreateWithFontDescriptor(designed, clampedSize, nil)
                    let fam = CTFontCopyFamilyName(candidate) as String
                    let matchedDesign: Bool = {
                        switch design {
                        case .monospaced:
                            return CTFontGetSymbolicTraits(candidate).contains(.traitMonoSpace)
                                || fam.localizedCaseInsensitiveContains("Mono")
                        case .serif:
                            return fam.localizedCaseInsensitiveContains("New York")
                                || fam.localizedCaseInsensitiveContains("Serif")
                        case .rounded:
                            return fam.localizedCaseInsensitiveContains("Rounded")
                        case .default:
                            return true
                        }
                    }()
                    if matchedDesign {
                        font = candidate
                    } else {
                        font = Self.fallbackSystemDesignFont(design: design, weight: weight, sizePt: clampedSize)
                    }
                } else {
                    let weightedDesc = CTFontDescriptorCreateWithAttributes([
                        kCTFontFamilyNameAttribute: CTFontCopyFamilyName(base),
                        kCTFontTraitsAttribute: [kCTFontWeightTrait: weight] as CFDictionary
                    ] as CFDictionary)
                    baseDesc = weightedDesc
                    font = CTFontCreateWithFontDescriptor(baseDesc, clampedSize, nil)
                }
            }
        }

        if italic && !CTFontGetSymbolicTraits(font).contains(.traitItalic) {
            if let it = CTFontCreateCopyWithSymbolicTraits(font, clampedSize, nil, .traitItalic, .traitItalic) {
                font = it
            }
        }

        // Apply OpenType feature settings (tabular digits / ligatures) & variable-font axes
        var extraAttrs: [CFString: Any] = [:]
        var features: [[CFString: Any]] = []
        if tabularDigits {
            features.append([
                kCTFontFeatureTypeIdentifierKey: kNumberSpacingType,
                kCTFontFeatureSelectorIdentifierKey: kMonospacedNumbersSelector
            ])
        }
        if !enableLigatures {
            features.append([
                kCTFontFeatureTypeIdentifierKey: kLigaturesType,
                kCTFontFeatureSelectorIdentifierKey: kCommonLigaturesOffSelector
            ])
        }
        if !features.isEmpty {
            extraAttrs[kCTFontFeatureSettingsAttribute] = features as CFArray
        }
        if !variationAxes.isEmpty {
            var varDict: [NSNumber: NSNumber] = [:]
            for (tag, val) in variationAxes where val.isFinite {
                varDict[NSNumber(value: tag)] = NSNumber(value: Double(val))
            }
            if !varDict.isEmpty {
                extraAttrs[kCTFontVariationAttribute] = varDict as CFDictionary
            }
        }
        if !extraAttrs.isEmpty {
            let desc = CTFontDescriptorCreateCopyWithAttributes(CTFontCopyFontDescriptor(font), extraAttrs as CFDictionary)
            font = CTFontCreateWithFontDescriptor(desc, clampedSize, nil)
        }
        return font
    }

    private static func fallbackSystemDesignFont(design: ZeroKitFontDesign, weight: CGFloat, sizePt: CGFloat) -> CTFont {
        switch design {
        case .monospaced:
            // Try genuine SF Mono first, then Menlo
            let sfMonoName = weight >= 0.35 ? "SFMono-Bold" : (weight >= 0.25 ? "SFMono-Semibold" : (weight >= 0.15 ? "SFMono-Medium" : "SFMono-Regular"))
            let sfMono = CTFontCreateWithName(sfMonoName as CFString, sizePt, nil)
            if (CTFontCopyPostScriptName(sfMono) as String).localizedCaseInsensitiveContains("SFMono") {
                return sfMono
            }
            let menloName = weight >= 0.15 ? "Menlo-Bold" : "Menlo-Regular"
            return CTFontCreateWithName(menloName as CFString, sizePt, nil)
        case .serif:
            // Try genuine Apple New York first, then Charter, then Georgia
            let nyName = weight >= 0.35 ? "NewYork-Bold" : (weight >= 0.25 ? "NewYork-Semibold" : (weight >= 0.15 ? "NewYork-Medium" : "NewYork-Regular"))
            let ny = CTFontCreateWithName(nyName as CFString, sizePt, nil)
            if (CTFontCopyFamilyName(ny) as String).localizedCaseInsensitiveContains("New York") {
                return ny
            }
            let charterName = weight >= 0.25 ? "Charter-Bold" : "Charter-Roman"
            let charter = CTFontCreateWithName(charterName as CFString, sizePt, nil)
            if (CTFontCopyFamilyName(charter) as String).localizedCaseInsensitiveContains("Charter") {
                return charter
            }
            return CTFontCreateWithName((weight >= 0.25 ? "Georgia-Bold" : "Georgia") as CFString, sizePt, nil)
        case .rounded:
            let sfRoundName = weight >= 0.35 ? "SFProRounded-Bold" : (weight >= 0.25 ? "SFProRounded-Semibold" : (weight >= 0.15 ? "SFProRounded-Medium" : "SFProRounded-Regular"))
            let sfRound = CTFontCreateWithName(sfRoundName as CFString, sizePt, nil)
            if (CTFontCopyPostScriptName(sfRound) as String).localizedCaseInsensitiveContains("Rounded") {
                return sfRound
            }
            return CTFontCreateUIFontForLanguage(.system, sizePt, nil) ?? CTFontCreateWithName("HelveticaNeue" as CFString, sizePt, nil)
        case .default:
            return CTFontCreateUIFontForLanguage(.system, sizePt, nil) ?? CTFontCreateWithName("HelveticaNeue" as CFString, sizePt, nil)
        }
    }
}

/// Process-scoped custom `.ttf` / `.otf` font registration powered purely by CoreText (`CTFontManager`).
public enum FontRegistry {
    public enum FontError: Error, CustomStringConvertible {
        case invalidFontData
        case registrationFailed(String)

        public var description: String {
            switch self {
            case .invalidFontData: return "Unable to decode font descriptors from data."
            case .registrationFailed(let msg): return "CoreText font registration failed: \(msg)"
            }
        }
    }

    /// Platform-injected system font design resolver (installed by `ZeroKitMac` via `NSFontDescriptor.withDesign`
    /// and `ZeroKitIOS` via `UIFontDescriptor.withDesign`) so `ZeroKitCore` resolves real SF Mono, New York,
    /// and SF Pro Rounded while staying 100% AppKit/UIKit-free.
    public typealias PlatformSystemFontResolver = @Sendable (_ design: ZeroKitFontDesign, _ weight: CGFloat, _ sizePt: CGFloat) -> CTFont?

    private static let lock = NSLock()
    private nonisolated(unsafe) static var registeredFamilies: Set<String> = []
    private nonisolated(unsafe) static var _registrationGeneration: UInt64 = 0
    private nonisolated(unsafe) static var _platformSystemFontResolver: PlatformSystemFontResolver?

    /// Monotonic generation counter incremented on every custom font registration or platform font resolver install.
    public static var registrationGeneration: UInt64 {
        lock.lock()
        let g = _registrationGeneration
        lock.unlock()
        return g
    }

    /// Installs the platform system-font design resolver (idempotently unless `force: true`).
    public static func installPlatformSystemFontResolver(
        _ resolver: @escaping PlatformSystemFontResolver,
        force: Bool = false
    ) {
        lock.lock()
        if force || _platformSystemFontResolver == nil {
            _platformSystemFontResolver = resolver
            _registrationGeneration &+= 1
        }
        lock.unlock()
    }

    internal static func resolvePlatformSystemFont(design: ZeroKitFontDesign, weight: CGFloat, sizePt: CGFloat) -> CTFont? {
        lock.lock()
        let r = _platformSystemFontResolver
        lock.unlock()
        return r?(design, weight, sizePt)
    }

    /// Registers a `.ttf` / `.otf` / `.ttc` font file at `url` for the current process.
    /// Returns the discovered font family name(s).
    @discardableResult
    public static func registerFont(at url: URL) throws -> [String] {
        var cfErr: Unmanaged<CFError>?
        let ok = CTFontManagerRegisterFontsForURL(url as CFURL, .process, &cfErr)
        if !ok, let err = cfErr?.takeRetainedValue() {
            let code = CFErrorGetCode(err)
            // kCTFontManagerErrorAlreadyRegistered == 105 -> treat idempotently as success
            if code != 105 {
                throw FontError.registrationFailed(CFErrorCopyDescription(err) as String? ?? "code \(code)")
            }
        }
        var families: [String] = []
        if let descs = CTFontManagerCreateFontDescriptorsFromURL(url as CFURL) as? [CTFontDescriptor] {
            for d in descs {
                if let fam = CTFontDescriptorCopyAttribute(d, kCTFontFamilyNameAttribute) as? String {
                    families.append(fam)
                }
            }
        }
        let unique = Array(Set(families)).sorted()
        lock.lock()
        for f in unique { registeredFamilies.insert(f) }
        _registrationGeneration &+= 1
        lock.unlock()
        return unique
    }

    /// Registers an in-memory `.ttf` / `.otf` font payload for the current process.
    @discardableResult
    public static func registerFont(data: Data) throws -> [String] {
        guard let descs = CTFontManagerCreateFontDescriptorsFromData(data as CFData) as? [CTFontDescriptor],
              !descs.isEmpty else {
            throw FontError.invalidFontData
        }
        var families: [String] = []
        for d in descs {
            if let fam = CTFontDescriptorCopyAttribute(d, kCTFontFamilyNameAttribute) as? String {
                families.append(fam)
            }
        }
        guard let provider = CGDataProvider(data: data as CFData),
              let cgFont = CGFont(provider) else {
            throw FontError.invalidFontData
        }
        var cfErr: Unmanaged<CFError>?
        let ok = CTFontManagerRegisterGraphicsFont(cgFont, &cfErr)
        if !ok, let err = cfErr?.takeRetainedValue() {
            let code = CFErrorGetCode(err)
            if code != 105 {
                throw FontError.registrationFailed(CFErrorCopyDescription(err) as String? ?? "code \(code)")
            }
        }
        let unique = Array(Set(families)).sorted()
        lock.lock()
        for f in unique { registeredFamilies.insert(f) }
        _registrationGeneration &+= 1
        lock.unlock()
        return unique
    }

    public static func registeredFamilyNames() -> [String] {
        lock.lock()
        defer { lock.unlock() }
        return registeredFamilies.sorted()
    }
}

/// Multi-tone SF Symbol rendering modes supported natively by `ZeroKitMac` & `ZeroKitIOS`.
public enum CanvasSymbolRenderingMode: Hashable, Sendable {
    case monochrome
    case hierarchical(SIMD4<Float>)
    case palette([SIMD4<Float>])
    case multicolor

    public var isColorSurface: Bool {
        switch self {
        case .monochrome: return false
        case .hierarchical, .palette, .multicolor: return true
        }
    }
}

/// Extended platform SF Symbol rasterizer supporting `.monochrome`, `.hierarchical`, `.palette`, and `.multicolor`.
public typealias StyledSymbolRasterizer = @Sendable (
    _ name: String,
    _ pointSize: CGFloat,
    _ role: FontRole,
    _ scale: CGFloat,
    _ mode: ZeroKitSymbolRenderingMode
) -> CGImage?

// MARK: - Rich Attributed Text (Mixed Fonts, Colors, Underlines, Inline Pills & Links)

/// A styled text run inside a `ZeroKitAttributedText` paragraph.
public struct TextSpan: Sendable, Equatable {
    public var text: String
    public var font: ZeroKitFontDescriptor
    public var sizePt: CGFloat
    public var color: SIMD4<Float>
    public var backgroundColor: SIMD4<Float>?
    public var backgroundCornerRadiusPt: Float
    public var underline: Bool
    public var strikethrough: Bool
    public var trackingPt: Float
    public var linkID: String?

    public init(
        _ text: String,
        font: ZeroKitFontDescriptor = .system(),
        sizePt: CGFloat = 14,
        color: SIMD4<Float> = SIMD4(1, 1, 1, 1),
        backgroundColor: SIMD4<Float>? = nil,
        backgroundCornerRadiusPt: Float = 4,
        underline: Bool = false,
        strikethrough: Bool = false,
        trackingPt: Float = 0,
        linkID: String? = nil
    ) {
        self.text = text
        self.font = font
        self.sizePt = sizePt
        self.color = color
        self.backgroundColor = backgroundColor
        self.backgroundCornerRadiusPt = backgroundCornerRadiusPt
        self.underline = underline
        self.strikethrough = strikethrough
        self.trackingPt = trackingPt
        self.linkID = linkID
    }

    public init(
        _ text: String,
        role: FontRole,
        sizePt: CGFloat = 14,
        color: SIMD4<Float> = SIMD4(1, 1, 1, 1),
        backgroundColor: SIMD4<Float>? = nil,
        underline: Bool = false,
        strikethrough: Bool = false,
        linkID: String? = nil
    ) {
        self.init(
            text,
            font: ZeroKitFontDescriptor(role: role),
            sizePt: sizePt,
            color: color,
            backgroundColor: backgroundColor,
            underline: underline,
            strikethrough: strikethrough,
            linkID: linkID
        )
    }
}

/// Platform-pure multi-style rich-text document modeled as ordered `ZeroKitTextSpan` runs.
public struct AttributedText: Sendable, Equatable {
    public var spans: [ZeroKitTextSpan]

    public init(_ spans: [ZeroKitTextSpan] = []) {
        self.spans = spans
    }

    public mutating func append(_ span: ZeroKitTextSpan) {
        spans.append(span)
    }

    public var plainString: String {
        spans.map(\.text).joined()
    }

    public var isEmpty: Bool {
        spans.allSatisfy { $0.text.isEmpty }
    }
}

/// A positioned hit-testable link box or inline decoration produced by `ZeroKitAttributedLayout`.
public struct AttributedLinkRect: Sendable, Equatable {
    public let linkID: String
    public let text: String
    public let rectPt: CGRect
    public let utf16Range: Range<Int>

    public init(linkID: String, text: String = "", rectPt: CGRect, utf16Range: Range<Int>) {
        self.linkID = linkID
        self.text = text
        self.rectPt = rectPt
        self.utf16Range = utf16Range
    }
}

/// Pre-laid-out CoreText multi-style paragraph ready for zero-allocation GPU emission and link hit-testing.
public struct AttributedLayout: Sendable {
    public struct RunDraw: Sendable {
        public let glyphs: [PositionedGlyph]
        public let color: SIMD4<Float>
        public let sizePt: CGFloat
        public let backgroundColor: SIMD4<Float>?
        public let backgroundCornerRadiusPt: Float
        public let underline: Bool
        public let strikethrough: Bool
        public let linkID: String?
        public let rectPt: CGRect
        public let baselineYPt: Float
        public let utf16Range: Range<Int>
    }

    public struct Line: Sendable {
        public let baselineYPt: Float
        public let topYPt: Float
        public let heightPt: Float
        public let widthPt: Float
        public let utf16Range: Range<Int>
        public let runs: [RunDraw]
    }

    public let lines: [Line]
    public let links: [ZeroKitAttributedLinkRect]
    public let totalWidthPt: Float
    public let totalHeightPt: Float

    /// Returns the `linkID` at `localPointPt` (relative to the layout's top-left origin), if any.
    public func hitTestLink(at localPointPt: CGPoint) -> String? {
        for link in links where link.rectPt.contains(localPointPt) {
            return link.linkID
        }
        return nil
    }
}
