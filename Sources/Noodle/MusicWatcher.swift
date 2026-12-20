import AppKit
import Foundation
import NoodleCore

/// Tracks what Apple Music is playing, the same way `SpotifyWatcher` does for
/// Spotify: the Music app posts a distributed notification on every
/// play/pause/track change, and AppleScript is only used to read the current
/// track at startup or on refresh.
@MainActor
final class MusicWatcher {
    var onChange: ((SpotifyWatcher.Status) -> Void)?
    private var observer: NSObjectProtocol?

    func start() {
        observer = DistributedNotificationCenter.default().addObserver(
            forName: Notification.Name("com.apple.Music.playerInfo"),
            object: nil,
            queue: .main
        ) { [weak self] note in
            let info = note.userInfo ?? [:]
            MainActor.assumeIsolated { self?.handle(info) }
        }
        refresh()
    }

    func refresh() {
        onChange?(Self.queryViaAppleScript())
    }

    private func handle(_ info: [AnyHashable: Any]) {
        let state = info["Player State"] as? String ?? ""
        guard state != "Stopped", let name = info["Name"] as? String, !name.isEmpty else {
            onChange?(.stopped)
            return
        }
        let track = Self.track(title: name,
                               artist: info["Artist"] as? String ?? "",
                               album: info["Album"] as? String ?? "",
                               durationMs: (info["Total Time"] as? NSNumber)?.intValue)
        onChange?(.playing(track, paused: state == "Paused"))
    }

    /// Streamed tracks have no stable ID in the notification, so the ID is built
    /// from the names. That keeps cached results and corrections working per song.
    static func track(title: String, artist: String, album: String, durationMs: Int?) -> TrackInfo {
        TrackInfo(id: "applemusic:\(artist.lowercased())|\(title.lowercased())",
                  title: title, artist: artist, album: album, durationMs: durationMs)
    }

    private static let script = NSAppleScript(source: """
    if application "Music" is running then
        tell application "Music"
            if player state is stopped then return "STOPPED"
            set t to current track
            return (name of t) & linefeed & (artist of t) & linefeed & (album of t) & linefeed & (((duration of t) * 1000) as integer as string) & linefeed & (player state as string)
        end tell
    else
        return "NOT_RUNNING"
    end if
    """)

    static func queryViaAppleScript() -> SpotifyWatcher.Status {
        // Scripting an app that isn't running launches it. The script checks too,
        // but only this check is safe while the app is in the middle of quitting.
        guard NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.Music").contains(where: { !$0.isTerminated }) else {
            return .notRunning
        }
        var error: NSDictionary?
        guard let result = script?.executeAndReturnError(&error).stringValue else {
            if let code = error?[NSAppleScript.errorNumber] as? Int, code == -1743 {
                return .needsPermission
            }
            return .notRunning
        }
        if result == "NOT_RUNNING" { return .notRunning }
        if result == "STOPPED" { return .stopped }
        let parts = result.components(separatedBy: "\n")
        guard parts.count >= 5, !parts[0].isEmpty else { return .stopped }
        let track = track(title: parts[0], artist: parts[1], album: parts[2], durationMs: Int(parts[3]))
        return .playing(track, paused: parts[4] == "paused")
    }
}
