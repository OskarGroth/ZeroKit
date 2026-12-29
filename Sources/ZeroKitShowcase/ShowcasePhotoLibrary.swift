import AppKit
import CoreGraphics
import Foundation
import Metal
import MetalKit
@_spi(ZeroKitGPU) import ZeroKitCore
import ZeroKitUI

/// Shared curated photography library loaded from `Bundle.module` (or `.app` bundle `Resources/Photos`).
/// Both **ZeroKit Metal** (`MTLTexture` with mipmaps) AND **SwiftUI** (`NSImage`) consume the exact same
/// underlying images so side-by-side comparisons (`Resize`, `Lists`, `Glass`) operate on 100% identical media!
@MainActor
public final class ShowcasePhotoLibrary {
    public struct PhotoAsset {
        public let id: String
        public let filename: String
        public let title: String
        public let location: String
        public let photographer: String
        public let naturalAspect: Float // width / height
        public let nsImage: NSImage
        public let cgImage: CGImage
    }

    public static let shared = ShowcasePhotoLibrary()

    public private(set) var assets: [PhotoAsset] = []
    private var textureCache: [String: MTLTexture] = [:]
    private weak var cachedDevice: MTLDevice?

    private static let catalog: [(file: String, title: String, location: String, photographer: String, fallbackAspect: Float)] = [
        ("01_tokyo_rain.jpg", "Yanaka Rain", "Tokyo, Japan", "Haruto Sato", 1.77),
        ("02_alpine_dusk.jpg", "Reinefjord Twilight", "Lofoten, Norway", "Maja Lindqvist", 1.33),
        ("03_ocean_aerial.jpg", "Black Sand Surf", "Vik, Iceland", "Soren Halvorsen", 1.77),
        ("04_botanical_macro.jpg", "Greenhouse Dew", "Gothenburg, Sweden", "Klara Holm", 1.33),
        ("05_desert_dunes.jpg", "Sossusvlei Ridge", "Namib, Namibia", "Amara Osei", 1.77),
        ("06_northern_lights.jpg", "Abisko Aurora", "Lapland, Sweden", "Erik Solberg", 0.75),
        ("07_color_prism.jpg", "Optical Caustics", "Copenhagen, Denmark", "Studio Koto", 1.77),
        ("08_glass_tower.jpg", "Harbor Glass", "Oslo, Norway", "Atelier Nord", 0.75),
        ("10_travertine_arch.jpg", "Travertine Courtyard", "Aarhus, Denmark", "Lina Berg", 0.75),
        ("11_copenhagen_harbor.jpg", "Nyhavn Dusk", "Copenhagen, Denmark", "Jonas Berg", 1.77),
        ("12_vinyl_turntable.jpg", "Braun Study", "Stockholm, Sweden", "Theo Martin", 1.33)
    ]

    private init() {
        loadFromBundle()
    }

    private func photosDirectoryURL() -> URL? {
        // 1. SwiftPM Bundle.module (development & swift run / swift test)
        if let url = Bundle.module.url(forResource: "Photos", withExtension: nil) {
            return url
        }
        // 2. Packaged .app bundle (`ZeroKitShowcase.app/Contents/Resources/Photos` or nested SPM bundle)
        if let res = Bundle.main.resourceURL {
            let direct = res.appendingPathComponent("Photos", isDirectory: true)
            if FileManager.default.fileExists(atPath: direct.path) { return direct }
            let nestedKit = res.appendingPathComponent("ZeroKit_ZeroKitShowcaseKit.bundle/Contents/Resources/Photos", isDirectory: true)
            if FileManager.default.fileExists(atPath: nestedKit.path) { return nestedKit }
            let flatNestedKit = res.appendingPathComponent("ZeroKit_ZeroKitShowcaseKit.bundle/Photos", isDirectory: true)
            if FileManager.default.fileExists(atPath: flatNestedKit.path) { return flatNestedKit }
        }
        // 3. Source-relative repo fallback when launched from .build/release/ZeroKitShowcase
        let devFallback = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .appendingPathComponent("Resources/Photos", isDirectory: true)
        if FileManager.default.fileExists(atPath: devFallback.path) {
            return devFallback
        }
        return nil
    }

