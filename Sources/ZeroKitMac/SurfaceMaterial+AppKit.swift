#if os(macOS)
import Foundation
import ZeroKitCore

public extension MaterialBlendMode {
    /// QuartzCore `CALayer.compositingFilter` name (`nil` for standard `.normal` source-over compositing).
    var caCompositingFilterName: String? {
        switch self {
        case .normal: return nil
        case .plusLighter: return "plusL"
        case .plusDarker: return "plusD"
        case .colorDodge: return "colorDodgeBlendMode"
        case .colorBurn: return "colorBurnBlendMode"
        case .softLight: return "softLightBlendMode"
        case .overlay: return "overlayBlendMode"
        case .multiply: return "multiplyBlendMode"
        case .screen: return "screenBlendMode"
        }
    }
}
#endif
