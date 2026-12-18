import SwiftUI
import AVFoundation

/// How video is scaled into the screen. Persisted, so the choice survives
/// relaunches and applies to the next file you open.
enum VideoScaleMode: String, CaseIterable, Identifiable {
    /// Crop to fill the screen, aspect preserved. Default — on a 19.5:9 phone
    /// this removes the letterbox bars most content otherwise shows.
    case fill
    /// Whole frame visible, aspect preserved, bars where it doesn't match.
    case fit

    static let storageKey = "videoScaleMode"
    var id: String { rawValue }

    var label: String {
        switch self {
        case .fill: return "Fill"
        case .fit:  return "Fit"
        }
    }

    var detail: String {
        switch self {
        case .fill: return "Crop edges to fill the screen"
        case .fit:  return "Show the whole frame"
        }
    }

    var symbol: String {
        switch self {
        case .fill: return "crop"
        case .fit:  return "rectangle.arrowtriangle.2.inward"
        }
    }

    var videoGravity: AVLayerVideoGravity {
        switch self {
        case .fill: return .resizeAspectFill
        case .fit:  return .resizeAspect
        }
    }
}


extension VideoScaleMode {
    /// Flipped by the on-screen toggle.
    var toggled: VideoScaleMode { self == .fill ? .fit : .fill }
}
