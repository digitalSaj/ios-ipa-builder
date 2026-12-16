import SwiftUI
import VLCKitSPM

/// Player backed by libvlc, for containers AVFoundation cannot decode.
///
/// libvlc decodes in software, so expect noticeably more battery use and heat
/// than the AVFoundation path. That is the price of MKV on iOS.
struct VLCPlayerView: View {
    let url: URL
    let title: String
    var context: PlaybackContext?
    var startAt: Double = 0
    var onEnded: (() -> Void)? = nil

    @Environment(\.dismiss) private var dismiss
    @AppStorage(VideoScaleMode.storageKey) private var scaleMode: VideoScaleMode = .fill
    @AppStorage(SubtitleSize.storageKey) private var subtitleSize: SubtitleSize = .small
    @AppStorage(PreferredLanguage.audioKey) private var preferredAudio: PreferredLanguage = .english
    @AppStorage(PreferredLanguage.subtitleKey) private var preferredSubtitle: PreferredLanguage = .english
    @StateObject private var engine = VLCEngine()

    @State private var showControls = true
    @State private var scrubbing = false
    @State private var scrubPosition: Double = 0
    @State private var hideTask: Task<Void, Never>?
    @State private var seekFlash: SeekFlash?
    @State private var flashTask: Task<Void, Never>?

    // Multi-tap seeking: taps on one side accumulate while the window is open.
    @State private var skipSide = 0
    @State private var skipTotal = 0
    @State private var skipWindow: Task<Void, Never>?

    // Vertical drags.
    @State private var adjust: VerticalAdjust?
    @State private var adjustTask: Task<Void, Never>?
    @State private var dragAnchor: Double?
    @State private var adjustSide = 0

    private struct SeekFlash: Equatable {
        let seconds: Int
        var forward: Bool { seconds > 0 }
    }

    /// A full swipe over this many points covers the whole range.
    private let dragTravel: CGFloat = 220
    /// How long further taps keep adding to the same skip.
    private let skipWindowSeconds: UInt64 = 900_000_000

    private let seekStep = 10
    /// Long enough to read and act on; a tap hides them instantly anyway.
    private let autoHideDelay: UInt64 = 5_000_000_000

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()

            VLCVideoSurface(engine: engine)
                .ignoresSafeArea()

            // Invisible, but must be present: it provides the volume slider and
            // suppresses the system volume HUD.
            SystemVolumeHost()
                .frame(width: 1, height: 1)
                .opacity(0.001)
                .allowsHitTesting(false)

            gestureLayer

            if engine.isBuffering {
                ProgressView().tint(.white).scaleEffect(1.3)
            }

            if let flash = seekFlash {
                seekFlashView(flash)
            }

            if let adjust {
                AdjustIndicator(adjust: adjust)
                    .transition(.opacity)
            }

