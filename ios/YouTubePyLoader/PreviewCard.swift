import SwiftUI

/// What the link is, under the link field: a picture, the title and who uploaded it, so the user
/// sees it's the right video before pressing a button. While the engine looks, a shimmering
/// skeleton; if it couldn't tell, one quiet line (downloading may still work).
///
/// Place it like: `if manager.preview != .none { PreviewCard(state: manager.preview, words: words) }`
struct PreviewCard: View {
    let state: PreviewState
    let words: Words

    private static let thumbSize = CGSize(width: 112, height: 63)
    private static let corner: CGFloat = 14

    var body: some View {
        ZStack(alignment: .topLeading) {
            content
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .animation(.easeOut(duration: 0.25), value: state)
    }

    @ViewBuilder
    private var content: some View {
        switch state {
        case .none:
            EmptyView()
        case .loading:
            skeleton
                .transition(.opacity)
        case .ready(let preview):
            card(preview)
                .id(Self.identity(of: preview))  // another video crossfades too
                .transition(.opacity)
        case .failed(let kind):
            failure(kind)
                .transition(.opacity)
        }
    }

    // MARK: - Loading

    private var skeleton: some View {
        HStack(alignment: .top, spacing: 12) {
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(Theme.track)
                .frame(width: Self.thumbSize.width, height: Self.thumbSize.height)
                .shimmering()
            VStack(alignment: .leading, spacing: 8) {
                VStack(alignment: .leading, spacing: 7) {
                    Capsule()
                        .fill(Theme.track)
                        .frame(maxWidth: .infinity)
                        .frame(height: 11)
                    Capsule()
                        .fill(Theme.track)
                        .frame(width: 90, height: 9)
                }
                .shimmering()
                Text(words.probing)
                    .font(Theme.font(12))
                    .foregroundStyle(Theme.muted)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
            .padding(.top, 4)
            Spacer(minLength: 0)
        }
        .cardBackground(corner: Self.corner)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(words.probing))
    }

    // MARK: - Ready

    private func card(_ preview: LinkPreview) -> some View {
        HStack(alignment: .top, spacing: 12) {
            thumbnail(preview)
            VStack(alignment: .leading, spacing: 4) {
                Text(Self.title(of: preview))
                    .font(Theme.font(15, .semibold))
                    .foregroundStyle(Theme.text)
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
                if preview.playlist {
                    Text(words.playlist(preview.count))
                        .font(Theme.font(13, .medium))
                        .foregroundStyle(Theme.pink)
                        .lineLimit(1)
                } else if let uploader = preview.uploader, !uploader.isEmpty {
                    Text(uploader)
                        .font(Theme.font(13))
                        .foregroundStyle(Theme.muted)
                        .lineLimit(1)
                }
            }
            .padding(.top, 2)
            Spacer(minLength: 0)
        }
        .cardBackground(corner: Self.corner)
        .accessibilityElement(children: .combine)
    }

    private func thumbnail(_ preview: LinkPreview) -> some View {
        let url = preview.thumbnail.flatMap { URL(string: $0) }
        return Color.clear
            .frame(width: Self.thumbSize.width, height: Self.thumbSize.height)
            .overlay {
                if let url {
                    AsyncImage(url: url, transaction: Transaction(animation: .easeOut(duration: 0.3))) { phase in
                        switch phase {
                        case .success(let image):
                            image
                                .resizable()
                                .scaledToFill()
                                .transition(.opacity)
                        case .failure:
                            noPicture(playlist: preview.playlist)
                                .transition(.opacity)
                        case .empty:
                            Theme.track
                                .shimmering()
                        @unknown default:
                            Theme.track
                        }
                    }
                } else {
                    noPicture(playlist: preview.playlist)
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
            .overlay(alignment: .bottomTrailing) {
                if !preview.playlist, let duration = preview.duration, duration > 0 {
                    Text(DownloadManager.formatDuration(duration))
                        .font(Theme.font(11, .semibold))
                        .monospacedDigit()
                        .foregroundStyle(Color.white)
                        .padding(.horizontal, 5)
                        .padding(.vertical, 2)
                        .background(Color.black.opacity(0.7),
                                    in: RoundedRectangle(cornerRadius: 4, style: .continuous))
                        .padding(4)
                }
            }
            .accessibilityHidden(true)
    }

    private func noPicture(playlist: Bool) -> some View {
        ZStack {
            Theme.track
            Image(systemName: playlist ? "list.bullet.rectangle" : "play.rectangle")
                .font(.system(size: 20, weight: .regular))
                .foregroundStyle(Theme.muted)
        }
    }

    // MARK: - Failed

    /// Quiet on purpose: the link may be half-typed or just not a video page, and the
    /// download button still decides for real.
    private func failure(_ kind: String) -> some View {
        HStack(spacing: 6) {
            Image(systemName: "info.circle")
                .font(.system(size: 12))
            Text(words.error(kind))
                .font(Theme.font(13))
                .lineLimit(2)
                .multilineTextAlignment(.leading)
            Spacer(minLength: 0)
        }
        .foregroundStyle(Theme.muted)
        .padding(.horizontal, 4)
    }

    // MARK: - Helpers

    private static func title(of preview: LinkPreview) -> String {
        let title = preview.title.trimmingCharacters(in: .whitespacesAndNewlines)
        if !title.isEmpty { return title }
        return preview.uploader ?? "—"
    }

    private static func identity(of preview: LinkPreview) -> String {
        preview.title + "|" + (preview.thumbnail ?? "")
    }
}

private extension View {
    func cardBackground(corner: CGFloat) -> some View {
        padding(10)
            .background(Theme.field, in: RoundedRectangle(cornerRadius: corner, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: corner, style: .continuous)
                .stroke(Theme.fieldBorder, lineWidth: 1))
    }
}

// MARK: - Sizes next to the quality choices and on the buttons

/// Short texts made from the preview: "1080p · 45 МБ" on the video button, "12 МБ" on the
/// audio button, and the entries of the quality menu. All nil/plain when the preview
/// doesn't know (still loading, failed, or a playlist).
@MainActor
enum PreviewText {
    /// "1080p · 45 МБ", "1080p" if the size is unknown, nil if there's no such option.
    static func video(_ preview: LinkPreview?, quality: Quality, words: Words) -> String? {
        guard let option = preview?.option(for: quality) else { return nil }
        let parts = [option.height.map { "\($0)p" }, size(option.size)].compactMap { $0 }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    /// "12 МБ", nil if unknown.
    static func audio(_ preview: LinkPreview?) -> String? {
        size(preview?.audio?.size)
    }

    /// One entry of the quality menu: "лучшее ✧ (1080p · 45 МБ)", "720p · 20 МБ",
    /// "1080p → 720p · 20 МБ" when that height isn't there, or just the label.
    static func menuLabel(_ preview: LinkPreview?, quality: Quality, words: Words) -> String {
        let label = words.qualityLabel(quality)
        guard let option = preview?.option(for: quality) else { return label }

        if quality == .best {
            let details = [option.height.map { "\($0)p" }, size(option.size)].compactMap { $0 }
            return details.isEmpty ? label : "\(label) (\(details.joined(separator: " · ")))"
        }

        var text = label
        if let height = option.height, height != quality.rawValue {
            text += " → \(height)p"
        }
        if let sizeText = size(option.size) {
            text += " · " + sizeText
        }
        return text
    }

    private static func size(_ bytes: Int?) -> String? {
        guard let bytes, bytes > 0 else { return nil }
        return DownloadManager.formatSize(bytes)
    }
}
