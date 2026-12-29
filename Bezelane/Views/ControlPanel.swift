import SwiftUI
import AppKit

private struct Cover: View {
    let track: NowPlaying?
    @State private var artwork: NSImage?

    var body: some View {
        Group {
            if let artwork {
                Image(nsImage: artwork).resizable().scaledToFill()
            } else {
                Image(systemName: track?.player.isBrowser == true ? "play.rectangle.fill" : "music.note")
                    .font(.system(size: 18, weight: .medium))
                    .foregroundStyle(Night.ice)
                    .frame(width: 40, height: 40)
                    .background(Night.slate)
            }
        }
        .frame(width: 40, height: 40)
        .clipShape(RoundedRectangle(cornerRadius: 9))
        .accessibilityHidden(true)
        .task(id: track?.artworkURL) {
            artwork = nil
            guard let track else { return }
            let data: Data?
            if let url = track.artworkURL {
                data = try? await URLSession.shared.data(from: url).0
            } else if track.player == .music {
                data = await Task.detached { track.musicArtwork() }.value
            } else { return }
            if !Task.isCancelled, let data { artwork = NSImage(data: data) }
        }
    }
}

struct ControlPanel: View {
    @State private var track: NowPlaying?
    @State private var mediaRefresh = 0
    @State private var battery = Battery.read()
    @State private var brightness = MacControls.brightness
    @State private var volume = MacControls.volume
    @State private var muted = MacControls.muted
    @State private var dragging = false
    @State private var playbackFailed = false

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Cover(track: track).id(track?.trackID)
                VStack(alignment: .leading, spacing: 2) {
                    Text(track?.title ?? "Playback").font(.system(size: 14, weight: .semibold))
                    Text(subtitle)
                        .font(.system(size: 11)).foregroundStyle(.white.opacity(0.72))
                }
                .lineLimit(1)
                .help([track?.title, subtitle].compactMap { $0 }.joined(separator: " — "))
                Spacer(minLength: 0)
                HStack(spacing: 3) {
                    transport(.previous, "backward.fill", "Previous track")
                    if let playing = track?.playing {
                        transport(.toggle, playing ? "pause.fill" : "play.fill", playing ? "Pause" : "Resume")
                    } else {
                        transport(.toggle, "playpause.fill", "Play or pause")
                    }
                    transport(.next, "forward.fill", "Next track")
                }
                .fixedSize()
            }
            .frame(height: 44)
            Spacer(minLength: 6)
            VStack(spacing: 6) {
                level("Brightness", "sun.max.fill", $brightness) { MacControls.brightness = $0 }
                level("Volume", muted == true ? "speaker.slash.fill" : "speaker.wave.2.fill", $volume) {
                    MacControls.volume = $0
                    if muted == true && $0 > 0 { setMute(false) }
                }
            }
            Spacer(minLength: 6)
            HStack(spacing: 7) {
                if let battery {
                    Image(systemName: battery.charging ? "battery.100percent.bolt" : "battery.\(min(4, battery.percent / 25) * 25)percent")
                        .foregroundStyle(Night.ice)
                    Text("\(battery.percent)%").monospacedDigit()
                    Text(battery.status).foregroundStyle(.white.opacity(0.8))
                } else {
                    Text("No battery detected")
                }
                Spacer()
                Button(muted == true ? "Unmute" : "Mute") { setMute(muted != true) }
                    .buttonStyle(.plain).disabled(muted == nil)
                    .padding(.horizontal, 10).frame(height: 25)
                    .background(Night.slate, in: Capsule())
            }
            .font(.system(size: 12, weight: .medium))
            .frame(height: 28)
        }
        .task(id: mediaRefresh) {
            while !Task.isCancelled {
                let preferred = track?.pid
                let item = await Task.detached { NowPlaying.current(preferred: preferred) }.value
                guard !Task.isCancelled else { return }
                if track != item { playbackFailed = false; track = item }
                try? await Task.sleep(for: .seconds(1))
            }
        }
        .task {
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(1))
                if Task.isCancelled { return }
                if !dragging {
                    brightness = MacControls.brightness
                    volume = MacControls.volume
                    muted = MacControls.muted
                }
                battery = Battery.read()
            }
        }
    }

    private var subtitle: String {
        if playbackFailed { return "Playback unavailable" }
        guard let track else { return MacControls.sendMedia == nil ? "Playback unavailable" : "System media" }
        return track.artist.isEmpty ? track.source : track.artist
    }

    private func setMute(_ state: Bool) {
        MacControls.muted = state
        muted = state
    }

    private func transport(_ command: MacControls.Playback, _ symbol: String, _ label: String) -> some View {
        Button {
            if let track, !track.player.isBrowser {
                Task {
                    let success = await Task.detached { track.send(command) }.value
                    playbackFailed = !success
                    mediaRefresh += 1
                }
            } else {
                playbackFailed = MacControls.sendMedia?(command.rawValue, nil) != true
                mediaRefresh += 1
            }
        } label: {
            Image(systemName: symbol)
                .font(.system(size: command == .toggle ? 16 : 13))
                .frame(width: 36, height: 36)
                .background(.white.opacity(command == .toggle ? 0.15 : 0), in: Circle())
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled((track == nil || track?.player.isBrowser == true) && MacControls.sendMedia == nil)
        .help(label).accessibilityLabel(label)
    }

    private func level(_ title: String, _ symbol: String, _ value: Binding<Float?>,
                       change: @escaping (Float) -> Void) -> some View {
        HStack(spacing: 9) {
            Image(systemName: symbol).frame(width: 18).foregroundStyle(Night.ice)
            Text(title).frame(width: 65, alignment: .leading)
            if let amount = value.wrappedValue {
                Slider(value: Binding(get: { value.wrappedValue ?? 0 }, set: {
                    value.wrappedValue = $0
                    change($0)
                }), in: 0...1, onEditingChanged: { dragging = $0 })
                .accessibilityLabel(title)
                Text("\(Int((amount * 100).rounded()))%").monospacedDigit().frame(width: 36, alignment: .trailing)
            } else {
                Spacer()
                Text("Unavailable").foregroundStyle(.secondary)
            }
        }
        .font(.system(size: 12, weight: .medium))
        .frame(height: 32)
    }
}
