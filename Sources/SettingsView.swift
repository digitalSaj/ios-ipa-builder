import SwiftUI

struct SettingsView: View {
    @Environment(\.dismiss) private var dismiss
    @AppStorage(SubtitleSize.storageKey) private var subtitleSize: SubtitleSize = .small
    @AppStorage(VideoScaleMode.storageKey) private var scaleMode: VideoScaleMode = .fill
    @AppStorage(SortOrder.storageKey) private var sortOrder: SortOrder = .nameAZ
    @AppStorage(PreferredLanguage.audioKey) private var preferredAudio: PreferredLanguage = .english
    @AppStorage(PreferredLanguage.subtitleKey) private var preferredSubtitle: PreferredLanguage = .english
    @AppStorage("showAllFiles") private var showAllFiles = false
    @AppStorage("showArtwork") private var showArtwork = true
    @AppStorage(BrowseLayout.storageKey) private var layout: BrowseLayout = .list
    @AppStorage(ResumeBehavior.storageKey) private var resumeBehavior: ResumeBehavior = .ask
    @AppStorage("autoPlayNext") private var autoPlayNext = true
    @AppStorage("hideWatched") private var hideWatched = false
    @AppStorage("tmdbAPIKey") private var tmdbKey = ""

    private var version: String {
        let v = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "?"
        let b = Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "?"
        return "\(v) (\(b))"
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Picker("When reopening a video", selection: $resumeBehavior) {
                        ForEach(ResumeBehavior.allCases) { b in
                            Text(b.label).tag(b)
                        }
                    }
                    .pickerStyle(.inline)
                    Toggle("Auto-play next", isOn: $autoPlayNext)
                } header: {
                    Text("Playback")
                } footer: {
                    Text("Positions are saved per file, so each episode is tracked separately. Anything past 95% counts as watched. Auto-play continues to the next item in the same folder, in the order shown.")
                }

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
                    Text("Choose Off to start with subtitles disabled. Size is relative to the video height, matching VLC's own scale — Normal is VLC's default, which renders large on a phone. Changes apply instantly, including mid-playback.")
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

                Section {
                    Picker("Sort folders by", selection: $sortOrder) {
                        ForEach(SortOrder.allCases) { order in
                            Label(order.label, systemImage: order.symbol).tag(order)
                        }
                    }
                    Picker("Layout", selection: $layout) {
                        ForEach(BrowseLayout.allCases) { l in
                            Label(l.label, systemImage: l.symbol).tag(l)
                        }
                    }
                    Toggle("Show non-media files", isOn: $showAllFiles)
                    Toggle("Hide watched", isOn: $hideWatched)
                } header: {
                    Text("Browsing")
                } footer: {
                    Text("Folders are always shown. With this off, only video and audio files are listed.")
                }

                Section {
                    Toggle("Show poster art", isOn: $showArtwork)
                    if showArtwork {
                        HStack {
                            Text("TMDB API key")
                            Spacer()
                            SecureField("Optional", text: $tmdbKey)
                                .multilineTextAlignment(.trailing)
                                .textInputAutocapitalization(.never)
                                .autocorrectionDisabled()
                        }
                        Button("Clear artwork cache") {
                            Task { await ArtworkCache.shared.clearAll() }
                        }
                    }
                } header: {
                    Text("Artwork")
                } footer: {
                    Text("TV posters come from TVmaze, which is free and needs no account. Films need a free TMDB key — create one at themoviedb.org and paste it here. Folders show the poster of something inside once you have opened them, using only what is already cached. Posters are cached on device and refresh monthly.")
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
