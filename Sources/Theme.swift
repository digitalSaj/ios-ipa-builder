import SwiftUI

enum Theme {
    /// Player chrome is deliberately see-through: you are watching the video,
    /// not the controls.
    static let glassOpacity: Double = 0.55

    static let accent = Color(red: 0.25, green: 0.56, blue: 1.0)
    static let accentAlt = Color(red: 0.55, green: 0.35, blue: 1.0)

    static var accentGradient: LinearGradient {
        LinearGradient(colors: [accent, accentAlt],
                       startPoint: .topLeading, endPoint: .bottomTrailing)
    }

    /// Subtle tinted wash behind content; adapts to light and dark automatically
    /// because the tints sit on top of the system grouped background.
    static var background: some View {
        ZStack {
            Color(.systemGroupedBackground)
            LinearGradient(colors: [accent.opacity(0.14), .clear, accentAlt.opacity(0.12)],
                           startPoint: .topLeading, endPoint: .bottomTrailing)
        }
        .ignoresSafeArea()
    }

    static func tint(for kind: FileKind) -> Color {
        switch kind {
        case .folder:   return accent
        case .video:    return Color(red: 1.0, green: 0.35, blue: 0.45)
        case .audio:    return Color(red: 0.95, green: 0.6, blue: 0.2)
        case .image:    return Color(red: 0.2, green: 0.8, blue: 0.55)
        case .document: return Color(red: 0.4, green: 0.7, blue: 0.95)
        case .archive:  return Color(red: 0.7, green: 0.6, blue: 0.5)
        case .other:    return .secondary
        }
    }
}

/// Rounded icon badge used in every row — the main visual motif.
struct IconBadge: View {
    let symbol: String
    let tint: Color
    var size: CGFloat = 38

    var body: some View {
        RoundedRectangle(cornerRadius: size * 0.28, style: .continuous)
            .fill(tint.opacity(0.16))
            .frame(width: size, height: size)
            .overlay(
                Image(systemName: symbol)
                    .font(.system(size: size * 0.44, weight: .semibold))
                    .foregroundStyle(tint)
            )
    }
}

struct CardStyle: ViewModifier {
    func body(content: Content) -> some View {
        content
            .padding(14)
            .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .strokeBorder(Color.primary.opacity(0.06), lineWidth: 1)
            )
    }
}

extension View {
    func card() -> some View { modifier(CardStyle()) }
}

/// Liquid Glass where the OS provides it, a material approximation elsewhere.
///
/// `.glassEffect` needs the iOS 26 SDK to compile and iOS 26 to run, so the
/// availability check keeps the app working on the 16.0 deployment target.
///
/// The glass sits on a background layer rather than wrapping the content, so its
/// opacity can be dialled down without fading the icons and text on top of it.
struct GlassBackground<S: Shape>: ViewModifier {
    let shape: S
    var opacity: Double = Theme.glassOpacity

    func body(content: Content) -> some View {
        content.background { glassLayer.opacity(opacity) }
    }

    @ViewBuilder
    private var glassLayer: some View {
        if #available(iOS 26.0, *) {
            Color.clear.glassEffect(.regular, in: shape)
        } else {
            shape
                .fill(.ultraThinMaterial)
                .overlay(shape.stroke(.white.opacity(0.18), lineWidth: 0.5))
        }
    }
}

extension View {
    func glassPanel<S: Shape>(_ shape: S, opacity: Double = Theme.glassOpacity) -> some View {
        modifier(GlassBackground(shape: shape, opacity: opacity))
    }

    func glassCircle(opacity: Double = Theme.glassOpacity) -> some View {
        modifier(GlassBackground(shape: Circle(), opacity: opacity))
    }
}
