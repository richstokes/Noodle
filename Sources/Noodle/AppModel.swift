import Foundation
import NoodleCore
import SwiftUI

/// What the user has corrected for a song. Saved, so it sticks next time.
struct Correction: Codable, Equatable {
    var key: MusicalKey?
    /// 0.5, 1 or 2: show the tempo at half or double the detected figure.
    var tempoScale: Double?

    var isEmpty: Bool { key == nil && (tempoScale ?? 1) == 1 }
}

@MainActor
final class AppModel: ObservableObject {
    enum Phase {
        case idle(String)
        case loading
        case ready(SongReport)
        case failed(String)
    }

    @Published private(set) var track: TrackInfo?
    @Published private(set) var paused = false
    @Published private(set) var phase: Phase = .idle("Starting up…")
    @Published private(set) var correction = Correction()
    /// Set when people have already worked out this song's key by hand.
    @Published private(set) var known: KnownSong?
    /// Live audio from Spotify is arriving for the current song.
    @Published private(set) var listening = false
    /// Set when the audio tap gives nothing but silence while a song plays.
    @Published private(set) var captureProblem: String?

    private let watcher = SpotifyWatcher()
    private let musicWatcher = MusicWatcher()

    /// The player the current song is coming from.
    enum Source: String {
        case spotify = "Spotify"
        case appleMusic = "Apple Music"

        /// Bundle ID prefixes of the processes whose audio to listen to. Apple
        /// Music's list includes its AMP helper agents in case playback runs in one.
        var bundlePrefixes: [String] { self == .spotify ? ["com.spotify.client"] : ["com.apple.Music", "com.apple.AMP"] }
    }
    @Published private(set) var source = Source.spotify
    private let tap = SpotifyTap()
    private let cache = ReportCache()
    private let corrections = CorrectionStore()
    private var work: Task<Void, Never>?
    private var liveWork: Task<Void, Never>?
    private var pendingChunks: [SpotifyTap.Chunk] = []
    private var silentChunks = 0
    private var watchdog: Timer?
    private var recheckObservers: [NSObjectProtocol] = []

    /// Stop adding live audio after this much of one song; more doesn't help.
    private let maxLiveSeconds = 900.0

