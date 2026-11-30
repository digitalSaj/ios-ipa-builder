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
    /// Fill the screen exactly, distorting the picture.
    case stretch

    static let storageKey = "videoScaleMode"
    var id: String { rawValue }

    var label: String {
        switch self {
        case .fill:    return "Fill"
        case .fit:     return "Fit"
        case .stretch: return "Stretch"
        }
    }

    var detail: String {
        switch self {
        case .fill:    return "Crop edges to fill the screen"
        case .fit:     return "Show the whole frame"
        case .stretch: return "Distort to fill the screen"
        }
    }

    var symbol: String {
        switch self {
        case .fill:    return "rectangle.expand.vertical"
        case .fit:     return "rectangle.arrowtriangle.2.inward"
        case .stretch: return "arrow.up.left.and.arrow.down.right"
        }
    }

    var videoGravity: AVLayerVideoGravity {
        switch self {
        case .fill:    return .resizeAspectFill
        case .fit:     return .resizeAspect
        case .stretch: return .resize
        }
    }
}

/// Shared picker used by both players.
struct ScaleModeMenu: View {
    @Binding var mode: VideoScaleMode

    var body: some View {
        Menu {
            Picker("Scaling", selection: $mode) {
                ForEach(VideoScaleMode.allCases) { m in
                    Label("\(m.label) — \(m.detail)", systemImage: m.symbol).tag(m)
                }
            }
        } label: {
            Image(systemName: mode.symbol)
                .font(.title3)
                .symbolRenderingMode(.hierarchical)
                .foregroundStyle(.white)
                .padding(9)
                .background(.white.opacity(0.18), in: Circle())
        }
        .accessibilityLabel("Video scaling: \(mode.label)")
    }
}