    private func loadFromBundle() {
        guard let dir = photosDirectoryURL() else { return }
        var loaded: [PhotoAsset] = []
        for entry in Self.catalog {
            let url = dir.appendingPathComponent(entry.file)
            guard FileManager.default.fileExists(atPath: url.path),
                  let nsImg = NSImage(contentsOf: url),
                  let cgImg = nsImg.cgImage(forProposedRect: nil, context: nil, hints: nil) else {
                continue
            }
            let aspect = cgImg.height > 0 ? Float(cgImg.width) / Float(cgImg.height) : entry.fallbackAspect
            loaded.append(PhotoAsset(
                id: entry.file,
                filename: entry.file,
                title: entry.title,
                location: entry.location,
                photographer: entry.photographer,
                naturalAspect: aspect,
                nsImage: nsImg,
                cgImage: cgImg
            ))
        }
        assets = loaded
    }

    public func asset(at index: Int) -> PhotoAsset? {
        guard !assets.isEmpty else { return nil }
        return assets[((index % assets.count) + assets.count) % assets.count]
    }

    public func asset(named filename: String) -> PhotoAsset? {
        assets.first(where: { $0.filename == filename }) ?? assets.first
    }

    /// Color-manages non-P3 images into Display P3 once on upload so ZeroKit Metal matches
    /// SwiftUI `Image(nsImage:)` identically inside Display P3 drawables regardless of load path.
    private func displayP3Image(from cgImage: CGImage) -> CGImage {
        guard let p3 = CGColorSpace(name: CGColorSpace.displayP3),
              cgImage.colorSpace?.name != CGColorSpace.displayP3,
              let ctx = CGContext(
                data: nil,
                width: cgImage.width,
                height: cgImage.height,
                bitsPerComponent: 8,
                bytesPerRow: cgImage.width * 4,
                space: p3,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue
              ) else {
            return cgImage
        }
        ctx.interpolationQuality = .high
        ctx.draw(cgImage, in: CGRect(x: 0, y: 0, width: cgImage.width, height: cgImage.height))
        return ctx.makeImage() ?? cgImage
    }

    public func texture(for asset: PhotoAsset, device: MTLDevice?) -> MTLTexture? {
        guard let device else { return nil }
        if cachedDevice !== device {
            textureCache.removeAll()
            cachedDevice = device
        }
        if let existing = textureCache[asset.id] { return existing }

        let targetCG = displayP3Image(from: asset.cgImage)
        let loader = MTKTextureLoader(device: device)
        let options: [MTKTextureLoader.Option: Any] = [
            .SRGB: false,
            .generateMipmaps: true,
            .textureUsage: NSNumber(value: MTLTextureUsage.shaderRead.rawValue),
            .textureStorageMode: NSNumber(value: MTLStorageMode.private.rawValue)
        ]
        guard let tex = try? loader.newTexture(cgImage: targetCG, options: options) else { return nil }
        textureCache[asset.id] = tex
        return tex
    }

    public func texture(at index: Int, device: MTLDevice?) -> MTLTexture? {
        guard let a = asset(at: index) else { return nil }
        return texture(for: a, device: device)
    }

    public func texture(named filename: String, device: MTLDevice?) -> MTLTexture? {
        guard let a = asset(named: filename) else { return nil }
        return texture(for: a, device: device)
    }

