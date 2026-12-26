// What's playing, in which tab, and whether each window's sidebar shows it.
import AppKit
import MediaPlayer
import Observation
import SwiftUI

/// What the card shows.
@Observable final class Song {
    var title = ""
    var artist = ""
    var artwork: NSImage?
    var isPlaying = false
    var length = 0.0  // 0 if it has no end
    var canSkipBack = false
    var canSkipForward = false
    var canSeek = false
    var volume = 1.0  // as far as it's known
    var hasVolume = true
    var isVolumeOpen = false
    var isInList: Bool { canSkipBack || canSkipForward }
    /// Where it was at a moment.
    var position = 0.0
    var moment = Date.now

    func position(at now: Date) -> Double {
        let position = position + (isPlaying ? max(0, now.timeIntervalSince(moment)) : 0)
        return length > 0 ? min(position, length) : position
    }

    func move(to position: Double) { (self.position, moment) = (position, .now) }
}

@objc(RTPlayer) final class Player: NSObject {
    @objc static var isOn = false { didSet { if isOn != oldValue { read(); update() } } }
    static let song = Song()

    // What only MediaControls.m can do.
    @objc static var columns: () -> [NSView] = { [] }
    @objc static var open: (RadianTab) -> Void = { _ in }
    @objc static var play: (Bool) -> Void = { _ in }
    @objc static var skip: (_ forward: Bool) -> Void = { _ in }
    @objc static var seek: (Double) -> Void = { _ in }

    /// Answers with less than 0 if it can't be changed.
    @objc static var findVolume: (RadianTab, @escaping (Double) -> Void) -> Void = { _, done in done(-1) }
    @objc static var setVolume: (Double, @escaping () -> Void) -> Void = { _, done in done() }

    private struct Session { weak var session: NSObject? }
    private static var sessions: [Session] = []  // that made sound, the last one last
    private static var tab: RadianTab?
    private static var isPrivate = false
    private static var hasSong = false
    private static var asked: Date?  // for something the page hasn't answered yet

    // MARK: What's playing

    /// The browser engine told macOS something new.
    @objc static func changed() {
        guard isOn else { return }
        read()
        updateSoon()
    }

    private static func read() {
        let center = MPNowPlayingInfoCenter.default(), info = center.nowPlayingInfo ?? [:], commands = MPRemoteCommandCenter.shared()
        let title = info[MPMediaItemPropertyTitle] as? String ?? ""
        // Between two songs there's nothing for a moment.
        guard !title.isEmpty, let rate = info[MPNowPlayingInfoPropertyPlaybackRate] as? Double else { return loseSong() }
        gone?.cancel()
        gone = nil
        let isNew = !hasSong || title != song.title
        hasSong = true
        func set<T: Equatable>(_ path: ReferenceWritableKeyPath<Song, T>, _ value: T) { if song[keyPath: path] != value { song[keyPath: path] = value } }
        set(\.title, title)
        set(\.artist, info[MPMediaItemPropertyArtist] as? String ?? "")
        let length = info[MPMediaItemPropertyPlaybackDuration] as? Double ?? 0
        set(\.length, length.isFinite && length > 0 && length < 360_000 ? length : 0)
        set(\.canSkipBack, commands.previousTrackCommand.isEnabled)
        set(\.canSkipForward, commands.nextTrackCommand.isEnabled)
        set(\.canSeek, commands.changePlaybackPositionCommand.isEnabled)
        // It's only told about an image once it has loaded, which can be after the title.
        let artwork = (info[MPMediaItemPropertyArtwork] as? MPMediaItemArtwork)?.image(at: NSSize(width: 128, height: 128))
        if artwork != nil || isNew { set(\.artwork, artwork) }
        // The card already shows what was asked for, until the page has had time to do it.
        if let asked, asked.timeIntervalSinceNow > -0.6, !isNew { return recheck() }
        asked = nil
        song.move(to: info[MPNowPlayingInfoPropertyElapsedPlaybackTime] as? Double ?? 0)
        set(\.isPlaying, rate > 0)
        if isNew { song.hasVolume = true }
        if isNew || tab?.session == nil { find() }
    }

