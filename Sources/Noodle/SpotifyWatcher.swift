import AppKit
import Foundation
import NoodleCore

/// Tracks what Spotify is playing. Spotify posts a distributed notification on
/// every play/pause/track change, which needs no permissions. AppleScript is
/// only used to read the current track when we start up (or on refresh).
@MainActor
final class SpotifyWatcher {
    enum Status: Equatable {
        case notRunning
        case stopped
        case playing(TrackInfo, paused: Bool)
        case needsPermission
    }

    var onChange: ((Status) -> Void)?
    private var observer: NSObjectProtocol?

    func start() {
        observer = DistributedNotificationCenter.default().addObserver(
            forName: Notification.Name("com.spotify.client.PlaybackStateChanged"),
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
        guard state != "Stopped",
              let id = info["Track ID"] as? String,
              let name = info["Name"] as? String
        else {
            onChange?(.stopped)
            return
        }
        let track = TrackInfo(
            id: id,
            title: name,
            artist: info["Artist"] as? String ?? "",
            album: info["Album"] as? String ?? "",
            durationMs: (info["Duration"] as? NSNumber)?.intValue
        )
        onChange?(.playing(track, paused: state == "Paused"))
    }

    private static let script = NSAppleScript(source: """
    if application "Spotify" is running then
        tell application "Spotify"
            if player state is stopped then return "STOPPED"
            set t to current track
            return (id of t) & linefeed & (name of t) & linefeed & (artist of t) & linefeed & (album of t) & linefeed & ((duration of t) as string) & linefeed & (player state as string)
        end tell
    else
        return "NOT_RUNNING"
    end if
    """)

    static func queryViaAppleScript() -> Status {
        // Scripting an app that isn't running launches it. The script checks too,
        // but only this check is safe while the app is in the middle of quitting.
        guard NSRunningApplication.runningApplications(withBundleIdentifier: "com.spotify.client").contains(where: { !$0.isTerminated }) else {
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
        guard parts.count >= 6 else { return .stopped }
        let track = TrackInfo(id: parts[0], title: parts[1], artist: parts[2], album: parts[3], durationMs: Int(parts[4]))
        return .playing(track, paused: parts[5] == "paused")
    }
}
