import SwiftUI
import UIKit

/// Which side of the screen the Dynamic Island is on with the phone on its side, or `nil` upright.
/// The safe area is the same on both sides in landscape, so this asks the window which way up it is.
@Observable
final class IslandSide {
    static let shared = IslandSide()

    private(set) var edge: HorizontalEdge?

    private init() {
        UIDevice.current.beginGeneratingDeviceOrientationNotifications()
        NotificationCenter.default.addObserver(
            forName: UIDevice.orientationDidChangeNotification, object: nil, queue: .main
        ) { [weak self] _ in
            // The interface turns a moment after the device does; turning straight from one side
            // to the other doesn't change the screen's size, so this is the only cue for it.
            Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(150))
                self?.update()
                try? await Task.sleep(for: .milliseconds(450))
                self?.update()
            }
        }
    }

    func update() {
        let scene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
        let new: HorizontalEdge? = switch scene?.effectiveGeometry.interfaceOrientation {
        // Turned anticlockwise: the top of the phone, and the island, is on the left.
        case .landscapeRight: .leading
        case .landscapeLeft: .trailing
        default: nil
        }
        if new != edge { edge = new }
    }
}
