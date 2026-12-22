import SwiftUI

/// The lyrics column. Used in the main window and in the lock screen player.
struct LyricsPanelView: View {
    enum Style { case window, lockScreen }

    @Environment(MacAppModel.self) private var model
    var style: Style = .window
    @State private var hoveredLine: Int?

    private var fontSize: CGFloat { style == .lockScreen ? 23 : 17 }
    private var horizontalPadding: CGFloat { style == .lockScreen ? 26 : 18 }
    private var activeLineID: Int? { model.lyrics.currentLineIndex(at: model.elapsedTime) }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            header
            content
        }
        .padding(.horizontal, horizontalPadding)
        .padding(.top, 16)
        .padding(.bottom, 10)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 26, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 26, style: .continuous).stroke(.white.opacity(0.10), lineWidth: 1))
        .environment(\.colorScheme, .dark)
    }

    private var header: some View {
        HStack(spacing: 8) {
            Image(systemName: "quote.bubble.fill")
                .font(.caption)
                .foregroundStyle(.white.opacity(0.7))
            Text("LYRICS")
                .font(.caption2.weight(.bold))
                .tracking(2)
                .foregroundStyle(.white.opacity(0.65))
            if model.lyrics.status == .loading {
                ProgressView().controlSize(.mini).tint(.white.opacity(0.7))
            }
            Spacer()
            if model.lyrics.status == .found {
                Text("LRCLIB")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.white.opacity(0.4))
            }
            Button {
                withAnimation(.easeInOut(duration: 0.2)) { model.showsLyrics = false }
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 9, weight: .bold))
                    .foregroundStyle(.white.opacity(0.8))
                    .frame(width: 24, height: 24)
                    .background(.white.opacity(0.1), in: Circle())
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .help("Hide lyrics")
            .accessibilityLabel("Hide lyrics")
        }
    }

    @ViewBuilder private var content: some View {
        if model.displaysSelection {
            message(symbol: "text.bubble", title: "Lyrics", text: "Press play to load lyrics for this collection.")
        } else if model.lyrics.lines.isEmpty && model.lyrics.plainText.isEmpty {
            switch model.lyrics.status {
            case .loading:
                message(symbol: "text.bubble", title: "Finding lyrics…", text: "Looking up this song on LRCLIB.")
            case .failed:
                message(symbol: "wifi.exclamationmark", title: "Lyrics are offline", text: "Record Player could not reach LRCLIB.", showsRetry: true)
            case .notFound:
                message(symbol: "music.note", title: "No lyrics found", text: "LRCLIB has no lyrics for this song yet.", showsRetry: true)
            case .idle:
                message(symbol: "text.bubble", title: "Lyrics", text: model.isDemo ? "Connect Spotify in Settings to see lyrics for your songs." : "Start a song to see its lyrics here.")
            case .found:
                message(symbol: "music.note", title: "No lyrics found", text: "LRCLIB has no lyrics for this song yet.")
            }
        } else if model.lyrics.isSynced, !model.lyrics.lines.isEmpty {
            syncedLyrics
        } else {
            plainLyrics
        }
    }

    private var syncedLyrics: some View {
        let lines = model.lyrics.lines
        let active = activeLineID
        return ScrollViewReader { proxy in
            ScrollView(.vertical, showsIndicators: false) {
                LazyVStack(alignment: .leading, spacing: style == .lockScreen ? 8 : 3) {
                    ForEach(Array(lines.enumerated()), id: \.offset) { index, line in
                        Button {
                            model.seek(toTime: line.time)
                        } label: {
                            Text(line.text)
                                .font(.system(size: fontSize, weight: index == active ? .bold : .medium, design: .rounded))
                                .foregroundStyle(lineColour(for: index, active: active, hovered: hoveredLine == index))
                                .blur(radius: lineBlur(for: index, active: active, hovered: hoveredLine == index))
                                .multilineTextAlignment(.leading)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(.horizontal, 10)
                                .padding(.vertical, 5)
                                .background(
                                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                                        .fill(.white.opacity(hoveredLine == index ? 0.10 : 0))
                                )
                                .contentShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                        }
                        .buttonStyle(.plain)
                        .onHover { hovering in
                            if hovering {
                                hoveredLine = index
                            } else if hoveredLine == index {
                                hoveredLine = nil
                            }
                        }
                        .id(index)
                        .accessibilityLabel(line.text)
                        .accessibilityHint("Jumps to this line in the song")
                    }
                }
                .padding(.horizontal, -10)
                .padding(.top, 10)
                .padding(.bottom, style == .lockScreen ? 150 : 90)
                .animation(.easeInOut(duration: 0.25), value: active)
                .animation(.easeInOut(duration: 0.12), value: hoveredLine)
            }
            .onAppear { scroll(proxy, to: active, animated: false) }
            .onChange(of: active) { _, newValue in scroll(proxy, to: newValue, animated: true) }
            .onChange(of: lines.count) { _, _ in hoveredLine = nil }
            .onChange(of: model.currentTrack.id) { _, _ in
                hoveredLine = nil
                Task { @MainActor in
                    try? await Task.sleep(for: .milliseconds(80))
                    scroll(proxy, to: activeLineID, animated: false)
                }
            }
        }
    }

    private var plainLyrics: some View {
        ScrollView(.vertical, showsIndicators: false) {
            VStack(alignment: .leading, spacing: 10) {
                Text(model.lyrics.plainText)
                    .font(.system(size: fontSize - 1, weight: .medium, design: .rounded))
                    .foregroundStyle(.white.opacity(0.88))
                    .lineSpacing(5)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Text("Timed lyrics are not available for this song.")
                    .font(.caption)
                    .foregroundStyle(.white.opacity(0.45))
                    .padding(.top, 6)
            }
            .padding(.top, 8)
            .padding(.bottom, 20)
        }
    }

    private func message(symbol: String, title: String, text: String, showsRetry: Bool = false) -> some View {
        VStack(spacing: 10) {
            Image(systemName: symbol)
                .font(.title2)
                .foregroundStyle(.white.opacity(0.55))
            Text(title)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.white.opacity(0.92))
            Text(text)
                .font(.caption)
                .foregroundStyle(.white.opacity(0.55))
                .multilineTextAlignment(.center)
            if showsRetry {
                Button("Try Again") { model.retryLyrics() }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .tint(.white)
                    .padding(.top, 2)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(.horizontal, 12)
        .padding(.bottom, 24)
    }

    private func lineColour(for index: Int, active: Int?, hovered: Bool) -> Color {
        if index == active { return .white }
        if hovered { return .white.opacity(0.9) }
        guard let active else { return index == 0 ? .white : .white.opacity(0.55) }
        if index < active { return .white.opacity(0.32) }
        return .white.opacity(0.58)
    }

    private func lineBlur(for index: Int, active: Int?, hovered: Bool) -> CGFloat {
        if hovered { return 0 }
        guard let active else { return index > 1 ? 0.4 : 0 }
        let distance = abs(index - active)
        return distance <= 1 ? 0 : (distance == 2 ? 0.6 : 1.2)
    }

    private func scroll(_ proxy: ScrollViewProxy, to index: Int?, animated: Bool) {
        guard let index else { return }
        if animated {
            withAnimation(.easeInOut(duration: 0.35)) {
                proxy.scrollTo(index, anchor: .center)
            }
        } else {
            Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(90))
                proxy.scrollTo(index, anchor: .center)
            }
        }
    }
}
