import SwiftUI

/// Placeholder screen whose only job is to prove the build-and-sideload
/// chain works: if these values render on the device, the pipeline is sound.
struct ContentView: View {
    @State private var taps = 0

    private var buildInfo: [(String, String)] {
        let bundle = Bundle.main
        let device = UIDevice.current
        let screen = UIScreen.main.bounds
        return [
            ("Device model", device.model),
            ("System", "\(device.systemName) \(device.systemVersion)"),
            ("Screen", "\(Int(screen.width)) x \(Int(screen.height)) pt"),
            ("Scale", "@\(Int(UIScreen.main.scale))x"),
            ("Bundle ID", bundle.bundleIdentifier ?? "unknown"),
            ("Version", bundle.infoDictionary?["CFBundleShortVersionString"] as? String ?? "?"),
            ("Build", bundle.infoDictionary?["CFBundleVersion"] as? String ?? "?"),
        ]
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Pipeline works")
                            .font(.title2.bold())
                        Text("Built in CI, signed by Sideloadly, running on your phone.")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                    .padding(.vertical, 4)
                }

                Section("Runtime") {
                    ForEach(buildInfo, id: \.0) { label, value in
                        HStack {
                            Text(label)
                            Spacer()
                            Text(value)
                                .foregroundStyle(.secondary)
                                .multilineTextAlignment(.trailing)
                        }
                        .font(.callout)
                    }
                }

                Section("Interaction check") {
                    Button("Tapped \(taps) time\(taps == 1 ? "" : "s")") {
                        taps += 1
                    }
                }
            }
            .navigationTitle("Build Check")
        }
    }
}