            if let error = engine.errorMessage {
                errorOverlay(error)
            } else if showControls {
                controls.transition(.opacity)
            }
        }
        .statusBarHidden()
        .onAppear {
            engine.scaleMode = scaleMode
            engine.subtitleSize = subtitleSize
            engine.preferredAudio = preferredAudio
            engine.preferredSubtitle = preferredSubtitle
            engine.startAt = startAt
            engine.onProgress = saveProgress
            engine.onEnded = { onEnded?() }
            engine.start(url: url)
            scheduleAutoHide()
        }
        .onDisappear {
            hideTask?.cancel()
            flashTask?.cancel()
            skipWindow?.cancel()
            adjustTask?.cancel()
            saveProgress(engine.currentSeconds, engine.totalSeconds)
            engine.stop()
        }
        .onChange(of: scaleMode) { newValue in
            engine.scaleMode = newValue
            revealControls()
        }
        .onChange(of: subtitleSize) { newValue in
            engine.subtitleSize = newValue
            revealControls()
        }
        .onChange(of: engine.isPlaying) { playing in
            // Controls stay put while paused — that is when you want them.
            if playing { scheduleAutoHide() } else { revealControls() }
        }
    }

    // MARK: - Gestures

    /// Two halves: double-tap either side to skip, single-tap anywhere to toggle
    /// the chrome, pinch anywhere to switch between Fill and Fit.
    private var gestureLayer: some View {
        PlayerGestures(
            onTap: { singleTap(side: $0) },
            onDoubleTap: { addSkip(side: $0) },
            onDragChanged: { side, travel in verticalDrag(side: side, travel: travel) },
            onDragEnded: { endVerticalDrag(rollback: false) },
            onDragCancelled: { endVerticalDrag(rollback: true) },
            onPinch: { scale in
                // Generous thresholds: a deliberate pinch, not a stray touch.
                if scale > 1.15 {
                    scaleMode = .fill
                } else if scale < 0.85 {
                    scaleMode = .fit
                }
            }
        )
        // A representable has no intrinsic size; make it claim the whole screen.
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .ignoresSafeArea()
    }

    // MARK: - Seeking

    /// A plain tap is only a seek while a multi-tap run is still open on this
    /// side; otherwise it toggles the controls, as before.
    private func singleTap(side: Int) {
        if skipSide == side, skipTotal > 0 {
            addSkip(side: side)
        } else {
            showControls ? hideControls() : revealControls()
        }
    }

    /// Each tap adds another step and seeks again, so holding a rhythm of taps
    /// scrubs 10, 20, 30 seconds and the indicator shows the running total.
    private func addSkip(side: Int) {
        if skipSide != side { skipTotal = 0 }
        skipSide = side
        skipTotal += seekStep

        engine.seek(bySeconds: side * seekStep)
        flash(side * skipTotal)

        skipWindow?.cancel()
        skipWindow = Task {
            try? await Task.sleep(nanoseconds: skipWindowSeconds)
            guard !Task.isCancelled else { return }
            skipSide = 0
            skipTotal = 0
        }
    }

    private func flash(_ seconds: Int) {
        flashTask?.cancel()
        withAnimation(.easeOut(duration: 0.12)) { seekFlash = SeekFlash(seconds: seconds) }
        flashTask = Task {
            try? await Task.sleep(nanoseconds: 850_000_000)
            guard !Task.isCancelled else { return }
            withAnimation(.easeIn(duration: 0.2)) { seekFlash = nil }
        }
    }

    // MARK: - Volume and brightness

    /// Skip feedback on the side you tapped, showing the running total.
    private func seekFlashView(_ flash: SeekFlash) -> some View {
        HStack {
            if flash.forward { Spacer() }
            VStack(spacing: 6) {
                Image(systemName: flash.forward ? "goforward.10" : "gobackward.10")
                    .font(.system(size: 30, weight: .semibold))
                Text("\(abs(flash.seconds))s")
                    .font(.caption.weight(.semibold))
            }
            .foregroundStyle(.white)
            .padding(.vertical, 18)
            .padding(.horizontal, 22)
            .glassPanel(RoundedRectangle(cornerRadius: 22, style: .continuous))
            if !flash.forward { Spacer() }
        }
        .padding(.horizontal, 44)
        .allowsHitTesting(false)
        .transition(.opacity.combined(with: .scale(scale: 0.9)))
    }

    // MARK: - Volume and brightness

    private func verticalDrag(side: Int, travel: CGFloat) {
        // Up should increase, and screen coordinates run the other way.
        let delta = Double(-travel / dragTravel)

        if dragAnchor == nil {
            dragAnchor = side < 0 ? ScreenBrightness.level : SystemVolume.shared.level
            hideTask?.cancel()
        }
        let target = min(1, max(0, (dragAnchor ?? 0) + delta))

        if side < 0 {
            ScreenBrightness.level = target
            adjust = .brightness(target)
        } else {
            SystemVolume.shared.level = target
            // Shown from the target rather than read back: outputVolume lags a
            // frame or two behind the slider and would make the bar stutter.
            adjust = .volume(target)
        }
        adjustSide = side
        adjustTask?.cancel()
    }

    /// `rollback` means a second finger arrived mid-drag — the user was
    /// starting a pinch, so whatever this drag changed is put back.
    private func endVerticalDrag(rollback: Bool) {
        if rollback, let anchor = dragAnchor {
            if adjustSide < 0 {
                ScreenBrightness.level = anchor
            } else if adjustSide > 0 {
                SystemVolume.shared.level = anchor
            }
            adjustTask?.cancel()
            withAnimation(.easeIn(duration: 0.15)) { adjust = nil }
        }

        dragAnchor = nil
        adjustSide = 0
        scheduleAutoHide()

        guard !rollback else { return }
        adjustTask?.cancel()
        adjustTask = Task {
            try? await Task.sleep(nanoseconds: 700_000_000)
            guard !Task.isCancelled else { return }
            withAnimation(.easeIn(duration: 0.2)) { adjust = nil }
        }
    }

    // MARK: - Controls

    private var controls: some View {
        ZStack {
            // Centre play/pause sits in its own layer so the bars keep their
            // own layout and the thumb reach stays in the middle of the screen.
            playPauseButton

            VStack {
                topBar
                Spacer()
                bottomBar
            }
        }
    }

    private var playPauseButton: some View {
        Button {
            engine.togglePlay()
            revealControls()
        } label: {
            Image(systemName: engine.isPlaying ? "pause.fill" : "play.fill")
                .font(.system(size: 42, weight: .semibold))
                .foregroundStyle(.white)
                // play.fill is visually left-heavy; nudge it back to centre.
                .offset(x: engine.isPlaying ? 0 : 3)
                .frame(width: 104, height: 104)
                .glassCircle()
        }
        .accessibilityLabel(engine.isPlaying ? "Pause" : "Play")
    }

    private var topBar: some View {
        HStack(alignment: .center, spacing: 10) {
            glassButton("xmark", label: "Close player") { dismiss() }

            VStack(alignment: .leading, spacing: 1) {
                Text(title)
                    .font(.footnote.weight(.semibold))
                    .lineLimit(1)
                    .truncationMode(.middle)
                Text("VLC")
                    .font(.caption2.weight(.bold))
                    .foregroundStyle(.white.opacity(0.65))
            }
            .foregroundStyle(.white)
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .glassPanel(Capsule())

            Spacer(minLength: 0)

            if !engine.audioTracks.isEmpty {
                trackMenu(symbol: "waveform",
                          label: "Audio track",
                          tracks: engine.audioTracks,
                          current: engine.currentAudioID) { engine.selectAudio($0) }
            }

            if !engine.subtitleTracks.isEmpty {
                subtitleMenu
            }

            scaleMenu
        }
        .padding(.horizontal, 16)
        .padding(.top, 12)
    }

    private var bottomBar: some View {
        VStack(spacing: 12) {
            HStack(spacing: 10) {
                Text(Self.time(engine.currentSeconds))
                Slider(value: Binding(
                    get: { scrubbing ? scrubPosition : engine.progress },
                    set: { scrubPosition = $0 }
                ), in: 0...1) { editing in
                    scrubbing = editing
                    if editing {
                        hideTask?.cancel()
                    } else {
                        engine.seek(toFraction: scrubPosition)
                        scheduleAutoHide()
                    }
                }
                .tint(.white)
                Text(Self.time(engine.totalSeconds))
            }
            .font(.caption.monospacedDigit())
            .foregroundStyle(.white)
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
            .glassPanel(Capsule())
        }
        .padding(.horizontal, 16)
        .padding(.bottom, 22)
    }

    private func glassButton(_ symbol: String, label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: 42, height: 42)
                .glassCircle()
        }
        .accessibilityLabel(label)
    }

    private var scaleMenu: some View {
        Menu {
            Picker("Scaling", selection: $scaleMode) {
                ForEach(VideoScaleMode.allCases) { m in
                    Label("\(m.label) — \(m.detail)", systemImage: m.symbol).tag(m)
                }
            }
        } label: {
            Image(systemName: scaleMode.symbol)
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: 42, height: 42)
                .glassCircle()
        }
        .accessibilityLabel("Video scaling: \(scaleMode.label)")
    }

    private var subtitleMenu: some View {
        Menu {
            Section("Track") {
                ForEach(engine.subtitleTracks) { track in
                    Button {
                        engine.selectSubtitle(track.id)
                        revealControls()
                    } label: {
                        if track.id == engine.currentSubtitleID {
                            Label(track.name, systemImage: "checkmark")
                        } else {
                            Text(track.name)
                        }
                    }
                }
            }
            Section("Size") {
                Picker("Size", selection: $subtitleSize) {
                    ForEach(SubtitleSize.allCases) { size in
                        Text(size.label).tag(size)
                    }
                }
            }
        } label: {
            Image(systemName: "captions.bubble")
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: 42, height: 42)
                .glassCircle()
        }
        .accessibilityLabel("Subtitles")
    }

    private func trackMenu(symbol: String,
                           label: String,
                           tracks: [MediaTrack],
                           current: Int32,
                           select: @escaping (Int32) -> Void) -> some View {
        Menu {
            ForEach(tracks) { track in
                Button {
                    select(track.id)
                    revealControls()
                } label: {
                    if track.id == current {
                        Label(track.name, systemImage: "checkmark")
                    } else {
                        Text(track.name)
                    }
                }
            }
        } label: {
            Image(systemName: symbol)
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: 42, height: 42)
                .glassCircle()
        }
        .accessibilityLabel(label)
    }

    private func errorOverlay(_ message: String) -> some View {
        VStack(spacing: 14) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.system(size: 40))
                .foregroundStyle(.orange)
            Text("Playback failed")
                .font(.title3.weight(.semibold))
                .foregroundStyle(.white)
            Text(message)
                .font(.callout)
                .foregroundStyle(.white.opacity(0.75))
                .multilineTextAlignment(.center)
            Button("Close") { dismiss() }
                .buttonStyle(.borderedProminent)
        }
        .padding(34)
    }

    private func saveProgress(_ seconds: Double, _ duration: Double) {
        guard let context, duration > 1, seconds > 0 else { return }
        PlaybackStore.shared.update(
            PlaybackRecord(fileKey: context.fileKey, serverID: context.serverID,
                           href: context.href, name: context.name,
                           mediaKey: context.mediaKey, imdbID: context.imdbID,
                           title: context.title, seconds: seconds,
                           duration: duration, updatedAt: Date()))
    }

    // MARK: - Auto-hide

    private func revealControls() {
        withAnimation(.easeInOut(duration: 0.18)) { showControls = true }
        scheduleAutoHide()
    }

    private func hideControls() {
        hideTask?.cancel()
        withAnimation(.easeInOut(duration: 0.25)) { showControls = false }
    }

    private func scheduleAutoHide() {
        hideTask?.cancel()
        guard engine.isPlaying, engine.errorMessage == nil else { return }
        hideTask = Task {
            try? await Task.sleep(nanoseconds: autoHideDelay)
            guard !Task.isCancelled else { return }
            withAnimation(.easeInOut(duration: 0.25)) { showControls = false }
        }
    }

    private static func time(_ seconds: Double) -> String {
        guard seconds.isFinite, seconds >= 0 else { return "--:--" }
        let total = Int(seconds)
        let h = total / 3600, m = (total % 3600) / 60, s = total % 60
        return h > 0 ? String(format: "%d:%02d:%02d", h, m, s)
                     : String(format: "%d:%02d", m, s)
    }
}