    /// Loads and caches any bundled image in `Resources/Photos/` (such as Time Machine era wallpapers)
    /// without adding it to the curated Masonry Grid photo catalog.
    public func resourceTexture(named filename: String, device: MTLDevice?) -> MTLTexture? {
        guard let device else { return nil }
        if cachedDevice !== device {
            textureCache.removeAll()
            cachedDevice = device
        }
        if let existing = textureCache[filename] { return existing }
        guard let dir = photosDirectoryURL() else { return nil }
        let url = dir.appendingPathComponent(filename)
        guard FileManager.default.fileExists(atPath: url.path),
              let nsImg = NSImage(contentsOf: url),
              let cgImg = nsImg.cgImage(forProposedRect: nil, context: nil, hints: nil) else {
            return nil
        }
        let targetCG = displayP3Image(from: cgImg)
        let loader = MTKTextureLoader(device: device)
        let options: [MTKTextureLoader.Option: Any] = [
            .SRGB: false,
            .generateMipmaps: true,
            .textureUsage: NSNumber(value: MTLTextureUsage.shaderRead.rawValue),
            .textureStorageMode: NSNumber(value: MTLStorageMode.private.rawValue)
        ]
        guard let tex = try? loader.newTexture(cgImage: targetCG, options: options) else { return nil }
        textureCache[filename] = tex
        return tex
    }

    private func eraIconsDirectoryURL() -> URL? {
        if let url = Bundle.module.url(forResource: "EraIcons", withExtension: nil) {
            return url
        }
        if let res = Bundle.main.resourceURL {
            let direct = res.appendingPathComponent("EraIcons", isDirectory: true)
            if FileManager.default.fileExists(atPath: direct.path) { return direct }
            let nestedKit = res.appendingPathComponent("ZeroKit_ZeroKitShowcaseKit.bundle/Contents/Resources/EraIcons", isDirectory: true)
            if FileManager.default.fileExists(atPath: nestedKit.path) { return nestedKit }
            let flatNestedKit = res.appendingPathComponent("ZeroKit_ZeroKitShowcaseKit.bundle/EraIcons", isDirectory: true)
            if FileManager.default.fileExists(atPath: flatNestedKit.path) { return flatNestedKit }
        }
        let devFallback = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .appendingPathComponent("Resources/EraIcons", isDirectory: true)
        if FileManager.default.fileExists(atPath: devFallback.path) {
            return devFallback
        }
        return nil
    }

    /// Loads and caches a real archival `.icns`-derived transparent RGBA icon from `Resources/EraIcons/`
    /// with premultiplied RGBA8 upload + mipmaps so `addIconSprite` renders zero dark fringes at any scale.
    public func eraIconTexture(eraYear: String, appKey: String, device: MTLDevice?) -> MTLTexture? {
        guard let device else { return nil }
        if cachedDevice !== device {
            textureCache.removeAll()
            cachedDevice = device
        }
        let key = "eraicon_\(eraYear)_\(appKey)"
        if let existing = textureCache[key] { return existing }
        guard let dir = eraIconsDirectoryURL() else { return nil }
        let filename = "era_\(eraYear)_\(appKey).png"
        let url = dir.appendingPathComponent(filename)
        guard FileManager.default.fileExists(atPath: url.path),
              let nsImg = NSImage(contentsOf: url),
              let cgImg = nsImg.cgImage(forProposedRect: nil, context: nil, hints: nil) else {
            return nil
        }
        // Normalize into a clean premultiplied RGBA8 CGImage so the un-premultiply path in cardSurfaceFragment is 100% deterministic.
        let w = cgImg.width
        let h = cgImg.height
        guard w > 0, h > 0 else { return nil }
        let colorSpace = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        var pixels = [UInt8](repeating: 0, count: w * h * 4)
        let bitmapInfo = CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue
        guard let cgCtx = CGContext(data: &pixels, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4, space: colorSpace, bitmapInfo: bitmapInfo) else {
            return nil
        }
        cgCtx.interpolationQuality = .high
        cgCtx.draw(cgImg, in: CGRect(x: 0, y: 0, width: w, height: h))
        guard let normCG = cgCtx.makeImage() else { return nil }
        let loader = MTKTextureLoader(device: device)
        let options: [MTKTextureLoader.Option: Any] = [
            .SRGB: false,
            .generateMipmaps: true,
            .textureUsage: NSNumber(value: MTLTextureUsage.shaderRead.rawValue),
            .textureStorageMode: NSNumber(value: MTLStorageMode.private.rawValue)
        ]
        guard let tex = try? loader.newTexture(cgImage: normCG, options: options) else { return nil }
        textureCache[key] = tex
        return tex
    }
}