    private static var gone: DispatchWorkItem?
    private static func loseSong() {
        guard hasSong, gone == nil else { return }
        let lose = DispatchWorkItem {
            (gone, hasSong, tab) = (nil, false, nil)
            update()
        }
        gone = lose
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.7, execute: lose)
    }

    private static func recheck() {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.7) { changed() }
    }

    // MARK: Buttons

    static func toggle() {
        song.move(to: song.position(at: .now))
        song.isPlaying.toggle()
        play(song.isPlaying)
        asked = .now
        recheck()  // if the page didn't do it
    }

    static func go(to position: Double) {
        song.move(to: position)
        seek(position)
        asked = .now
        recheck()
    }

    static func jump(_ seconds: Double) { go(to: min(max(song.position(at: .now) + seconds, 0), song.length)) }

    // MARK: Volume

    private static var turned = 0.0  // since the page was asked for its volume
    private static var unmuted = 0.5
    private static var isPointing = false, isAsking = false, isSending = false, hasMore = false
    private static var closing: DispatchWorkItem?

    static func pointAtVolume(_ points: Bool) {
        guard points != isPointing else { return }
        isPointing = points
        if points { turnVolume(by: 0) } else { closeVolume(after: 0.25) }
    }

    /// Opens it too.
    static func turnVolume(by amount: Double) {
        guard let tab, song.hasVolume else { return }
        if song.isVolumeOpen { return changeVolume(to: song.volume + amount) }
        // It can take a moment. It mustn't jump then.
        turned = min(max(turned + amount, -0.15), 0.15)
        guard !isAsking else { return }
        isAsking = true
        findVolume(tab) { volume in
            isAsking = false
            defer { turned = 0 }
            guard tab === self.tab, isPointing || turned != 0 else { return }
            guard volume >= 0 else { return withAnimation(Motion.animation) { song.hasVolume = false } }
            song.volume = volume
            withAnimation(Motion.animation) { song.isVolumeOpen = true }
            changeVolume(to: volume + turned)
        }
    }

    static func mute() {
        guard song.isVolumeOpen else { return }
        if song.volume > 0 { unmuted = song.volume }
        changeVolume(to: song.volume > 0 ? 0 : unmuted)
    }

    static func changeVolume(to wanted: Double) {
        closeVolume(after: 1)
        let volume = min(max(wanted, 0), 1), old = song.volume
        guard volume != old else { return }
        // Like a dial: a tick every 5%, and a stronger one at both ends.
        let isEnd = volume == 0 || volume == 1
        if isEnd || Int(old * 20) != Int(volume * 20) { NSHapticFeedbackManager.defaultPerformer.perform(isEnd ? .levelChange : .alignment, performanceTime: .now) }
        song.volume = volume
        send()
    }

    private static func closeVolume(after delay: Double) {
        closing?.cancel()
        guard song.isVolumeOpen, !isPointing else { return }
        let close = DispatchWorkItem { withAnimation(Motion.animation) { song.isVolumeOpen = false } }
        closing = close
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: close)
    }

    /// One at a time, so a slow page skips some instead of falling behind.
    private static func send() {
        hasMore = true
        guard !isSending else { return }
        (isSending, hasMore) = (true, false)
        setVolume(song.volume) {
            isSending = false
            if hasMore { send() }
        }
    }

    static func openTab() { if let tab { open(tab) } }

    // MARK: Its tab

    @objc(session:isPlaying:) static func session(_ session: NSObject, isPlaying: Bool) {
        if isPlaying {
            sessions.removeAll { $0.session == nil || $0.session === session }
            sessions.append(Session(session: session))
        }
        guard isOn, hasSong else { return }
        find()
        updateSoon()
    }

    /// Of the tabs that made sound, the one with the song's name, or else the last one.
    private static func find() {
        let all = BrowserWindow.all(), known = sessions.compactMap(\.session)
        var found: (tab: RadianTab, window: BrowserWindow, rank: Int)?
        for window in all {
            for tab in window.tabs {
                guard let session = tab.session else { continue }
                // One that was already playing when the tweak was turned on isn't in the list.
                let place = known.firstIndex { $0 === session }.map { $0 + 1 } ?? (tab.playing ? 0 : -1)
                guard place >= 0 else { continue }
                let rank = place + (tab.title.localizedCaseInsensitiveContains(song.title) ? 1000 : 0)
                if rank > found?.rank ?? -1 { found = (tab, window, rank) }
            }
        }
        tab = found?.tab
        isPrivate = found?.window.isPrivate ?? false
    }

    // MARK: Showing it

    private static var willUpdate = false
    private static var tries = 0
    @objc static func updateSoon() {
        guard isOn, !willUpdate else { return }
        willUpdate = true
        tries = 30
        DispatchQueue.main.async {
            willUpdate = false
            update()
        }
    }

    private static var timer: Timer?

    private static func update() {
        // Not everything that shows or hides a tab says so.
        if isOn, hasSong, tab != nil {
            timer = timer ?? Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { _ in update() }
        } else {
            timer?.invalidate()
            timer = nil
        }
        for column in columns() where column.window != nil {
            let card = PlayerCard.card(in: column)
            guard isOn, hasSong, let tab, tab.session != nil, let window = column.window else {
                card?.isShown = false
                continue
            }
            // Two can be in front, next to each other. One that isn't anymore goes a moment after another is chosen.
            let isChosen = BrowserWindow.selected(in: window) == tab.identifier
            let isInFront = isChosen || tab.container.map { $0.window === window && !$0.isHiddenOrHasHiddenAncestor } ?? false
            if isInFront, !isChosen, card?.isShown != true, tries > 0 {
                tries -= 1
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.016, execute: update)
            }
            // Something that was paused before its tab was left stays out of the way.
            let shows = !isInFront && (song.isPlaying || card?.isShown == true) && isPrivate == isPrivateWindow(window)
            if shows || card != nil { (card ?? PlayerCard.add(to: column))?.isShown = shows }
        }
    }

    private static let known = NSMapTable<NSWindow, NSNumber>.weakToStrongObjects()
    private static func isPrivateWindow(_ window: NSWindow) -> Bool {
        if let isPrivate = known.object(forKey: window) { return isPrivate.boolValue }
        guard let found = BrowserWindow.all().first(where: { $0.window === window }) else { return false }
        known.setObject(found.isPrivate as NSNumber, forKey: window)
        return found.isPrivate
    }

    /// What's wrong with the sidebars, for tests.
    @objc static func problem() -> String? {
        for column in columns() where column.window != nil {
            let card = PlayerCard.card(in: column)
            if !isOn, card?.isShown == true { return "the player is still there" }
            guard card == nil, let spaces = RTObject(column, "list") as? NSView, spaces.frame.height > 0 else { continue }
            if abs(spaces.frame.maxY - column.bounds.maxY) > 1 { return "there's still room for the player" }
        }
        return nil
    }
}