/// One selectable audio or subtitle track. libvlc identifies tracks by index,
/// and uses -1 for "disabled", which it reports as a track of its own.
struct MediaTrack: Identifiable, Hashable {
    let id: Int32
    let name: String
}

/// Clipping container holding the view libvlc renders into.
///
/// The inner view carries the scale transform; the outer view clips it. Doing
/// this in UIKit rather than with SwiftUI's .clipped() avoids any dependence on
/// modifier ordering against .ignoresSafeArea().
final class VLCContainerView: UIView {
    let inner = UIView()
    var onLayout: (() -> Void)?

    override init(frame: CGRect) {
        super.init(frame: frame)
        clipsToBounds = true
        backgroundColor = .black
        inner.backgroundColor = .black
        addSubview(inner)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    override func layoutSubviews() {
        super.layoutSubviews()
        // A transform must be cleared before setting frame, then reapplied.
        let saved = inner.transform
        inner.transform = .identity
        inner.frame = bounds
        inner.transform = saved
        onLayout?()
    }
}

private struct VLCVideoSurface: UIViewRepresentable {
    let engine: VLCEngine

    func makeUIView(context: Context) -> VLCContainerView {
        let container = VLCContainerView()
        engine.attach(to: container)
        return container
    }

    func updateUIView(_ uiView: VLCContainerView, context: Context) {}
}

/// Wraps VLCMediaPlayer.
///
/// State is polled on a timer rather than taken from VLCMediaPlayerDelegate: the
/// delegate's Swift signatures have changed across VLCKit releases, and polling
/// behaves identically while staying version-proof.
@MainActor
final class VLCEngine: ObservableObject {
    @Published var isPlaying = false
    @Published var isBuffering = true
    @Published var progress: Double = 0
    @Published var currentSeconds: Double = 0
    @Published var totalSeconds: Double = 0
    @Published var errorMessage: String?
    @Published var audioTracks: [MediaTrack] = []
    @Published var subtitleTracks: [MediaTrack] = []
    @Published var currentAudioID: Int32 = -1
    @Published var currentSubtitleID: Int32 = -1

