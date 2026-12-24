import SwiftUI

/// Two tabs: downloading, and the downloaded files.
struct ContentView: View {
    @AppStorage("kawaii") private var kawaii = true
    @State private var tab = 0

    var body: some View {
        let words = Words(kawaii: kawaii)
        TabView(selection: $tab) {
            DownloadScreen()
                .tabItem { Label(words.tabDownload, systemImage: "arrow.down.circle.fill") }
                .tag(0)
            LibraryView()
                .tabItem { Label(words.tabLibrary, systemImage: "folder.fill") }
                .tag(1)
        }
        .toolbarBackground(.visible, for: .tabBar)
        .toolbarBackground(Theme.background, for: .tabBar)
        .tint(Theme.pink)
    }
}

/// The main screen: service tabs, a link field with a preview of the link, two pink buttons and
/// a pink progress bar, like the desktop window.
struct DownloadScreen: View {
    @EnvironmentObject private var manager: DownloadManager
    @ObservedObject private var instagram = InstagramSession.shared

    @AppStorage("kawaii") private var kawaii = true
    @AppStorage("quality") private var qualityValue = Quality.best.rawValue
    @AppStorage("saveToPhotos") private var saveToPhotos = false

    @State private var showLogin = false
    @FocusState private var linkFocused: Bool
    @Namespace private var tabHighlight

    private var words: Words { Words(kawaii: kawaii) }
    private var quality: Quality { Quality(rawValue: qualityValue) ?? .best }
    private var preview: LinkPreview? {
        if case .ready(let preview) = manager.preview { return preview }
        return nil
    }

    var body: some View {
        ZStack {
            Theme.background.ignoresSafeArea()
                .onTapGesture { linkFocused = false }

            ScrollView {
                VStack(spacing: 16) {
                    topBar
                    tabs
                    Text(words.header(manager.service))
                        .font(Theme.font(28, .bold))
                        .foregroundStyle(Theme.pink)
                        .contentTransition(.opacity)
                        .padding(.top, 2)
                    linkField
                    if manager.preview != .none {
                        PreviewCard(state: manager.preview, words: words)
                            .transition(.opacity.combined(with: .move(edge: .top)))
                    }
                    buttons
                    options
                    if manager.service == .instagram {
                        instagramRow
                            .transition(.opacity.combined(with: .move(edge: .top)))
                    }
                    statusArea
                    footer
                }
                .padding(.horizontal, 20)
                .padding(.vertical, 8)
                .animation(.spring(response: 0.35, dampingFraction: 0.85), value: manager.preview)
                .animation(.spring(response: 0.35, dampingFraction: 0.85), value: manager.service)
                .animation(.easeInOut(duration: 0.25), value: kawaii)
            }
            .scrollDismissesKeyboard(.interactively)
        }
        .sheet(isPresented: $showLogin) { InstagramLoginView() }
        .task { await manager.loadEngineInfo() }
    }

    // MARK: - Parts

    private var topBar: some View {
        HStack {
            Text("myawloader")
                .font(Theme.font(13, .semibold))
                .foregroundStyle(Theme.muted)
            Spacer()
            KawaiiSwitch(kawaii: $kawaii)
        }
    }

