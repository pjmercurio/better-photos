import SwiftUI
import UIKit

/// The app's type: Avenir Next for text, and Avenir Next Condensed on the collection tile labels.
/// These mirror the system text styles (and grow with Dynamic Type), picking the face closest to
/// the weight asked for.
extension Font {
    static func avenir(_ style: TextStyle, weight: Weight = .regular) -> Font {
        .custom(Avenir.face(for: weight), size: Avenir.size(for: style), relativeTo: style)
    }

    static func avenir(size: CGFloat, weight: Weight = .regular) -> Font {
        .custom(Avenir.face(for: weight), fixedSize: size)
    }

    static func avenirCondensed(_ style: TextStyle, weight: Weight = .regular) -> Font {
        .custom(Avenir.face(for: weight, condensed: true), size: Avenir.size(for: style), relativeTo: style)
    }

    static func avenirCondensed(size: CGFloat, weight: Weight = .regular) -> Font {
        .custom(Avenir.face(for: weight, condensed: true), fixedSize: size)
    }
}

enum Avenir {
    static func face(for weight: Font.Weight, condensed: Bool = false) -> String {
        let family = condensed ? "AvenirNextCondensed" : "AvenirNext"
        let face = switch weight {
        case .ultraLight, .thin, .light: "UltraLight"
        case .medium: "Medium"
        case .semibold: "DemiBold"
        case .bold: "Bold"
        case .heavy, .black: "Heavy"
        default: "Regular"
        }
        return "\(family)-\(face)"
    }

    /// The system's default point size for each text style.
    static func size(for style: Font.TextStyle) -> CGFloat {
        switch style {
        case .largeTitle: 34
        case .title: 28
        case .title2: 22
        case .title3: 20
        case .headline, .body: 17
        case .callout: 16
        case .subheadline: 15
        case .footnote: 13
        case .caption: 12
        case .caption2: 11
        default: 17
        }
    }

    /// Navigation bar titles are drawn by UIKit, so they're set up separately.
    @MainActor static func styleNavigationBars() {
        let appearance = UINavigationBar.appearance()
        if let title = UIFont(name: "AvenirNext-DemiBold", size: 17) {
            appearance.titleTextAttributes = [.font: title]
        }
        if let large = UIFont(name: "AvenirNext-Bold", size: 34) {
            appearance.largeTitleTextAttributes = [.font: large]
        }
    }
}