    private let player = VLCMediaPlayer()
    private var ticker: Timer?
    private var started = false
    private weak var container: VLCContainerView?
    private var scaleApplied = false
    private var applyingScale = false

    var scaleMode: VideoScaleMode = .fill {
        didSet {
            guard oldValue != scaleMode else { return }
            scaleApplied = false
            applyScale(animated: true)
        }
    }

    var subtitleSize: SubtitleSize = .small {
        didSet {
            guard oldValue != subtitleSize else { return }
            applySubtitleSize()
        }
    }

    private var mediaURL: URL?
    private var subtitleSizeApplied = false

    /// Fraction to resume from, applied once the stream reports a duration.
    var startAt: Double = 0
    private var startApplied = false
    /// Called every few seconds with (seconds, duration).
    var onProgress: ((Double, Double) -> Void)?
    /// Called once when the file plays to its end.
    var onEnded: (() -> Void)?
    private var endReported = false
    private var lastSave = Date.distantPast
    private var liftedForSubtitles = false

    /// Subtitles sit roughly this far above the bottom of the video frame.
    private static let subtitleBand: CGFloat = 0.05
    /// Breathing room to leave between subtitles and the screen edge.
    private static let subtitleClearance: CGFloat = 12

    /// True when a real subtitle track is selected ("Disable" is -1).
    private var subtitlesVisible: Bool { currentSubtitleID >= 0 }

