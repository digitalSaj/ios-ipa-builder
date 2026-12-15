import SwiftUI

/// Lets you correct or supply the title a file is matched to.
///
/// The choice is saved against the parsed artwork key, not the individual file,
/// so fixing one episode fixes the whole series at once.
struct MediaPickerView: View {
    let fileName: String

    @Environment(\.dismiss) private var dismiss
    @State private var query = ""
    @State private var results: [MediaMatch] = []
    @State private var searching = false
    @State private var searched = false

    private var queryKey: String { MediaNameParser.parse(fileName).queryKey }
    private var current: MediaMatch? { MatchOverrides.match(for: queryKey) }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    HStack {
                        TextField("Search title", text: $query)
                            .textInputAutocapitalization(.words)
                            .autocorrectionDisabled()
                            .onSubmit { Task { await run() } }
                        if searching { ProgressView().controlSize(.small) }
                    }
                    Button("Search") { Task { await run() } }
                        .disabled(query.trimmingCharacters(in: .whitespaces).count < 2)
                } header: {
                    Text("Match")
                } footer: {
                    Text("Detected from the filename as “\(MediaNameParser.parse(fileName).title)”. Applies to every file that resolves to the same title.")
                }

                if let current {
                    Section("Current choice") {
                        MatchRow(match: current, selected: true)
                        Button(role: .destructive) {
                            MatchOverrides.set(nil, for: queryKey)
                            dismiss()
                        } label: {
                            Label("Use automatic match", systemImage: "arrow.uturn.backward")
                        }
                    }
                }

                if !results.isEmpty {
                    Section("Results") {
                        ForEach(results) { match in
                            Button {
                                MatchOverrides.set(match, for: queryKey)
                                dismiss()
                            } label: {
                                MatchRow(match: match, selected: match.id == current?.id)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                } else if searched && !searching {
                    Section {
                        Text("No results. Try a shorter title — release names often include extra words.")
                            .font(.callout)
                            .foregroundStyle(.secondary)
                    }
                }
            }
            .navigationTitle("Choose Media")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
            }
            .task {
                if query.isEmpty {
                    query = MediaNameParser.parse(fileName).title
                    await run()
                }
            }
        }
    }

    private func run() async {
        searching = true
        results = await ArtworkService.shared.search(query)
        searching = false
        searched = true
    }
}

private struct MatchRow: View {
    let match: MediaMatch
    var selected = false

    @State private var image: UIImage?

    var body: some View {
        HStack(spacing: 12) {
            ZStack {
                if let image {
                    Image(uiImage: image).resizable().aspectRatio(contentMode: .fill)
                } else {
                    Color.secondary.opacity(0.15)
                    Image(systemName: "film")
                        .foregroundStyle(.secondary)
                }
            }
            .frame(width: 40, height: 58)
            .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))

            VStack(alignment: .leading, spacing: 3) {
                Text(match.title)
                    .font(.subheadline.weight(.medium))
                    .lineLimit(2)
                Text(match.subtitle)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }

            Spacer()

            if selected {
                Image(systemName: "checkmark.circle.fill")
                    .foregroundStyle(Theme.accent)
            }
        }
        .contentShape(Rectangle())
        .task(id: match.id) {
            image = await ArtworkService.shared.previewImage(match)
        }
    }
}