    private var tabs: some View {
        HStack(spacing: 6) {
            ForEach(Service.allCases) { service in
                let selected = manager.service == service
                Button {
                    Haptics.tap()
                    manager.service = service
                } label: {
                    Text(service.label)
                        .font(Theme.font(14, .semibold))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 9)
                        .foregroundStyle(selected ? Theme.pinkText : Theme.text)
                        .background {
                            if selected {
                                Capsule().fill(Theme.pink)
                                    .matchedGeometryEffect(id: "tab", in: tabHighlight)
                            } else {
                                Capsule().fill(Theme.field)
                            }
                        }
                }
                .buttonStyle(.plain)
            }
        }
    }

    private var linkField: some View {
        HStack(spacing: 8) {
            TextField("", text: $manager.link,
                      prompt: Text(words.placeholder(manager.service)).foregroundColor(Theme.muted))
                .font(Theme.font(16))
                .foregroundStyle(Theme.text)
                .keyboardType(.URL)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .submitLabel(.go)
                .focused($linkFocused)
                .onSubmit { download(audio: false) }
                .onChange(of: manager.link) { value in
                    if let detected = Service.detect(value), detected != manager.service {
                        manager.service = detected
                    }
                }
            if !manager.link.isEmpty {
                Button { manager.link = "" } label: {
                    Image(systemName: "xmark.circle.fill").foregroundStyle(Theme.muted)
                }
                .buttonStyle(.plain)
                .transition(.scale.combined(with: .opacity))
            }
            PasteButton(payloadType: String.self) { strings in
                guard let text = strings.first else { return }
                Task { @MainActor in manager.paste(text) }
            }
            .labelStyle(.iconOnly)
            .buttonBorderShape(.capsule)
            .tint(Theme.pink)
        }
        .padding(.leading, 14)
        .padding(.trailing, 6)
        .padding(.vertical, 6)
        .background(Theme.field, in: RoundedRectangle(cornerRadius: 14))
        .overlay(RoundedRectangle(cornerRadius: 14).stroke(linkFocused ? Theme.pink.opacity(0.6) : Theme.fieldBorder))
        .animation(.easeOut(duration: 0.15), value: manager.link.isEmpty)
        .animation(.easeOut(duration: 0.2), value: linkFocused)
        .disabled(manager.isBusy)
    }

    private var buttons: some View {
        HStack(spacing: 12) {
            PinkButton(title: words.downloadAudio, caption: PreviewText.audio(preview), enabled: !manager.isBusy) {
                download(audio: true)
            }
            PinkButton(title: words.downloadVideo, caption: PreviewText.video(preview, quality: quality, words: words),
                       enabled: !manager.isBusy) {
                download(audio: false)
            }
        }
        .animation(.easeOut(duration: 0.2), value: preview)
    }

    private var options: some View {
        VStack(spacing: 10) {
            HStack {
                Text(words.qualityTitle)
                    .foregroundStyle(Theme.muted)
                Spacer()
                Menu {
                    Picker(words.qualityTitle, selection: $qualityValue) {
                        ForEach(Quality.allCases) { choice in
                            Text(PreviewText.menuLabel(preview, quality: choice, words: words)).tag(choice.rawValue)
                        }
                    }
                } label: {
                    HStack(spacing: 4) {
                        Text(words.qualityLabel(quality))
                        Image(systemName: "chevron.up.chevron.down").font(.system(size: 11))
                    }
                    .foregroundStyle(Theme.pink)
                }
            }
            Toggle(isOn: $saveToPhotos) {
                Text(words.saveToPhotos)
                    .foregroundStyle(Theme.muted)
            }
            .tint(Theme.pink)
        }
        .font(Theme.font(15))
        .disabled(manager.isBusy)
    }

    private var instagramRow: some View {
        HStack {
            Text(instagram.isLoggedIn ? words.instagramLoggedIn : words.instagramLoggedOut)
                .foregroundStyle(instagram.isLoggedIn ? Theme.text : Theme.muted)
            Spacer()
            Button(instagram.isLoggedIn ? words.logOut : words.logIn) {
                if instagram.isLoggedIn {
                    Task { await instagram.logOut() }
                } else {
                    showLogin = true
                }
            }
            .foregroundStyle(Theme.pink)
        }
        .font(Theme.font(14))
        .disabled(manager.isBusy)
    }

    private var statusArea: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline) {
                Text(words.status(manager.status))
                    .font(Theme.font(16, .semibold))
                    .foregroundStyle(manager.status.isError ? Theme.error : Theme.text)
                    .fixedSize(horizontal: false, vertical: true)
                    .contentTransition(.opacity)
                Spacer()
                if manager.isBusy {
                    Button(words.cancel) { manager.cancel() }
                        .font(Theme.font(14, .semibold))
                        .foregroundStyle(Theme.pink)
                        .transition(.scale(scale: 0.8).combined(with: .opacity))
                }
            }
            HStack(spacing: 10) {
                PinkProgressBar(fraction: manager.percent / 100, active: manager.isBusy)
                Text("\(Int(manager.percent.rounded()))%")
                    .font(Theme.font(14, .semibold).monospacedDigit())
                    .foregroundStyle(Theme.text)
                    .contentTransition(.numericText())
                    .frame(width: 48, alignment: .trailing)
            }
            if !manager.detail.isEmpty {
                Text(manager.detail)
                    .font(Theme.font(13))
                    .foregroundStyle(Theme.muted)
                    .fixedSize(horizontal: false, vertical: true)
                    .transition(.opacity)
            }
            if !manager.lastFiles.isEmpty && !manager.isBusy {
                ShareLink(items: manager.lastFiles) {
                    Label(words.share, systemImage: "square.and.arrow.up")
                        .font(Theme.font(14, .semibold))
                }
                .tint(Theme.pink)
                .padding(.top, 2)
                .transition(.opacity.combined(with: .move(edge: .bottom)))
            }
        }
        .padding(16)
        .background(Theme.field, in: RoundedRectangle(cornerRadius: 16))
        .animation(.easeOut(duration: 0.25), value: manager.isBusy)
        .animation(.easeOut(duration: 0.2), value: manager.status)
        .animation(.easeOut(duration: 0.2), value: manager.detail)
        .animation(.easeOut(duration: 0.2), value: manager.percent)
    }

    private var footer: some View {
        VStack(spacing: 8) {
            Button {
                openFilesApp()
            } label: {
                Text(words.filesHint)
                    .font(Theme.font(13))
                    .foregroundStyle(Theme.muted)
            }
            .buttonStyle(.plain)
            ResignTimerView()
            engineLine
                .font(Theme.font(12))
                .animation(.easeOut(duration: 0.2), value: manager.engineNote)
        }
        .padding(.top, 8)
    }

    @ViewBuilder
    private var engineLine: some View {
        switch manager.engineNote {
        case .working(let stage, let percent):
            Text(words.updateStage(stage) + (percent > 0 ? " \(Int(percent))%" : ""))
                .foregroundStyle(Theme.pink)
                .shimmering()
                .transition(.opacity)
        case .updated(let version):
            Text(words.updated(version))
                .foregroundStyle(Theme.pink)
                .multilineTextAlignment(.center)
                .transition(.opacity)
        case .upToDate(let version):
            Text(words.upToDate(version))
                .foregroundStyle(Theme.muted)
                .transition(.opacity)
        case .failed(let message):
            VStack(spacing: 4) {
                Text(words.updateFailed(message))
                    .foregroundStyle(Theme.error)
                    .multilineTextAlignment(.center)
                updateButton
            }
            .transition(.opacity)
        case nil:
            if !manager.engineVersion.isEmpty {
                HStack(spacing: 6) {
                    Text(words.engineLine(manager.engineVersion))
                        .foregroundStyle(Theme.muted.opacity(0.8))
                    updateButton
                }
                .transition(.opacity)
            }
        }
    }

    private var updateButton: some View {
        Button(words.updateButton) {
            Haptics.tap()
            manager.updateEngine()
        }
        .foregroundStyle(Theme.pink)
        .disabled(manager.isBusy || manager.isUpdatingEngine)
    }

    // MARK: - Actions

    private func download(audio: Bool) {
        linkFocused = false
        Haptics.tap()
        manager.start(audioOnly: audio, quality: quality, saveToPhotos: saveToPhotos)
    }

    /// Opens the app's folder in the Files app.
    private func openFilesApp() {
        let path = DownloadManager.documents.path
        if let url = URL(string: "shareddocuments://" + path) {
            UIApplication.shared.open(url)
        }
    }
}

