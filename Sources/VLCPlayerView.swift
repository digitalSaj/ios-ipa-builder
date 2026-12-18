import SwiftUI
import VLCKitSPM

/// The player. One engine, one interface.
///
/// Controls are deliberately explicit rather than gestural: a visible scaling
/// toggle, a volume slider and skip buttons, instead of pinches and drags that
/// competed with each other and were invisible until discovered.
struct VLCPlayerView: View {
    let url: URL
    let title: String
    /// Used to estimate how much of the stream has been read.
    var fileSize: Int64?
    var context: PlaybackContext?
    var startAt: Double = 0
    var onEnded: (() -> Void)? = nil

    @Environment(\.dismiss) private var dismiss
    @AppStorage(VideoScaleMode.storageKey) private var scaleMode: VideoScaleMode = .fill
    @AppStorage(SubtitleSize.storageKey) private var subtitleSize: SubtitleSize = .small
    @AppStorage(PreferredLanguage.audioKey) private var preferredAudio: PreferredLanguage = .english
    @AppStorage(PreferredLanguage.subtitleKey) private var preferredSubtitle: PreferredLanguage = .english

    @StateObject private var engine = VLCEngine()
    @StateObject private var volume = SystemVolume.shared

    @State private var showControls = true
    @State private var scrubbing = false
    @State private var scrubPosition: Double = 0
    @State private var hideTask: Task<Void, Never>?

    // Repeated taps on a skip button accumulate while the window stays open.
    @State private var skipSide = 0
    @State private var skipTotal = 0
    @State private var skipWindow: Task<Void, Never>?

    /// Which options page is showing, nil when closed. A system `Menu` never
    /// reports that it is open, so auto-hide used to keep counting underneath
    /// it and pull the chrome away mid-selection. Owning the panel fixes that.
    @State private var optionsPage: OptionsPage?

    enum OptionsPage: Equatable { case root, speed, audio, subtitles }

    private let seekStep = 10
    private let autoHideDelay: UInt64 = 5_000_000_000
    private let skipWindowSeconds: UInt64 = 1_200_000_000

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

            // The only gesture left: tap anywhere to show or hide the chrome.
            Color.clear
                .contentShape(Rectangle())
                .ignoresSafeArea()
                .onTapGesture {
                    if optionsPage != nil {
                        closePanel()
                    } else {
                        showControls ? hideControls() : revealControls()
                    }
                }

