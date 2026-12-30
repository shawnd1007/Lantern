import SwiftUI

/// Live streams use the same decoder, audio route, PiP and subtitle implementation as movies.
/// Channel URLs never enter the movie history, watch-progress or download paths.
@MainActor
struct PhoneLivePlayer: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var store = PhoneLiveStore.shared
    @State private var current: LanternStation
    @State private var player = MPVPlayerViewController()
    @State private var playing = false
    @State private var loading = true
    @State private var failed = false
    @State private var visible = true
    @State private var lastTouch = Date()
    @State private var started = Date()
    @State private var awake = false
    @State private var pausedAt: Date?
    @State private var program: String?
    let channels: [LanternStation]

    init(station: LanternStation, channels: [LanternStation]) {
        _current = State(initialValue: station)
        self.channels = channels
    }

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            PhoneLiveSurface(controller: player)
                .ignoresSafeArea()
                .contentShape(Rectangle())
                .onTapGesture {
                    lastTouch = Date()
                    visible.toggle()
                }
            if failed {
                VStack(spacing: 14) {
                    Text("This channel couldn’t start.").font(.headline)
                    Button("Retry", systemImage: "arrow.clockwise") { tune(current) }
                        .buttonStyle(.borderedProminent)
                }
                .padding().background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 16))
            } else if loading {
                ProgressView().controlSize(.large)
            }
            if visible || failed {
                controls
            }
        }
        .foregroundStyle(.white)
        .preferredColorScheme(.dark)
        .statusBarHidden()
        .onChange(of: store.profile) { _, _ in dismiss() }
        .onAppear {
            awake = UIApplication.shared.isIdleTimerDisabled
            UIApplication.shared.isIdleTimerDisabled = true
        }
        .onDisappear { UIApplication.shared.isIdleTimerDisabled = awake }
        .task {
            tune(current)
            while !Task.isCancelled {
                do { try await Task.sleep(for: .milliseconds(400)) }
                catch { return }
                player.refreshPlaybackState()
                playing = player.isPlayerPlaying
                loading = player.isPlayerLoading || !player.isFileLoaded
                failed = !player.currentErrorMessage.isEmpty || player.isPlayerEnded ||
                    (!player.isFileLoaded && Date().timeIntervalSince(started) > 35)
                program = store.guide.nowPlaying[current.id]?.title
                if playing && !failed && Date().timeIntervalSince(lastTouch) > 4 {
                    visible = false
                }
            }
        }
    }

    private var controls: some View {
        VStack {
            HStack {
                Button("Close", systemImage: "xmark.circle.fill") { dismiss() }
                VStack(alignment: .leading) {
                    Text(current.name).font(.headline)
                    if let program { Text(program).font(.subheadline).foregroundStyle(.secondary) }
                }.lineLimit(1)
                Spacer()
                if !player.audioTracks.isEmpty || !player.subtitleTracks.isEmpty {
                    Menu("Audio and subtitles", systemImage: "captions.bubble") {
                        Section("Audio") {
                            ForEach(player.audioTracks, id: \.id) { track in
                                Button(track.title) { player.selectAudio(track.id) }
                            }
                        }
                        Section("Subtitles") {
                            Button("Off") { player.selectSubtitle(-1) }
                            ForEach(player.subtitleTracks, id: \.id) { track in
                                Button(track.title) { player.selectSubtitle(track.id) }
                            }
                        }
                    }
                }
            }
            .padding().background(.black.opacity(0.62))
            Spacer()
            HStack(spacing: 38) {
                if channels.count > 1 {
                    Button("Previous channel", systemImage: "backward.end.fill") { step(-1) }
                }
                Button(playing ? "Pause" : "Play", systemImage: playing ? "pause.fill" : "play.fill") {
                    lastTouch = Date()
                    if playing {
                        pausedAt = Date()
                        player.pausePlayback()
                    } else if let pausedAt, Date().timeIntervalSince(pausedAt) > 60 {
                        tune(current)
                    } else {
                        player.playPlayback()
                        pausedAt = nil
                    }
                }.disabled(loading || failed)
                if channels.count > 1 {
                    Button("Next channel", systemImage: "forward.end.fill") { step(1) }
                }
            }
            .padding(.horizontal, 30).padding(.vertical)
            .background(.ultraThinMaterial, in: Capsule())
            .padding(.bottom, 12)
        }
        .font(.title2)
        .labelStyle(.iconOnly)
        .buttonStyle(.plain)
    }

    private func step(_ delta: Int) {
        guard let index = channels.firstIndex(where: { $0.id == current.id }) else { return }
        tune(channels[(index + delta + channels.count) % channels.count])
    }

    private func tune(_ station: LanternStation) {
        current = station
        failed = false
        loading = true
        visible = true
        pausedAt = nil
        started = Date()
        lastTouch = started
        program = store.guide.nowPlaying[current.id]?.title
        player.isLiveChannel = true
        player.loadViewIfNeeded()
        player.loadFile(store.url(for: station).absoluteString)
        player.updateNowPlayingMetadata(title: station.name, subtitle: program, artworkUrl: nil)
        player.playPlayback()
    }
}

private struct PhoneLiveSurface: UIViewControllerRepresentable {
    let controller: MPVPlayerViewController
    func makeUIViewController(context: Context) -> MPVPlayerViewController { controller }
    func updateUIViewController(_ controller: MPVPlayerViewController, context: Context) {}
    static func dismantleUIViewController(_ controller: MPVPlayerViewController, coordinator: ()) {
        controller.destroyPlayer()
    }
}
