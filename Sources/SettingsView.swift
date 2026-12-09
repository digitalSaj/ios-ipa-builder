import SwiftUI

struct SettingsView: View {
    @Environment(\.dismiss) private var dismiss
    @AppStorage(SubtitleSize.storageKey) private var subtitleSize: SubtitleSize = .small
    @AppStorage(VideoScaleMode.storageKey) private var scaleMode: VideoScaleMode = .fill
    @AppStorage(SortOrder.storageKey) private var sortOrder: SortOrder = .nameAZ
    @AppStorage(PreferredLanguage.audioKey) private var preferredAudio: PreferredLanguage = .english
    @AppStorage(PreferredLanguage.subtitleKey) private var preferredSubtitle: PreferredLanguage = .english

    private var version: String {
        let v = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "?"
        let b = Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "?"
        return "\(v) (\(b))"
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Picker("Audio language", selection: $preferredAudio) {
                        ForEach(PreferredLanguage.audioCases) { lang in
                            Text(lang.label).tag(lang)
                        }
                    }
                } header: {
                    Text("Audio")
                } footer: {
                    Text("When a video starts, the first audio track in this language is selected. Falls back to the file's own default when no track matches.")
                }

                Section {
                    Picker("Subtitle language", selection: $preferredSubtitle) {
                        ForEach(PreferredLanguage.allCases) { lang in
                            Text(lang.label).tag(lang)
                        }
                    }

                    Picker("Subtitle size", selection: $subtitleSize) {
                        ForEach(SubtitleSize.allCases) { size in
                            VStack(alignment: .leading) {
                                Text(size.label)
                                Text(size.detail).font(.caption).foregroundStyle(.secondary)
                            }
                            .tag(size)
                        }
                    }
                } header: {
                    Text("Subtitles")
                } footer: {
                    Text("Choose Off to start with subtitles disabled. Size is a percentage of VLC's own default, so Normal is exactly what VLC would render. Changing it mid-playback reloads the video at your current position, which pauses for a moment.")
                }

                Section {
                    Picker("Default scaling", selection: $scaleMode) {
                        ForEach(VideoScaleMode.allCases) { mode in
                            Label(mode.label, systemImage: mode.symbol).tag(mode)
                        }
                    }
                } header: {
                    Text("Video")
                } footer: {
                    Text("Pinch out in the player to fill the screen, pinch in to show the whole frame. Double-tap the left or right half to skip 10 seconds.")
                }

                Section("Browsing") {
                    Picker("Sort folders by", selection: $sortOrder) {
                        ForEach(SortOrder.allCases) { order in
                            Label(order.label, systemImage: order.symbol).tag(order)
                        }
                    }
                }

                Section {
                    LabeledContent("Version", value: version)
                    LabeledContent("Playback", value: "AVFoundation + libvlc")
                }
            }
            .navigationTitle("Settings")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
    }
}