    /// Set before `start(url:)`; applied once the stream has been parsed.
    var preferredAudio: PreferredLanguage = .english
    var preferredSubtitle: PreferredLanguage = .english

    private var appliedAudioPreference = false
    private var appliedSubtitlePreference = false

    func attach(to view: VLCContainerView) {
        container = view
        player.drawable = view.inner
        // Re-fit on rotation. Hops to the main actor rather than reaching into
        // isolated state from the nonisolated layout callback.
        view.onLayout = { [weak self] in
            Task { @MainActor in
                guard let self else { return }
                self.scaleApplied = false
                self.applyScale(animated: false)
            }
        }
    }

    /// libvlc always letterboxes the frame inside its drawable view, so scaling
    /// has to happen on the view itself. The parent clips the overflow.
    func applyScale(animated: Bool = false) {
        guard !applyingScale, let container else { return }
        let view = container.inner
        let box = container.bounds.size
        let video = player.videoSize
        guard box.width > 1, box.height > 1, video.width > 1, video.height > 1 else { return }

        // Size libvlc actually renders the frame at inside the view.
        let fitScale = min(box.width / video.width, box.height / video.height)
        let fitted = CGSize(width: video.width * fitScale, height: video.height * fitScale)
        guard fitted.width > 1, fitted.height > 1 else { return }

        let sx = box.width / fitted.width
        let sy = box.height / fitted.height

        let transform: CGAffineTransform
        switch scaleMode {
        case .fit:
            transform = .identity
        case .fill:
            let s = max(sx, sy)
            let scaled = CGAffineTransform(scaleX: s, y: s)
            // Fill crops equally top and bottom, and subtitles sit in the bottom
            // of the frame — so they fall off the edge. Shift the picture up far
            // enough to bring them back, but only while subtitles are actually
            // on, so framing is untouched the rest of the time.
            let lift = subtitlesVisible
                ? subtitleLift(scaledHeight: fitted.height * s, boxHeight: box.height)
                : 0
            transform = lift > 0
                ? scaled.concatenating(CGAffineTransform(translationX: 0, y: -lift))
                : scaled
        case .stretch:
            transform = CGAffineTransform(scaleX: sx, y: sy)
        }

        // Guards against layoutSubviews -> applyScale -> transform -> layoutSubviews.
        applyingScale = true
        if animated {
            UIView.animate(withDuration: 0.2) { view.transform = transform }
        } else {
            view.transform = transform
        }
        applyingScale = false
        scaleApplied = true
    }

