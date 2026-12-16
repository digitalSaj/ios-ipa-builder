import SwiftUI
import UIKit

/// All player gestures, handled by UIKit recognisers rather than SwiftUI.
///
/// SwiftUI's `DragGesture` cannot say how many fingers are down, which is what
/// made volume fight pinch: the first finger of a pinch started a drag before
/// the second finger had landed. `UIPanGestureRecognizer.maximumNumberOfTouches`
/// settles it by definition instead of by heuristic.
///
/// Four defences, in order of how much they do:
///  1. The pan takes one touch only, so a two-finger pinch cannot start one.
///  2. A second touch rolls back whatever the pan already changed.
///  3. The pan must move mostly vertically before it engages at all.
///  4. Pan and pinch are mutually exclusive — never simultaneous.
struct PlayerGestures: UIViewRepresentable {
    /// Side is -1 for the left half, +1 for the right.
    var onTap: (Int) -> Void
    var onDoubleTap: (Int) -> Void
    /// Vertical travel since the drag engaged.
    var onDragChanged: (Int, CGFloat) -> Void
    var onDragEnded: () -> Void
    /// A second finger arrived: undo anything this drag did.
    var onDragCancelled: () -> Void
    var onPinch: (CGFloat) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIView(context: Context) -> GestureHostView {
        let view = GestureHostView()
        view.backgroundColor = .clear
        view.isMultipleTouchEnabled = true
        let coordinator = context.coordinator

        // Defence 2: the view counts raw touches, which is more dependable than
        // guessing whether UIKit will report .cancelled or .ended.
        view.onSecondTouch = { [weak coordinator] in coordinator?.abortDrag() }

        let double = UITapGestureRecognizer(target: coordinator,
                                            action: #selector(Coordinator.handleDoubleTap(_:)))
        double.numberOfTapsRequired = 2
        double.delegate = coordinator
        view.addGestureRecognizer(double)

        let single = UITapGestureRecognizer(target: coordinator,
                                            action: #selector(Coordinator.handleTap(_:)))
        single.numberOfTapsRequired = 1
        single.delegate = coordinator
        // Otherwise every double-tap also fires a single tap first.
        single.require(toFail: double)
        view.addGestureRecognizer(single)

        let pan = UIPanGestureRecognizer(target: coordinator,
                                         action: #selector(Coordinator.handlePan(_:)))
        pan.minimumNumberOfTouches = 1
        pan.maximumNumberOfTouches = 1          // defence 1
        pan.delegate = coordinator
        view.addGestureRecognizer(pan)

        let pinch = UIPinchGestureRecognizer(target: coordinator,
                                             action: #selector(Coordinator.handlePinch(_:)))
        pinch.delegate = coordinator
        view.addGestureRecognizer(pinch)

        // Touch delivery must continue so the view can count fingers.
        [double, single, pan, pinch].forEach {
            $0.cancelsTouchesInView = false
            $0.delaysTouchesBegan = false
        }

        coordinator.pan = pan
        return view
    }

    func updateUIView(_ uiView: GestureHostView, context: Context) {
        context.coordinator.parent = self
    }

    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        var parent: PlayerGestures
        weak var pan: UIPanGestureRecognizer?

        private var engaged = false
        private var side = 0
        /// Travel already covered when the drag engaged, subtracted so the
        /// value does not jump by the engage threshold.
        private var engageOffset: CGFloat = 0

        /// Minimum vertical travel before a drag counts as deliberate.
        private let engageThreshold: CGFloat = 12
        /// Defence 3: vertical must dominate horizontal by this much. A pinch
        /// spreads diagonally, so it rarely qualifies.
        private let verticalDominance: CGFloat = 1.5

        init(_ parent: PlayerGestures) { self.parent = parent }

        private func side(of recognizer: UIGestureRecognizer) -> Int {
            guard let view = recognizer.view, view.bounds.width > 0 else { return 1 }
            return recognizer.location(in: view).x < view.bounds.midX ? -1 : 1
        }

        /// Undoes an in-progress adjustment and stops this drag contributing.
        func abortDrag() {
            guard engaged else { return }
            engaged = false
            parent.onDragCancelled()
            // Stop the recogniser cleanly so no further .changed arrives.
            pan?.isEnabled = false
            pan?.isEnabled = true
        }

        @objc func handleTap(_ g: UITapGestureRecognizer) {
            parent.onTap(side(of: g))
        }

        @objc func handleDoubleTap(_ g: UITapGestureRecognizer) {
            parent.onDoubleTap(side(of: g))
        }

        @objc func handlePan(_ g: UIPanGestureRecognizer) {
            let translation = g.translation(in: g.view)
            switch g.state {
            case .began:
                engaged = false
                side = side(of: g)
            case .changed:
                if !engaged {
                    guard abs(translation.y) > engageThreshold,
                          abs(translation.y) > verticalDominance * abs(translation.x)
                    else { return }
                    engaged = true
                    engageOffset = translation.y
                }
                parent.onDragChanged(side, translation.y - engageOffset)
            case .ended, .failed:
                if engaged { parent.onDragEnded() }
                engaged = false
            case .cancelled:
                if engaged { parent.onDragCancelled() }
                engaged = false
            default:
                break
            }
        }

        @objc func handlePinch(_ g: UIPinchGestureRecognizer) {
            switch g.state {
            case .began:
                // Whatever the first finger started, take it back.
                abortDrag()
            case .ended:
                parent.onPinch(g.scale)
            default:
                break
            }
        }

        // Defence 4: pan and pinch never run together. Taps may coexist with
        // anything, since they resolve on touch-up.
        func gestureRecognizer(_ g: UIGestureRecognizer,
                               shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool {
            let pair = [g, other]
            let hasPan = pair.contains { $0 is UIPanGestureRecognizer }
            let hasPinch = pair.contains { $0 is UIPinchGestureRecognizer }
            return !(hasPan && hasPinch)
        }
    }
}

/// Counts live touches so a second finger can be detected the moment it lands,
/// before any recogniser has decided what the gesture is.
final class GestureHostView: UIView {
    var onSecondTouch: (() -> Void)?
    private var activeTouches = 0

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        super.touchesBegan(touches, with: event)
        activeTouches += touches.count
        if activeTouches >= 2 { onSecondTouch?() }
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
        super.touchesEnded(touches, with: event)
        activeTouches = max(0, activeTouches - touches.count)
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) {
        super.touchesCancelled(touches, with: event)
        activeTouches = max(0, activeTouches - touches.count)
    }
}