// MARK: - Kawaii switch

/// The switch in the corner: "UwU" for cute texts, "Aa" for plain ones.
struct KawaiiSwitch: View {
    @Binding var kawaii: Bool
    @Namespace private var highlight

    var body: some View {
        Button {
            Haptics.tap()
            withAnimation(.spring(response: 0.3, dampingFraction: 0.8)) { kawaii.toggle() }
            Signing.scheduleReminders()  // the reminders' texts follow the switch
        } label: {
            HStack(spacing: 0) {
                segment("UwU", on: kawaii)
                segment("Aa", on: !kawaii)
            }
            .padding(3)
            .background(Theme.field, in: Capsule())
            .overlay(Capsule().stroke(Theme.fieldBorder))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(kawaii ? "Няшный текст включён" : "Няшный текст выключен")
    }

    private func segment(_ title: String, on: Bool) -> some View {
        Text(title)
            .font(Theme.font(12, .bold))
            .foregroundStyle(on ? Theme.pinkText : Theme.muted)
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .background {
                if on {
                    Capsule().fill(Theme.pink).matchedGeometryEffect(id: "on", in: highlight)
                }
            }
    }
}

// MARK: - Pink controls

struct PinkButton: View {
    let title: String
    var caption: String?
    let enabled: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(spacing: 2) {
                Text(title)
                    .font(Theme.font(16, .bold))
                if let caption {
                    Text(caption)
                        .font(Theme.font(11, .semibold))
                        .opacity(0.7)
                        .transition(.opacity)
                }
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, caption == nil ? 15 : 9)
        }
        .buttonStyle(PinkButtonStyle(enabled: enabled))
        .disabled(!enabled)
    }
}

private struct PinkButtonStyle: ButtonStyle {
    let enabled: Bool

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .foregroundStyle(enabled ? Theme.pinkText : Theme.muted)
            .background(enabled ? (configuration.isPressed ? Theme.pinkPressed : Theme.pink) : Theme.pinkDisabled,
                        in: Capsule())
            .scaleEffect(configuration.isPressed ? 0.96 : 1)
            .animation(.spring(response: 0.25, dampingFraction: 0.6), value: configuration.isPressed)
            .animation(.easeOut(duration: 0.2), value: enabled)
    }
}

/// The pink bar. While downloading a light runs along the filled part; before there's any
/// percentage (looking up the video), a short pink piece slides back and forth.
struct PinkProgressBar: View {
    let fraction: Double
    var active = false

    @State private var slide = false

    var body: some View {
        GeometryReader { geometry in
            let width = geometry.size.width
            ZStack(alignment: .leading) {
                Capsule().fill(Theme.track)
                if fraction > 0 {
                    Capsule()
                        .fill(Theme.pink)
                        .frame(width: max(10, width * min(fraction, 1)))
                        .shimmering(active: active, duration: 1.4)
                } else if active {
                    Capsule()
                        .fill(Theme.pink.opacity(0.8))
                        .frame(width: width * 0.25)
                        .offset(x: slide ? width * 0.75 : 0)
                        .onAppear {
                            slide = false
                            withAnimation(.easeInOut(duration: 0.9).repeatForever(autoreverses: true)) { slide = true }
                        }
                        .onDisappear { slide = false }
                }
            }
            .clipShape(Capsule())
        }
        .frame(height: 10)
        .animation(.easeOut(duration: 0.25), value: fraction)
    }
}
