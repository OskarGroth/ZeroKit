#if os(macOS)
import Foundation
import ZeroKitCore

public extension AXRole {
    /// Canonical exported macOS/VoiceOver accessibility role name (`NSAccessibility.Role.rawValue`).
    var axRoleName: String {
        switch self {
        case .button: return "AXButton"
        case .toggle, .toggleChip: return "AXCheckBox"
        case .tab, .radioButton, .pageDot: return "AXRadioButton"
        case .disclosure: return "AXDisclosureTriangle"
        case .carousel: return "AXIncrementor"
        case .slider: return "AXSlider"
        case .popUpButton: return "AXPopUpButton"
        case .menu: return "AXMenu"
        case .menuItem: return "AXMenuItem"
        case .progressIndicator: return "AXProgressIndicator"
        case .link: return "AXLink"
        case .image: return "AXImage"
        case .table: return "AXTable"
        case .cell: return "AXCell"
        case .textField, .searchField: return "AXTextField"
        case .textArea: return "AXTextArea"
        case .card, .group: return "AXGroup"
        case .scrollArea: return "AXScrollArea"
        case .list: return "AXList"
        case .row: return "AXRow"
        case .heading: return "AXHeading"
        case .staticText: return "AXStaticText"
        }
    }
}
#endif
