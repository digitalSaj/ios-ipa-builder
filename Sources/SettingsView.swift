import SwiftUI

struct SettingsView: View {
    @Environment(\.dismiss) private var dismiss
    @AppStorage(SubtitleSize.storageKey) private var subtitleSize: SubtitleSize = .small
    @AppStorage(VideoScaleMode.storageKey) private var scaleMode: VideoScaleMode = .fill
    @AppStorage(SortOrder.storageKey) private var sortOrder: SortOrder = .nameAZ

    private var version: String {
        let v = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "?"
        let b = Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "?"
        return "\(v) (\(b))"
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Picker("Subtitle size", selection: $subtitleSize) {
                        ForEach(SubtitleSize.allCases) { size in
                            VStack(alignment: .leading) {
                                Text(size.label)
                                Text(size.detail).font(.caption).foregroundStyle(.secondary)
                            }
                            .tag(size)
                        }
                    }
                    .pickerStyle(.inline)
                } header: {
                    Text("Subtitles")
                } footer: {
                    Text("Sized relative to the video, so it looks the same on a 720p file and a 4K one. Applies immediately, including while something is playing.")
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