    /// Smallest upward shift that brings the subtitle band back on screen.
    ///
    /// Deliberately adaptive rather than a fixed fraction: a flat lift that suits
    /// 16:9 leaves 4:3 content — which Fill crops far harder — still cut off,
    /// while over-lifting 16:9 would throw away more of the top than necessary.
    private func subtitleLift(scaledHeight: CGFloat, boxHeight: CGFloat) -> CGFloat {
        let overflow = max(0, (scaledHeight - boxHeight) / 2)
        guard overflow > 0 else { return 0 }
        let band = scaledHeight * Self.subtitleBand
        let tolerable = max(0, band - Self.subtitleClearance)
        return min(overflow, max(0, overflow - tolerable))
    }

    func start(url: URL) {
        guard !started else { return }
        started = true
        mediaURL = url

        player.media = makeMedia(url)
        player.play()
        isPlaying = true

        ticker = Timer.scheduledTimer(withTimeInterval: 0.4, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.tick() }
        }
    }

    /// Every media object is built here, so the options applied at first play and
    /// after a reload can never drift apart.
    private func makeMedia(_ url: URL) -> VLCMedia {
        let media = VLCMedia(url: url)
        // A larger network cache smooths playback over WebDAV, which is far
        // jumpier than a local file.
        media.addOption(":network-caching=2000")
        media.addOption(":http-reconnect")
        // libvlc's own preferred-language selection, which works whenever the
        // file carries proper language tags. applyLanguagePreferences() is the
        // fallback for files that only put the language in the track title.
        if let audio = preferredAudio.optionValue {
            media.addOption(":audio-language=\(audio)")
        }
        if let subs = preferredSubtitle.optionValue {
            media.addOption(":sub-language=\(subs)")
        }
        return media
    }

    /// Applies subtitle size live.
    ///
    /// `setTextRendererFontSize:` targets the quartztext renderer on iOS and the
    /// value is a divisor of video height, so it takes the divisor directly.
    /// Dispatched through the Obj-C runtime because the method is iOS-only and
    /// has moved between VLCKit releases; this compiles whatever the headers
    /// declare and no-ops if it is ever absent.
    func applySubtitleSize() {
        let selector = NSSelectorFromString("setTextRendererFontSize:")
        guard player.responds(to: selector) else { return }
        _ = player.perform(selector, with: NSNumber(value: subtitleSize.divisor))
        subtitleSizeApplied = true
    }

    func stop() {
        ticker?.invalidate()
        ticker = nil
        if player.isPlaying { player.stop() }
    }

    func togglePlay() {
        if player.isPlaying {
            player.pause()
            isPlaying = false
        } else {
            player.play()
            isPlaying = true
        }
    }

    func seek(bySeconds delta: Int) {
        let totalMs = Double(player.media?.length.intValue ?? 0)
        guard totalMs > 0 else { return }
        let currentMs = Double(player.time.intValue)
        let target = max(0, min(totalMs - 500, currentMs + Double(delta * 1000)))
        player.position = Float(target / totalMs)
    }

    func seek(toFraction f: Double) {
        player.position = Float(max(0, min(1, f)))
    }

    // MARK: - Track selection

    func selectAudio(_ id: Int32) {
        // A manual pick ends the automatic choice for this file.
        appliedAudioPreference = true
        player.currentAudioTrackIndex = id
        currentAudioID = id
    }

    func selectSubtitle(_ id: Int32) {
        appliedSubtitlePreference = true
        player.currentVideoSubTitleIndex = id
        currentSubtitleID = id
        // Switching tracks can rebuild the renderer and lose the size.
        if id >= 0 { applySubtitleSize() }
    }