            if let error = engine.errorMessage {
                errorOverlay(error)
            } else if showControls {
                controls.transition(.opacity)

                VStack {
                    Spacer()
                    HStack {
                        Spacer()
                        optionsPanel
                    }
                }
                .padding(.trailing, 18)
                .padding(.bottom, 108)
            }
        }
        .statusBarHidden()
        .onAppear {
            engine.scaleMode = scaleMode
            engine.subtitleSize = subtitleSize
            engine.preferredAudio = preferredAudio
            engine.preferredSubtitle = preferredSubtitle
            engine.startAt = startAt
            engine.fileSize = fileSize
            engine.onProgress = saveProgress
            engine.onEnded = { onEnded?() }
            engine.start(url: url)
            scheduleAutoHide()
        }
        .onDisappear {
            hideTask?.cancel()
            skipWindow?.cancel()
            saveProgress(engine.currentSeconds, engine.totalSeconds)
            engine.stop()
        }
        .onChange(of: scaleMode) { engine.scaleMode = $0; revealControls() }
        .onChange(of: subtitleSize) { engine.subtitleSize = $0 }
        .onChange(of: engine.isPlaying) { playing in
            if playing { scheduleAutoHide() } else { revealControls() }
        }
    }

    // MARK: - Chrome

    private var controls: some View {
        VStack(spacing: 0) {
            topBar
            Spacer(minLength: 0)
            centreControls
            Spacer(minLength: 0)
            bottomBar
        }
        .background(
            // Keeps white controls legible over bright scenes.
            LinearGradient(colors: [.black.opacity(0.55), .clear, .black.opacity(0.65)],
                           startPoint: .top, endPoint: .bottom)
                .ignoresSafeArea()
                .allowsHitTesting(false)
        )
    }

    private var topBar: some View {
        HStack(alignment: .center, spacing: 10) {
            circleButton("xmark", label: "Close player") { dismiss() }

            // Fill / Fit, visible rather than hidden behind a pinch.
            circleButton(scaleMode.symbol,
                         label: "Scaling: \(scaleMode.label)",
                         active: scaleMode == .fill) {
                scaleMode = scaleMode.toggled
            }

            Spacer(minLength: 8)

            volumePill
        }
        .padding(.horizontal, 16)
        .padding(.top, 12)
    }

    private var volumePill: some View {
        HStack(spacing: 10) {
            Text("\(Int(volume.level * 100))%")
                .font(.caption.monospacedDigit().weight(.semibold))
                .foregroundStyle(.white)
                .frame(width: 38, alignment: .leading)

            Slider(value: Binding(
                get: { volume.level },
                set: { volume.set($0); revealControls() }
            ), in: 0...1)
            .tint(.white)
            .frame(width: 130)

            Image(systemName: volume.level <= 0.001 ? "speaker.slash.fill" : "speaker.wave.2.fill")
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(.white)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 9)
        .glassPanel(Capsule())
    }

    private var centreControls: some View {
        HStack(spacing: 34) {
            skipButton(side: -1)

            ZStack {
                if engine.isBuffering {
                    LoadingRing()
                        .frame(width: 92, height: 92)
                }
                Button {
                    engine.togglePlay()
                    revealControls()
                } label: {
                    Image(systemName: engine.isPlaying ? "pause.fill" : "play.fill")
                        .font(.system(size: 40, weight: .semibold))
                        .foregroundStyle(.white)
                        // play.fill is visually left-heavy; nudge it to centre.
                        .offset(x: engine.isPlaying ? 0 : 3)
                        .frame(width: 92, height: 92)
                        .contentShape(Circle())
                }
                .accessibilityLabel(engine.isPlaying ? "Pause" : "Play")
            }

            skipButton(side: 1)
        }
    }

    /// Repeated taps accumulate: three taps skip 30s and the button shows it.
    private func skipButton(side: Int) -> some View {
        let active = skipSide == side && skipTotal > 0
        let amount = active ? skipTotal : seekStep
        return Button {
            addSkip(side: side)
        } label: {
            ZStack {
                Image(systemName: side < 0 ? "gobackward" : "goforward")
                    .font(.system(size: 34, weight: .regular))
                Text("\(amount)")
                    .font(.system(size: 12, weight: .bold, design: .rounded))
                    .offset(y: 1)
            }
            .foregroundStyle(.white)
            .frame(width: 60, height: 60)
            .contentShape(Circle())
        }
        .accessibilityLabel(side < 0 ? "Back \(amount) seconds" : "Forward \(amount) seconds")
    }

    private var bottomBar: some View {
        VStack(spacing: 10) {
            HStack(alignment: .bottom) {
                Text(title)
                    .font(.headline)
                    .foregroundStyle(.white)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Spacer(minLength: 12)
                optionsButton
            }

            ScrubBar(progress: engine.progress,
                     buffered: engine.bufferedFraction,
                     scrubbing: $scrubbing,
                     scrubPosition: $scrubPosition,
                     onSeek: { fraction in
                         engine.seek(toFraction: fraction)
                         scheduleAutoHide()
                     },
                     onEditingBegan: { hideTask?.cancel() })

            HStack {
                Text(Self.time(engine.currentSeconds))
                Spacer()
                Text("-" + Self.time(max(0, engine.totalSeconds - engine.currentSeconds)))
            }
            .font(.caption.monospacedDigit())
            .foregroundStyle(.white.opacity(0.85))
        }
        .padding(.horizontal, 18)
        .padding(.bottom, 18)
    }

    /// Everything that is not a primary control lives behind the cogwheel.
    private var optionsButton: some View {
        Button {
            withAnimation(.easeOut(duration: 0.18)) {
                optionsPage = optionsPage == nil ? .root : nil
            }
            revealControls()
        } label: {
            Image(systemName: "gearshape.fill")
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(optionsPage == nil ? .white : Theme.accent)
                .frame(width: 42, height: 42)
                .glassCircle()
        }
        .accessibilityLabel("Playback options")
    }

    @ViewBuilder
    private var optionsPanel: some View {
        if let page = optionsPage {
            VStack(alignment: .leading, spacing: 0) {
                switch page {
                case .root:       rootOptions
                case .speed:      speedOptions
                case .audio:      audioOptions
                case .subtitles:  subtitleOptions
                }
            }
            .frame(width: 290)
            .padding(.vertical, 6)
            .glassPanel(RoundedRectangle(cornerRadius: 18, style: .continuous))
            .transition(.opacity.combined(with: .scale(scale: 0.95, anchor: .bottomTrailing)))
        }
    }

    private var rootOptions: some View {
        VStack(spacing: 0) {
            optionRow(icon: "speedometer", title: "Playback Speed",
                      detail: engine.rate == 1 ? "Normal" : String(format: "%.2gx", engine.rate),
                      chevron: true) { go(.speed) }

            if !engine.audioTracks.isEmpty {
                divider
                optionRow(icon: "music.note",
                          title: engine.currentAudioName ?? "Audio",
                          chevron: true) { go(.audio) }
            }

            if !engine.subtitleTracks.isEmpty {
                divider
                optionRow(icon: "captions.bubble",
                          title: engine.currentSubtitleName ?? "Subtitles",
                          chevron: true) { go(.subtitles) }
            }
        }
    }

    private var speedOptions: some View {
        VStack(spacing: 0) {
            backRow("Playback Speed")
            ForEach(VLCEngine.rates, id: \.self) { rate in
                divider
                optionRow(title: rate == 1 ? "Normal" : String(format: "%.2gx", rate),
                          selected: abs(engine.rate - rate) < 0.01) {
                    engine.rate = rate
                    closePanel()
                }
            }
        }
    }

    private var audioOptions: some View {
        VStack(spacing: 0) {
            backRow("Audio")
            ForEach(engine.audioTracks) { track in
                divider
                optionRow(title: track.name, selected: track.id == engine.currentAudioID) {
                    engine.selectAudio(track.id)
                    closePanel()
                }
            }
        }
    }

    private var subtitleOptions: some View {
        VStack(spacing: 0) {
            backRow("Subtitles")
            ForEach(engine.subtitleTracks) { track in
                divider
                optionRow(title: track.name, selected: track.id == engine.currentSubtitleID) {
                    engine.selectSubtitle(track.id)
                    closePanel()
                }
            }
            divider
            Text("SIZE")
                .font(.caption2.weight(.semibold))
                .foregroundStyle(.white.opacity(0.5))
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 16)
                .padding(.top, 10)
                .padding(.bottom, 4)
            ForEach(SubtitleSize.allCases) { size in
                // Stays open: sizes are applied live, so you can compare them.
                optionRow(title: size.label, selected: size == subtitleSize) {
                    subtitleSize = size
                    revealControls()
                }
            }
        }
    }

    private var divider: some View {
        Rectangle()
            .fill(.white.opacity(0.12))
            .frame(height: 0.5)
            .padding(.leading, 16)
    }

    private func backRow(_ title: String) -> some View {
        Button {
            go(.root)
        } label: {
            HStack(spacing: 10) {
                Image(systemName: "chevron.left")
                    .font(.footnote.weight(.semibold))
                Text(title)
                    .font(.subheadline.weight(.semibold))
                Spacer()
            }
            .foregroundStyle(.white)
            .padding(.horizontal, 16)
            .padding(.vertical, 11)
            .contentShape(Rectangle())
        }
    }

    private func optionRow(icon: String? = nil,
                           title: String,
                           detail: String? = nil,
                           chevron: Bool = false,
                           selected: Bool = false,
                           action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 12) {
                if let icon {
                    Image(systemName: icon)
                        .font(.system(size: 15))
                        .frame(width: 22)
                }
                Text(title)
                    .font(.subheadline)
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
                Spacer(minLength: 8)
                if let detail {
                    Text(detail)
                        .font(.caption)
                        .foregroundStyle(.white.opacity(0.6))
                }
                if selected {
                    Image(systemName: "checkmark")
                        .font(.footnote.weight(.bold))
                        .foregroundStyle(Theme.accent)
                }
                if chevron {
                    Image(systemName: "chevron.right")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.white.opacity(0.5))
                }
            }
            .foregroundStyle(.white)
            .padding(.horizontal, 16)
            .padding(.vertical, 11)
            .contentShape(Rectangle())
        }
    }

    private func go(_ page: OptionsPage) {
        withAnimation(.easeOut(duration: 0.15)) { optionsPage = page }
        revealControls()
    }

    private func closePanel() {
        withAnimation(.easeOut(duration: 0.18)) { optionsPage = nil }
        revealControls()
    }

    private func circleButton(_ symbol: String,
                              label: String,
                              active: Bool = false,
                              action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(active ? Theme.accent : .white)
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

    // MARK: - Actions

    private func addSkip(side: Int) {
        if skipSide != side { skipTotal = 0 }
        skipSide = side
        skipTotal += seekStep

        engine.seek(bySeconds: side * seekStep)
        revealControls()

        skipWindow?.cancel()
        skipWindow = Task {
            try? await Task.sleep(nanoseconds: skipWindowSeconds)
            guard !Task.isCancelled else { return }
            withAnimation(.easeOut(duration: 0.2)) {
                skipSide = 0
                skipTotal = 0
            }
        }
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

    private func revealControls() {
        withAnimation(.easeInOut(duration: 0.18)) { showControls = true }
        scheduleAutoHide()
    }

    private func hideControls() {
        hideTask?.cancel()
        withAnimation(.easeInOut(duration: 0.25)) {
            optionsPage = nil
            showControls = false
        }
    }

    private func scheduleAutoHide() {
        hideTask?.cancel()
        // Never time out with the options panel open.
        guard engine.isPlaying, engine.errorMessage == nil, optionsPage == nil else { return }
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

/// Progress bar showing played, buffered and remaining.
private struct ScrubBar: View {
    let progress: Double
    let buffered: Double
    @Binding var scrubbing: Bool
    @Binding var scrubPosition: Double
    let onSeek: (Double) -> Void
    let onEditingBegan: () -> Void

    private let height: CGFloat = 5

    var body: some View {
        GeometryReader { geo in
            let width = geo.size.width
            let shown = scrubbing ? scrubPosition : progress

            ZStack(alignment: .leading) {
                Capsule().fill(.white.opacity(0.22))

                // Read-ahead sits between played and unplayed.
                Capsule()
                    .fill(.white.opacity(0.4))
                    .frame(width: width * min(1, max(shown, buffered)))

                Capsule()
                    .fill(.white)
                    .frame(width: width * min(1, max(0, shown)))

                Circle()
                    .fill(.white)
                    .frame(width: scrubbing ? 16 : 12, height: scrubbing ? 16 : 12)
                    .offset(x: width * min(1, max(0, shown)) - (scrubbing ? 8 : 6))
            }
            .frame(height: height)
            .frame(maxHeight: .infinity)
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { value in
                        if !scrubbing {
                            scrubbing = true
                            onEditingBegan()
                        }
                        scrubPosition = min(1, max(0, value.location.x / width))
                    }
                    .onEnded { _ in
                        scrubbing = false
                        onSeek(scrubPosition)
                    }
            )
        }
        .frame(height: 22)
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
        // Seed a sane size before the video dimensions are known; after that
        // the engine owns this frame, so do not overwrite its choice.
        if inner.frame.isEmpty { inner.frame = bounds }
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
    /// Fraction of the stream libvlc has read ahead to.
    @Published var bufferedFraction: Double = 0

    static let rates: [Float] = [0.5, 0.75, 1.0, 1.25, 1.5, 2.0]

    /// Playback speed.
    var rate: Float {
        get { player.rate }
        set {
            player.rate = newValue
            objectWillChange.send()
        }
    }

    var currentAudioName: String? {
        audioTracks.first { $0.id == currentAudioID }?.name
    }

    var currentSubtitleName: String? {
        subtitleTracks.first { $0.id == currentSubtitleID }?.name
    }

    /// Total size of the file, for the read-ahead estimate.
    var fileSize: Int64?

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

    /// Sizes the render surface for the current scale mode.
    ///
    /// Fill used to be a `CGAffineTransform` on the view, which magnified a
    /// frame libvlc had **already rendered at the smaller size** — UIKit
    /// resampled a finished image, so the picture came out soft. Resizing the
    /// surface instead makes libvlc render at the larger size natively, and the
    /// container clips the overflow. Same framing, full detail.
    func applyScale(animated: Bool = false) {
        guard !applyingScale, let container else { return }
        let view = container.inner
        let box = container.bounds.size
        let video = player.videoSize
        guard box.width > 1, box.height > 1, video.width > 1, video.height > 1 else { return }

        let target: CGRect
        switch scaleMode {
        case .fit:
            // libvlc letterboxes inside the surface, which is what Fit wants.
            target = CGRect(origin: .zero, size: box)
        case .fill:
            // Cover the container, preserving aspect.
            let scale = max(box.width / video.width, box.height / video.height)
            let size = CGSize(width: video.width * scale, height: video.height * scale)
            // Fill crops equally top and bottom, and subtitles sit in the bottom
            // of the frame — so they fall off the edge. Shift the picture up far
            // enough to bring them back, but only while subtitles are actually
            // on, so framing is untouched the rest of the time.
            let lift = subtitlesVisible
                ? subtitleLift(scaledHeight: size.height, boxHeight: box.height)
                : 0
            target = CGRect(x: (box.width - size.width) / 2,
                            y: (box.height - size.height) / 2 - lift,
                            width: size.width,
                            height: size.height)
        }

        guard view.frame != target || view.transform != .identity else {
            scaleApplied = true
            return
        }

        // Guards against layoutSubviews -> applyScale -> layout -> applyScale.
        applyingScale = true
        view.transform = .identity          // the old mechanism, cleared
        if animated {
            UIView.animate(withDuration: 0.2) { view.frame = target }
        } else {
            view.frame = target
        }
        applyingScale = false
        scaleApplied = true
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
        // Formats that used to play through AVFoundation got VideoToolbox
        // decoding for free. Now that everything runs on libvlc, ask for
        // hardware decoding explicitly rather than falling back to software,
        // which drops frames on high-bitrate material. "any" lets libvlc choose
        // and fall back on its own where a codec is unsupported.
        media.addOption(":avcodec-hw=any")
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

    /// Estimates how far into the file libvlc has read.
    ///
    /// libvlc exposes no buffered time range, so this reads its demuxer byte
    /// counter and scales it against the file size from the WebDAV listing.
    /// It is an estimate: the stream is read sequentially from the last seek,
    /// so the figure is read-ahead, not "downloaded and kept". Accessed
    /// through KVC because the statistics type has changed shape across
    /// VLCKit releases; an unavailable counter just hides the band.
    private func updateBuffered() {
        guard let fileSize, fileSize > 0, let media = player.media else {
            bufferedFraction = 0
            return
        }
        guard let stats = (media as NSObject).value(forKey: "statistics") else {
            bufferedFraction = 0
            return
        }

        var bytes: Double?
        if let dictionary = stats as? [String: Any] {
            bytes = (dictionary["demuxReadBytes"] as? NSNumber)?.doubleValue
                 ?? (dictionary["readBytes"] as? NSNumber)?.doubleValue
        } else if let object = stats as? NSObject {
            bytes = (object.value(forKey: "demuxReadBytes") as? NSNumber)?.doubleValue
                 ?? (object.value(forKey: "readBytes") as? NSNumber)?.doubleValue
        }

        guard let bytes, bytes > 0 else {
            bufferedFraction = 0
            return
        }
        let fraction = min(1, bytes / Double(fileSize))
        // Never show the band behind the playhead; after a seek the counter
        // trails the position and the band would look wrong.
        bufferedFraction = max(fraction, progress)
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
        updateBuffered()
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
