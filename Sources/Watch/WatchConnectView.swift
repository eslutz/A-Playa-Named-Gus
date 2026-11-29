import JellyfinAPI
import SwiftUI

struct WatchConnectView: View {
    @Environment(AppModel.self) private var appModel
    @State private var receiver = WatchCredentialReceiver.shared
    @State private var urlText = ""
    @State private var isConnecting = false
    @State private var errorMessage: String?
    @State private var server: ServerConnection?
    @State private var link: Link?

    private struct Link: Identifiable {
        let offer: WatchLinkOffer
        var id: UUID {
            offer.id
        }
    }

    var body: some View {
        List {
            if let offer = receiver.offer {
                Section {
                    Button {
                        link = Link(offer: offer)
                    } label: {
                        Label("Link with iPhone", systemImage: "iphone.and.arrow.forward")
                    }
                    .disabled(isConnecting)
                } footer: {
                    Text("Approve the sign-in in Gus on your paired iPhone.")
                }
            }

            Section("Connect to Jellyfin") {
                if let recovery = appModel.reauthentication {
                    Text("Sign in again as \(recovery.user.name). Your saved content is preserved.")
                        .font(.footnote)
                }
                TextField("Server Address", text: $urlText)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()

                if let errorMessage {
                    Text(errorMessage).font(.footnote).foregroundStyle(.red)
                }

                Button {
                    connect()
                } label: {
                    if isConnecting {
                        ProgressView()
                    } else {
                        Text("Connect")
                    }
                }
                .disabled(urlText.trimmingCharacters(in: .whitespaces).isEmpty || isConnecting)
            }
        }
        .navigationDestination(item: $server) { server in
            WatchSignInView(server: server)
        }
        .sheet(item: $link) { link in
            WatchPhoneApprovalView(offer: link.offer)
        }
        .task(id: appModel.reauthentication) {
            if urlText.isEmpty, let recovery = appModel.reauthentication {
                urlText = recovery.server.url.absoluteString
            }
        }
    }

    private func connect() {
        guard !isConnecting else { return }
        errorMessage = nil
        isConnecting = true
        Task {
            defer { isConnecting = false }
            do {
                server = try await appModel.connect(to: urlText)
            } catch {
                guard !GusError(from: error).isCancellation else { return }
                errorMessage = error.localizedDescription
            }
        }
    }
}

private struct WatchPhoneApprovalView: View {
    @Environment(AppModel.self) private var appModel
    @Environment(\.dismiss) private var dismiss
    @State private var receiver = WatchCredentialReceiver.shared
    @State private var quickConnect: QuickConnectStore?
    @State private var pendingRequest: WatchLinkRequest?
    @State private var attempt = 0
    @State private var errorMessage: String?

    let offer: WatchLinkOffer

    var body: some View {
        NavigationStack {
            List {
                if let errorMessage {
                    failure(errorMessage)
                } else if case let .polling(code) = quickConnect?.state {
                    Text(code).font(.title2.monospacedDigit()).speechSpellsOutCharacters()
                    Text("Match this code in Gus on your iPhone and tap Approve.")
                        .font(.footnote)
                } else if case let .failed(message) = quickConnect?.state {
                    failure(message)
                } else {
                    ProgressView("Connecting…")
                }

                Button("Cancel", role: .cancel) { dismiss() }
            }
            .navigationTitle("Link with iPhone")
        }
        .task(id: attempt) {
            await requestApproval()
        }
        .task(id: pendingRequest?.id) {
            guard pendingRequest != nil else { return }
            try? await Task.sleep(for: .seconds(WatchLinkRequest.lifetime))
            guard !Task.isCancelled else { return }
            cancelApproval()
            errorMessage = String(localized: "The Quick Connect code expired. Try again.")
        }
        .onChange(of: quickConnect?.state) { _, state in
            guard case let .polling(code) = state, pendingRequest == nil else { return }
            sendRequest(code: code)
        }
        .onChange(of: receiver.offer) {
            guard receiver.offer != offer else { return }
            cancelApproval()
            errorMessage = String(localized: "The iPhone account changed. Start a new request.")
        }
        .onDisappear { cancelApproval() }
    }

    @ViewBuilder
    private func failure(_ message: String) -> some View {
        Text(message).foregroundStyle(.secondary)
        if receiver.offer == offer {
            Button("Try Again") {
                cancelApproval()
                errorMessage = nil
                attempt += 1
            }
        }
    }