    /// Runs once per file, as soon as tracks are known.
    ///
    /// Track lists only populate a second or two into playback, which is why
    /// this is driven from the tick rather than from start(url:).
    private func applyLanguagePreferences() {
        if !appliedAudioPreference, !audioTracks.isEmpty {
            appliedAudioPreference = true
            if preferredAudio != .auto,
               let match = preferredAudio.firstMatch(in: audioTracks),
               match.id != currentAudioID {
                player.currentAudioTrackIndex = match.id
                currentAudioID = match.id
            }
        }

        if !appliedSubtitlePreference, !subtitleTracks.isEmpty {
            // libvlc always lists a "Disable" entry, so a file with no real
            // subtitles still reports one track. Wait for a genuine one.
            let real = subtitleTracks.filter { $0.id >= 0 }
            switch preferredSubtitle {
            case .auto:
                appliedSubtitlePreference = true
            case .off:
                appliedSubtitlePreference = true
                player.currentVideoSubTitleIndex = -1
                currentSubtitleID = -1
            default:
                guard !real.isEmpty else { return }
                appliedSubtitlePreference = true
                if let match = preferredSubtitle.firstMatch(in: subtitleTracks),
                   match.id != currentSubtitleID {
                    player.currentVideoSubTitleIndex = match.id
                    currentSubtitleID = match.id
                }
            }
        }
    }

    /// Tracks only appear once libvlc has parsed the stream, which is well after
    /// playback is requested — so this is re-read on every tick and published
    /// only when it actually changes.
    private func refreshTracks() {
        let audio = Self.tracks(indexes: player.audioTrackIndexes,
                                names: player.audioTrackNames)
        if audio != audioTracks { audioTracks = audio }

        let subs = Self.tracks(indexes: player.videoSubTitlesIndexes,
                               names: player.videoSubTitlesNames)
        if subs != subtitleTracks { subtitleTracks = subs }

        let a = player.currentAudioTrackIndex
        if a != currentAudioID { currentAudioID = a }

        let s = player.currentVideoSubTitleIndex
        if s != currentSubtitleID { currentSubtitleID = s }
    }

    private static func tracks(indexes: [Any]?, names: [Any]?) -> [MediaTrack] {
        let ids = (indexes as? [NSNumber]) ?? []
        let labels = (names as? [String]) ?? []
        guard ids.count == labels.count else { return [] }
        return zip(ids, labels).map { MediaTrack(id: $0.int32Value, name: $1) }
    }

    private func tick() {
        let state = player.state
        if state == .error {
            errorMessage = "libvlc could not open this stream. Check that the file is readable and the credentials are correct."
            isBuffering = false
            ticker?.invalidate()
            return
        }

        if state == .ended, !endReported {
            endReported = true
            onProgress?(totalSeconds, totalSeconds)
            ticker?.invalidate()
            onEnded?()
            return
        }

        isPlaying = player.isPlaying
        isBuffering = (state == .buffering || state == .opening) && !player.isPlaying

        // videoSize is only populated once decoding starts.
        if !scaleApplied { applyScale() }
        refreshTracks()
        applyLanguagePreferences()

        // quartztext only exists once rendering is under way, so the size is
        // applied on the first playing tick rather than at start().
        if !subtitleSizeApplied, player.isPlaying { applySubtitleSize() }

        // Toggling subtitles changes whether the Fill lift applies.
        if liftedForSubtitles != subtitlesVisible {
            liftedForSubtitles = subtitlesVisible
            scaleApplied = false
            applyScale(animated: true)
        }

        let currentMs = Double(player.time.intValue)
        let totalMs = Double(player.media?.length.intValue ?? 0)
        currentSeconds = currentMs / 1000
        totalSeconds = totalMs / 1000
        progress = totalMs > 0 ? min(1, currentMs / totalMs) : Double(player.position)

        // Resume once libvlc knows how long the file is.
        if !startApplied, startAt > 0, totalMs > 0, player.isPlaying {
            startApplied = true
            player.position = Float(min(0.99, startAt))
        }

        if Date().timeIntervalSince(lastSave) > 5, totalSeconds > 1, currentSeconds > 0 {
            lastSave = Date()
            onProgress?(currentSeconds, totalSeconds)
        }
    }
}