    init() {
        watcher.onChange = { [weak self] in self?.route($0, from: .spotify) }
        musicWatcher.onChange = { [weak self] in self?.route($0, from: .appleMusic) }
        tap.onChunk = { [weak self] chunk in
            Task { @MainActor in self?.receive(chunk) }
        }
        watcher.start()
        musicWatcher.start()
        observeRechecks()
        // Spotify can quit and relaunch, or the output device can change; if a song
        // is playing and the tap has gone quiet, rebuild it.
        watchdog = Timer.scheduledTimer(withTimeInterval: 5, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.checkTap() }
        }
    }

    var report: SongReport? {
        if case .ready(let r) = phase { return r }
        return nil
    }

    /// The annotated key when the song is a known one, otherwise what the audio says.
    var detectedKey: MusicalKey? { known?.key ?? report?.analysis.key }
    var activeKey: MusicalKey? { correction.key ?? detectedKey }
    var tempoScale: Double { correction.tempoScale ?? 1 }
    var activeBPM: Double? { report.map { $0.analysis.bpm * tempoScale } }

    /// How far through collecting the next stretch of live audio we are, 0 to 1,
    /// and how many seconds that leaves. For showing progress before there's a result.
    func liveProgress() -> (fraction: Double, secondsLeft: Int) {
        let collected = min(tap.secondsCollected(), tap.chunkSeconds)
        return (collected / tap.chunkSeconds, Int((tap.chunkSeconds - collected).rounded(.up)))
    }

    /// The players announce every change, but not that they've quit, and an
    /// announcement can't tell us permission has just been granted. So ask them
    /// directly whenever a player opens or quits and whenever Noodle comes to
    /// the front. This is what the old Refresh button did.
    private func observeRechecks() {
        let players = Set(["com.spotify.client", "com.apple.Music"])
        let workspace = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.didLaunchApplicationNotification, NSWorkspace.didTerminateApplicationNotification] {
            recheckObservers.append(workspace.addObserver(forName: name, object: nil, queue: .main) { [weak self] note in
                let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
                guard players.contains(app?.bundleIdentifier ?? "") else { return }
                MainActor.assumeIsolated { self?.recheck() }
            })
        }
        recheckObservers.append(NotificationCenter.default.addObserver(
            forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.recheck() }
        })
    }

    private func recheck() {
        let answers: [(SpotifyWatcher.Status, Source)] = [
            (SpotifyWatcher.queryViaAppleScript(), .spotify),
            (MusicWatcher.queryViaAppleScript(), .appleMusic),
        ]
        for (status, sender) in answers {
            // Without the Automation permission the announcements still work, so
            // being refused here is no reason to drop the song that's showing.
            if status == .needsPermission && track != nil { continue }
            route(status, from: sender)
        }
    }

    /// Two players, one window. A player that starts playing takes over; news
    /// from the other one is ignored unless the current one has nothing on.
    private func route(_ status: SpotifyWatcher.Status, from sender: Source) {
        var isPlaying = false
        if case .playing(_, let isPaused) = status { isPlaying = !isPaused }
        var hasTrack = false
        if case .playing = status { hasTrack = true }

        if sender == source {
            if hasTrack {
                apply(status)
            } else if case .playing = other(of: sender) {
                // This player went quiet but the other has a song up: hand over.
                switchTo(sender == .spotify ? .appleMusic : .spotify)
            } else {
                apply(status)
            }
        } else if isPlaying || (hasTrack && track == nil) {
            switchTo(sender, status: status)
        }
    }

    private func other(of sender: Source) -> SpotifyWatcher.Status {
        sender == .spotify ? MusicWatcher.queryViaAppleScript() : SpotifyWatcher.queryViaAppleScript()
    }

    private func switchTo(_ new: Source, status: SpotifyWatcher.Status? = nil) {
        source = new
        tap.stop()          // it is tied to the old player's processes
        apply(status ?? (new == .spotify ? SpotifyWatcher.queryViaAppleScript() : MusicWatcher.queryViaAppleScript()))
    }

    func reanalyze() {
        guard let track else { return }
        Task {
            await cache.remove(track.id)
            tap.reset()
            pendingChunks.removeAll()
            analyze(track)
        }
    }

    // MARK: - Corrections

    /// Pick a key by hand (nil goes back to the detected one). Remembered per song.
    func setKey(_ key: MusicalKey?) {
        correction.key = key == detectedKey ? nil : key
        saveCorrection()
    }

    func setTempoScale(_ scale: Double) {
        correction.tempoScale = scale == 1 ? nil : scale
        saveCorrection()
    }

    private func saveCorrection() {
        guard let id = track?.id else { return }
        let c = correction
        Task { await corrections.set(c, for: id) }
    }

    // MARK: - Spotify state

    private func apply(_ status: SpotifyWatcher.Status) {
        switch status {
        case .notRunning:
            clear("Play something in Spotify or Apple Music")
        case .stopped:
            clear("Nothing playing in Spotify or Apple Music")
        case .needsPermission:
            clear("Allow Noodle to control \(source.rawValue) in System Settings → Privacy & Security → Automation, then come back to Noodle. Or just skip to the next song.")
        case .playing(let t, let isPaused):
            paused = isPaused
            if t.id != track?.id {
                track = t
                known = KnownKeys.shared.lookup(artist: t.artist, title: t.title)
                correction = Correction()
                pendingChunks.removeAll()
                silentChunks = 0
                listening = false
                tap.reset()
                Task {
                    let saved = await corrections.get(t.id)
                    if track?.id == t.id { correction = saved }
                }
                analyze(t)
            }
            updateCapture()
        }
    }

    private func clear(_ message: String) {
        work?.cancel()
        track = nil
        known = nil
        paused = false
        listening = false
        correction = Correction()
        pendingChunks.removeAll()
        phase = .idle(message)
        updateCapture()
    }

    private var isAd: Bool { track?.id.hasPrefix("spotify:ad:") ?? false }

    private func updateCapture() {
        let wanted = track != nil && !paused && !isAd
        if wanted && !tap.isRunning { tap.start(bundlePrefixes: source.bundlePrefixes) }
        tap.setCapturing(wanted)
        if !wanted { listening = false }
    }

    private func checkTap() {
        guard track != nil, !paused, !isAd else { return }
        if !tap.isRunning {
            tap.start(bundlePrefixes: source.bundlePrefixes)
            tap.setCapturing(true)
        } else if tap.secondsSinceAudio() > 8 {
            tap.stop()
            tap.start(bundlePrefixes: source.bundlePrefixes)
            tap.setCapturing(true)
        }
    }

    // MARK: - Preview clips

    private func analyze(_ t: TrackInfo) {
        work?.cancel()
        // Ads have no useful metadata.
        if t.id.hasPrefix("spotify:ad:") {
            phase = .idle("Ad break")
            return
        }
        phase = .loading
        work = Task {
            if let cached = await cache.report(for: t.id) {
                finishLoading(.ready(cached), for: t)
                return
            }
            do {
                // For testing the no-clips path: open -n --env NOODLE_SKIP_CLIPS=1 dist/Noodle.app
                if ProcessInfo.processInfo.environment["NOODLE_SKIP_CLIPS"] != nil { throw LookupError.notFound }
                let r = try await SongAnalyzer.analyze(t)
                guard !Task.isCancelled else { return }
                await cache.store(r)
                finishLoading(.ready(r), for: t)
            } catch {
                guard !Task.isCancelled else { return }
                finishLoading(.failed(error.localizedDescription), for: t)
            }
        }
    }

    private func finishLoading(_ result: Phase, for t: TrackInfo) {
        guard track?.id == t.id else { return }
        phase = result
        // Live audio that arrived while the clips were downloading.
        let waiting = pendingChunks
        pendingChunks.removeAll()
        waiting.forEach(addLive)
    }

    // MARK: - Live audio

    private func receive(_ chunk: SpotifyTap.Chunk) {
        guard track != nil, !paused, !isAd else { return }
        if chunk.silent {
            silentChunks += 1
            listening = false
            if silentChunks >= 2 {
                captureProblem = "Can't hear \(source.rawValue). Allow Noodle under System Settings → Privacy & Security → Screen & System Audio Recording (System Audio Recording Only), or check \(source.rawValue) isn't muted."
            }
            return
        }
        silentChunks = 0
        captureProblem = nil
        listening = true
        if case .loading = phase {
            pendingChunks.append(chunk)
        } else {
            addLive(chunk)
        }
    }

    /// Folds a chunk of live audio into the current song's evidence, one at a time.
    private func addLive(_ chunk: SpotifyTap.Chunk) {
        guard let t = track else { return }
        let previous = liveWork
        liveWork = Task {
            await previous?.value
            guard track?.id == t.id else { return }

            // Start from what we have; a song with no preview clips starts from nothing.
            let base = report
            var evidence = base?.evidence ?? SongEvidence()
            guard evidence.liveSeconds < maxLiveSeconds else { return }

            let updated: SongEvidence? = await Task.detached(priority: .utility) {
                do {
                    try evidence.add(samples: chunk.samples, sampleRate: chunk.sampleRate, live: true)
                    return evidence
                } catch {
                    return nil
                }
            }.value
            guard let updated, track?.id == t.id else { return }

            let r = SongReport(track: t,
                               matchedTitle: base?.matchedTitle ?? t.title,
                               matchedArtist: base?.matchedArtist ?? t.artist,
                               evidence: updated)
            phase = .ready(r)
            await cache.store(r)
        }
    }
}

/// Per-song corrections, saved next to the analysis cache.
actor CorrectionStore {
    private var items: [String: Correction] = [:]
    private let url: URL

    init() {
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Noodle", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        url = dir.appendingPathComponent("corrections.json")
        if let data = try? Data(contentsOf: url),
           let saved = try? JSONDecoder().decode([String: Correction].self, from: data) {
            items = saved
        }
    }

    func get(_ id: String) -> Correction { items[id] ?? Correction() }

    func set(_ correction: Correction, for id: String) {
        items[id] = correction.isEmpty ? nil : correction
        if let data = try? JSONEncoder().encode(items) {
            try? data.write(to: url, options: .atomic)
        }
    }
}
