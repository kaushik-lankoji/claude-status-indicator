import AppKit
import SwiftUI

/// What Spotify is playing, and a remote for it.
///
/// Spotify announces every play, pause and track change with a distributed notification, so the
/// app just listens; nothing polls. AppleScript fills in what the notification leaves out (the
/// artwork and an exact position) and carries the controls. It only ever talks to a Spotify
/// that's already running, so it never launches it.
final class SpotifyPlayer: ObservableObject {
    struct Track: Equatable {
        var id: String
        var title: String
        var artist: String
        var duration: Double
    }

    static let bundleID = "com.spotify.client"
    static let green = Color(red: 0.118, green: 0.843, blue: 0.376)

    static let compactWidth: CGFloat = 64
    static let expandedWidth: CGFloat = 300
    static let expandedHeight: CGFloat = 150
    /// How long a paused track stays up, so it's there to resume from, before the pill steps aside.
    private static let linger: TimeInterval = 20

    @Published private(set) var track: Track?
    @Published private(set) var playing = false
    @Published private(set) var artwork: NSImage?
    @Published private(set) var isVisible = false
    @Published var hovering = false {
        didSet {
            guard hovering != oldValue else { return }
            if hovering { refreshPosition() } else if !playing { pausedAt = Date() }
            updateVisibility()
        }
    }
    var enabled = true {
        didSet { updateVisibility() }
    }

    /// Called whenever the pill appears or disappears.
    var onVisibilityChange: (() -> Void)?

    /// Playback position at a moment; extrapolated from there while playing.
    @Published private var anchor = (position: 0.0, at: Date())
    private var pausedAt: Date?
    private var hideTask: DispatchWorkItem?
    private var artworkFor: String?
    private var artworkCache: [String: NSImage] = [:]

    var isExpanded: Bool { isVisible && hovering && track != nil }

    func size(header: CGFloat) -> CGSize {
        guard isVisible else { return CGSize(width: Self.compactWidth * 0.6, height: header) }
        guard isExpanded else { return CGSize(width: Self.compactWidth, height: header) }
        return CGSize(width: Self.expandedWidth, height: Self.expandedHeight)
    }

    func position(at date: Date) -> Double {
        let elapsed = playing ? date.timeIntervalSince(anchor.at) : 0
        return min(max(0, anchor.position + elapsed), track?.duration ?? .infinity)
    }

    // MARK: Listening

    func start() {
        DistributedNotificationCenter.default().addObserver(
            self, selector: #selector(stateChanged(_:)),
            name: NSNotification.Name("\(Self.bundleID).PlaybackStateChanged"), object: nil,
            suspensionBehavior: .deliverImmediately)
        let workspace = NSWorkspace.shared.notificationCenter
        workspace.addObserver(self, selector: #selector(appLaunched(_:)),
                              name: NSWorkspace.didLaunchApplicationNotification, object: nil)
        workspace.addObserver(self, selector: #selector(appQuit(_:)),
                              name: NSWorkspace.didTerminateApplicationNotification, object: nil)
        query()
    }

    @objc private func stateChanged(_ note: Notification) {
        let info = note.userInfo ?? [:]
        let state = info["Player State"] as? String
        guard state != "Stopped", let id = info["Track ID"] as? String else { return clear() }
        let next = Track(id: id,
                         title: info["Name"] as? String ?? "",
                         artist: info["Artist"] as? String ?? "",
                         duration: ((info["Duration"] as? NSNumber)?.doubleValue ?? 0) / 1000)
        let isNew = next.id != track?.id
        apply(next, playing: state == "Playing", position: (info["Playback Position"] as? NSNumber)?.doubleValue)
        // The notification carries no artwork; ask for it (and a precise position) once per track.
        if isNew || artwork == nil { query() }
    }

    @objc private func appLaunched(_ note: Notification) {
        guard Self.isSpotify(note) else { return }
        query()
    }

    @objc private func appQuit(_ note: Notification) {
        guard Self.isSpotify(note) else { return }
        clear()
    }

    private static func isSpotify(_ note: Notification) -> Bool {
        (note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication)?.bundleIdentifier == bundleID
    }