    private func requestApproval() async {
        do {
            let client = JellyfinClientFactory.makeClient(url: offer.server.url)
            let response = try await client.send(Paths.getPublicSystemInfo)
            try Task.checkCancellation()
            guard receiver.offer == offer,
                  (response.value.id ?? offer.server.url.absoluteString) == offer.server.id
            else {
                throw AppModel.ConnectError.authenticationFailed
            }

            let store = QuickConnectStore(server: offer.server) { server, secret in
                guard receiver.offer == offer else { throw GusError.cancelled }
                try await appModel.signIn(to: server, quickConnectSecret: secret, expectedUserID: offer.userID)
            }
            quickConnect = store
            await store.refreshAvailability()
            try Task.checkCancellation()
            guard receiver.offer == offer else { return }
            guard store.isAvailable else {
                errorMessage = String(localized: "Quick Connect is unavailable. Sign in directly on Apple Watch.")
                return
            }
            store.start()
        } catch {
            guard !GusError(from: error).isCancellation else { return }
            errorMessage = error.localizedDescription
        }
    }

    private func sendRequest(code: String) {
        let request = WatchLinkRequest(id: UUID(), offerID: offer.id, code: code, createdAt: Date())
        if receiver.send(request) {
            pendingRequest = request
        } else {
            errorMessage = String(localized: "The paired iPhone is unavailable. Sign in directly on Apple Watch or try again.")
            quickConnect?.cancel()
        }
    }

    private func cancelApproval() {
        quickConnect?.cancel()
        if var request = pendingRequest {
            request.isCancelled = true
            _ = receiver.send(request)
            pendingRequest = nil
        }
    }
}

/// Quick Connect first (display a code, approve elsewhere), credentials as fallback.
private struct WatchSignInView: View {
    @Environment(AppModel.self) private var appModel
    let server: ServerConnection

    @State private var quickConnect: QuickConnectStore?
    @State private var username = ""
    @State private var password = ""
    @State private var isSigningIn = false
    @State private var errorMessage: String?

    var body: some View {
        List {
            if let recovery = appModel.reauthentication, recovery.server.id == server.id {
                Text("Sign in again as \(recovery.user.name). Your saved content is preserved.")
                    .font(.footnote)
            }
            if let quickConnect, quickConnect.isAvailable {
                Section("Quick Connect") {
                    switch quickConnect.state {
                    case .idle:
                        Button("Get Code") {
                            quickConnect.start()
                        }
                    case .starting:
                        ProgressView()
                    case let .polling(code):
                        Text(code)
                            .font(.title2.monospacedDigit())
                            .speechSpellsOutCharacters()
                            .frame(maxWidth: .infinity)
                        Text("Approve this code in Jellyfin on another device.")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    case .signingIn:
                        ProgressView()
                    case .signedIn:
                        Label("Signed In", systemImage: "checkmark.circle")
                    case let .failed(message):
                        Text(message)
                            .font(.footnote)
                            .foregroundStyle(.red) // watchOS has no UIColor.systemRed; .red is the platform-correct semantic color
                        Button("Try Again") {
                            quickConnect.start()
                        }
                    }
                }
            }

            Section("Sign In") {
                TextField("Username", text: $username)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                SecureField("Password", text: $password)
                if let errorMessage {
                    Text(errorMessage)
                        .font(.footnote)
                        .foregroundStyle(.red) // watchOS has no UIColor.systemRed; .red is the platform-correct semantic color
                }
                Button {
                    signIn()
                } label: {
                    if isSigningIn {
                        ProgressView()
                    } else {
                        Text("Sign In")
                    }
                }
                .disabled(username.isEmpty || isSigningIn)
            }
        }
        .navigationTitle(server.name)
        .task {
            if username.isEmpty, let recovery = appModel.reauthentication, recovery.server.id == server.id {
                username = recovery.user.name
            }
            if quickConnect == nil {
                quickConnect = QuickConnectStore(server: server, appModel: appModel)
            }
            await quickConnect?.refreshAvailability()
        }
        .onDisappear {
            quickConnect?.cancel()
        }
    }

    private func signIn() {
        guard !isSigningIn else { return }
        errorMessage = nil
        isSigningIn = true
        Task {
            defer { isSigningIn = false }
            do {
                try await appModel.signIn(to: server, username: username, password: password)
            } catch {
                guard !GusError(from: error).isCancellation else { return }
                errorMessage = error.localizedDescription
            }
        }
    }
}
