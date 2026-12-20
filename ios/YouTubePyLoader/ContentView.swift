import SwiftUI

/// The one screen: service tabs, a link field, two pink buttons and a pink progress bar,
/// like the desktop window.
struct ContentView: View {
    @EnvironmentObject private var manager: DownloadManager
    @ObservedObject private var instagram = InstagramSession.shared

    @AppStorage("quality") private var qualityValue = Quality.best.rawValue
    @AppStorage("saveToPhotos") private var saveToPhotos = false

    @State private var showLogin = false
    @State private var engineVersion = ""
    @FocusState private var linkFocused: Bool

    private var quality: Quality { Quality(rawValue: qualityValue) ?? .best }

    var body: some View {
        ZStack {
            Theme.background.ignoresSafeArea()
                .onTapGesture { linkFocused = false }

            ScrollView {
                VStack(spacing: 18) {
                    tabs
                    Text(manager.service.header)
                        .font(Theme.font(28, .bold))
                        .foregroundStyle(Theme.pink)
                        .padding(.top, 6)
                    linkField
                    buttons
                    options
                    if manager.service == .instagram { instagramRow }
                    statusArea
                    footer
                }
                .padding(.horizontal, 20)
                .padding(.vertical, 12)
            }
            .scrollDismissesKeyboard(.interactively)
        }
        .sheet(isPresented: $showLogin) { InstagramLoginView() }
        .task { engineVersion = await PythonEngine.shared.engineVersion() }
    }

    // MARK: - Parts

    private var tabs: some View {
        HStack(spacing: 6) {
            ForEach(Service.allCases) { service in
                let selected = manager.service == service
                Button {
                    withAnimation(.easeOut(duration: 0.15)) { manager.service = service }
                } label: {
                    Text(service.label)
                        .font(Theme.font(14, .semibold))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 9)
                        .background(selected ? Theme.pink : Theme.field, in: Capsule())
                        .foregroundStyle(selected ? Theme.pinkText : Theme.text)
                }
                .buttonStyle(.plain)
            }
        }
    }

    private var linkField: some View {
        HStack(spacing: 8) {
            TextField("", text: $manager.link,
                      prompt: Text(manager.service.placeholder).foregroundColor(Theme.muted))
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
        .overlay(RoundedRectangle(cornerRadius: 14).stroke(Theme.fieldBorder))
        .disabled(manager.isBusy)
    }

    private var buttons: some View {
        HStack(spacing: 12) {
            PinkButton(title: "скачать аудио ♪", enabled: !manager.isBusy) { download(audio: true) }
            PinkButton(title: "скачать видео ▶", enabled: !manager.isBusy) { download(audio: false) }
        }
    }

    private var options: some View {
        VStack(spacing: 10) {
            HStack {
                Text("качество видео")
                    .foregroundStyle(Theme.muted)
                Spacer()
                Menu {
                    Picker("качество видео", selection: $qualityValue) {
                        ForEach(Quality.allCases) { Text($0.label).tag($0.rawValue) }
                    }
                } label: {
                    HStack(spacing: 4) {
                        Text(quality.label)
                        Image(systemName: "chevron.up.chevron.down").font(.system(size: 11))
                    }
                    .foregroundStyle(Theme.pink)
                }
            }
            Toggle(isOn: $saveToPhotos) {
                Text("сохранять видео в Фото")
                    .foregroundStyle(Theme.muted)
            }
            .tint(Theme.pink)
        }
        .font(Theme.font(15))
        .disabled(manager.isBusy)
    }

    private var instagramRow: some View {
        HStack {
            Text(instagram.isLoggedIn ? "вход в Instagram выполнен ✓" : "без входа часть видео недоступна")
                .foregroundStyle(instagram.isLoggedIn ? Theme.text : Theme.muted)
            Spacer()
            Button(instagram.isLoggedIn ? "выйти" : "войти ✧") {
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
                Text(manager.status)
                    .font(Theme.font(16, .semibold))
                    .foregroundStyle(manager.statusIsError ? Theme.error : Theme.text)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer()
                if manager.isBusy {
                    Button("✕ отмена") { manager.cancel() }
                        .font(Theme.font(14, .semibold))
                        .foregroundStyle(Theme.pink)
                }
            }
            HStack(spacing: 10) {
                PinkProgressBar(fraction: manager.percent / 100)
                Text("\(Int(manager.percent.rounded()))%")
                    .font(Theme.font(14, .semibold).monospacedDigit())
                    .foregroundStyle(Theme.text)
                    .frame(width: 44, alignment: .trailing)
            }
            if !manager.detail.isEmpty {
                Text(manager.detail)
                    .font(Theme.font(13))
                    .foregroundStyle(Theme.muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if !manager.lastFiles.isEmpty && !manager.isBusy {
                ShareLink(items: manager.lastFiles) {
                    Label("поделиться / сохранить", systemImage: "square.and.arrow.up")
                        .font(Theme.font(14, .semibold))
                }
                .tint(Theme.pink)
                .padding(.top, 2)
            }
        }
        .padding(16)
        .background(Theme.field, in: RoundedRectangle(cornerRadius: 16))
        .animation(.easeOut(duration: 0.2), value: manager.isBusy)
    }

    private var footer: some View {
        VStack(spacing: 8) {
            Button {
                openFilesApp()
            } label: {
                Text("файлы: Файлы › На iPhone › pyloader ›")
                    .font(Theme.font(13))
                    .foregroundStyle(Theme.muted)
            }
            .buttonStyle(.plain)
            ResignTimerView()
            if !engineVersion.isEmpty {
                Text("yt-dlp \(engineVersion) ♡")
                    .font(Theme.font(11))
                    .foregroundStyle(Theme.muted.opacity(0.7))
            }
        }
        .padding(.top, 8)
    }

    // MARK: - Actions

    private func download(audio: Bool) {
        linkFocused = false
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

// MARK: - Pink controls

struct PinkButton: View {
    let title: String
    let enabled: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(Theme.font(16, .bold))
                .frame(maxWidth: .infinity)
                .padding(.vertical, 15)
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
            .scaleEffect(configuration.isPressed ? 0.97 : 1)
            .animation(.easeOut(duration: 0.1), value: configuration.isPressed)
    }
}

struct PinkProgressBar: View {
    let fraction: Double

    var body: some View {
        GeometryReader { geometry in
            ZStack(alignment: .leading) {
                Capsule().fill(Theme.track)
                if fraction > 0 {
                    Capsule()
                        .fill(Theme.pink)
                        .frame(width: max(10, geometry.size.width * min(fraction, 1)))
                }
            }
        }
        .frame(height: 10)
        .animation(.easeOut(duration: 0.25), value: fraction)
    }
}
