import SwiftUI

struct ServerEditView: View {
    @EnvironmentObject private var store: ServerStore
    @Environment(\.dismiss) private var dismiss

    @State private var server: WebDAVServer
    @State private var password: String
    @State private var portText: String
    @State private var testState: TestState = .idle

    private let isExisting: Bool

    enum TestState: Equatable {
        case idle, testing, success(Int), failure(String)
    }

    init(server: WebDAVServer) {
        _server = State(initialValue: server)
        _password = State(initialValue: Keychain.get(server.id))
        _portText = State(initialValue: server.port.map(String.init) ?? "")
        isExisting = !server.host.isEmpty
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("Connection") {
                    Picker("Protocol", selection: $server.scheme) {
                        ForEach(URLScheme.allCases) { s in
                            Text(s.label).tag(s)
                        }
                    }
                    .pickerStyle(.segmented)

                    TextField("Host or IP", text: $server.host)
                        .textContentType(.URL)
                        .keyboardType(.URL)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()

                    TextField("Port (optional)", text: $portText)
                        .keyboardType(.numberPad)

                    TextField("Path", text: $server.basePath)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                }

                Section("Credentials") {
                    TextField("Username", text: $server.username)
                        .textContentType(.username)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    SecureField("Password", text: $password)
                        .textContentType(.password)
                }

                Section {
                    TextField("Display name (optional)", text: $server.name)
                    Toggle("Allow untrusted certificate", isOn: $server.allowUntrustedCertificate)
                } footer: {
                    if server.allowUntrustedCertificate {
                        Text("Certificate validation is skipped for this server. Only use this on a network you trust — it removes protection against interception.")
                    } else if server.scheme == .http {
                        Text("HTTP sends your password and video data unencrypted. Prefer HTTPS when the server supports it.")
                    } else {
                        Text("Enable this only if the server uses a self-signed certificate.")
                    }
                }

                Section {
                    Button {
                        Task { await test() }
                    } label: {
                        HStack {
                            if testState == .testing {
                                ProgressView().controlSize(.small)
                            } else {
                                Image(systemName: "bolt.horizontal.circle.fill")
                            }
                            Text("Test Connection")
                        }
                    }
                    .disabled(!server.isValid || testState == .testing)

                    switch testState {
                    case .success(let n):
                        Label("Connected — \(n) item\(n == 1 ? "" : "s") found",
                              systemImage: "checkmark.circle.fill")
                            .foregroundStyle(.green)
                            .font(.callout)
                    case .failure(let msg):
                        Label(msg, systemImage: "exclamationmark.triangle.fill")
                            .foregroundStyle(.orange)
                            .font(.callout)
                    default:
                        EmptyView()
                    }
                }
            }
            .navigationTitle(isExisting ? "Edit Server" : "Add Server")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        commitPort()
                        store.save(server, password: password)
                        dismiss()
                    }
                    .fontWeight(.semibold)
                    .disabled(!server.isValid)
                }
            }
        }
    }

    private func commitPort() {
        let trimmed = portText.trimmingCharacters(in: .whitespaces)
        server.port = trimmed.isEmpty ? nil : Int(trimmed)
    }

    private func test() async {
        commitPort()
        testState = .testing
        let client = WebDAVClient(server: server, password: password)
        do {
            let items = try await client.list()
            testState = .success(items.count)
        } catch {
            testState = .failure(error.localizedDescription)
        }
    }
}