    /// Reads the whole player state at once: on launch, on a new track, and whenever Spotify starts.
    private func query() {
        let script = """
        set t to current track
        set art to ""
        try
            set art to artwork url of t
        end try
        set s to "stopped"
        if player state is playing then
            set s to "playing"
        else if player state is paused then
            set s to "paused"
        end if
        set d to character id 30
        return s & d & (id of t) & d & (name of t) & d & (artist of t) & d & \
        ((duration of t) as text) & d & ((((player position) * 1000) div 1) as text) & d & art
        """
        run(script) { [weak self] output in
            guard let self, let output else { return }
            let parts = output.components(separatedBy: "\u{1E}")
            guard parts.count == 7, parts[0] != "stopped" else { return }
            let next = Track(id: parts[1], title: parts[2], artist: parts[3], duration: (Double(parts[4]) ?? 0) / 1000)
            self.apply(next, playing: parts[0] == "playing", position: Double(parts[5]).map { $0 / 1000 })
            self.loadArtwork(id: next.id, from: parts[6])
        }
    }

    private func refreshPosition() {
        guard track != nil else { return }
        run("return (((player position) * 1000) div 1) as text") { [weak self] output in
            guard let self, let ms = output.flatMap(Double.init) else { return }
            self.anchor = (ms / 1000, Date())
        }
    }

    private func apply(_ next: Track, playing: Bool, position: Double?) {
        let now = Date()
        let isNew = next.id != track?.id
        if isNew {
            artwork = artworkCache[next.id]
            anchor = (0, now)
        } else if playing != self.playing {
            anchor = (self.position(at: now), now) // freeze or resume from where it is now
        }
        if let position { anchor = (position, now) }
        if self.playing, !playing { pausedAt = now }
        track = next
        self.playing = playing
        updateVisibility()
    }

    private func clear() {
        track = nil
        playing = false
        artwork = nil
        hovering = false
        updateVisibility()
    }

    private func loadArtwork(id: String, from address: String) {
        guard artworkCache[id] == nil, artworkFor != id,
              let url = URL(string: address), url.scheme == "https" else { return }
        artworkFor = id
        URLSession.shared.dataTask(with: url) { data, _, _ in
            let image = data.flatMap(NSImage.init(data:))
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                if self.artworkFor == id { self.artworkFor = nil }
                guard let image else { return }
                if self.artworkCache.count > 40 { self.artworkCache.removeAll() }
                self.artworkCache[id] = image
                if self.track?.id == id {
                    withAnimation(.easeOut(duration: 0.25)) { self.artwork = image }
                }
            }
        }.resume()
    }

    // MARK: Visibility

    private func updateVisibility() {
        hideTask?.cancel()
        hideTask = nil
        var visible = enabled && track != nil && (playing || hovering)
        if enabled, track != nil, !visible, let pausedAt {
            let remaining = Self.linger - Date().timeIntervalSince(pausedAt)
            if remaining > 0 {
                visible = isVisible
                let task = DispatchWorkItem { [weak self] in self?.updateVisibility() }
                hideTask = task
                DispatchQueue.main.asyncAfter(deadline: .now() + remaining, execute: task)
            }
        }
        guard visible != isVisible else { return }
        isVisible = visible
        onVisibilityChange?()
    }

    // MARK: Controls

    func playPause() {
        let now = Date()
        anchor = (position(at: now), now)
        playing.toggle() // show it at once; Spotify's notification confirms it a moment later
        if !playing { pausedAt = now }
        run("playpause")
    }

    func next() { run("next track") }

    func previous() { run("previous track") }

    func seek(to seconds: Double) {
        anchor = (seconds, Date())
        run("set player position to \(String(format: "%.2f", seconds))")
    }

    func open() {
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: Self.bundleID) else { return }
        let config = NSWorkspace.OpenConfiguration()
        config.activates = true
        NSWorkspace.shared.openApplication(at: url, configuration: config)
    }

    // MARK: AppleScript

    /// Runs a command inside `tell application "Spotify"`, only if Spotify is running.
    /// It goes through `osascript` so a slow reply, or the one-time Automation prompt, never blocks the dock.
    private func run(_ body: String, then: ((String?) -> Void)? = nil) {
        guard !NSRunningApplication.runningApplications(withBundleIdentifier: Self.bundleID).isEmpty else {
            then?(nil)
            return
        }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
        process.arguments = ["-e", """
        if application id "\(Self.bundleID)" is running then
            tell application id "\(Self.bundleID)"
                \(body)
            end tell
        end if
        """]
        let out = Pipe()
        process.standardOutput = out
        process.standardError = FileHandle.nullDevice
        process.terminationHandler = { process in
            let data = out.fileHandleForReading.readDataToEndOfFile()
            let text = process.terminationStatus == 0
                ? String(decoding: data, as: UTF8.self).trimmingCharacters(in: .newlines) : nil
            DispatchQueue.main.async { then?(text) }
        }
        do { try process.run() } catch { then?(nil) }
    }
}
