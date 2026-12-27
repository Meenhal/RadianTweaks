// What the player looks like. When it's small it only says what's playing: buttons would move away from the pointer
// as it opens. They come in below the name, where the pointer already is.
import SwiftUI

/// The type behind @State, which is a macro that only comes with Xcode. Apple's Command Line Tools are enough this way.
private typealias Stored = State

/// Glass changes the colors of labels, and see-through ones flash when they appear. This one stays what it is.
private struct Ink: ShapeStyle {
    let opacity: Double
    func resolve(in environment: EnvironmentValues) -> Color { (environment.colorScheme == .dark ? Color.white : .black).opacity(opacity) }
}

struct PlayerView: View {
    let song: Song
    let state: PlayerState

    // MARK: Sizes

    private static let bar: CGFloat = 28, buttons: CGFloat = 2 + Round.size + edge
    /// Between the volume button and the card, whose corners go around it. They're as round as Compact's buttons below.
    private static let edge: CGFloat = 4
    static let corner = Round.size / 2 + edge
    static let tallest = PlayerCard.small + bar + buttons

    static func height(of song: Song) -> CGFloat { PlayerCard.small + (song.length > 0 ? bar : 0) + buttons }

    private var isOpen: Bool { state.isOpen }
    private var height: CGFloat { isOpen ? Self.height(of: song) : PlayerCard.small }
    private var shape: RoundedRectangle { RoundedRectangle(cornerRadius: Self.corner, style: .circular) }

    var body: some View {
        card
            .frame(width: state.width, height: height, alignment: .top)
            .clipShape(shape)
            .glassEffect(.regular, in: shape)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
            .accessibilityElement(children: .contain)
            .accessibilityLabel("Now Playing")
    }

    private var card: some View {
        VStack(spacing: 0) {
            Button { Player.openTab() } label: {
                HStack(spacing: Artwork.edge) {
                    Artwork(image: song.artwork)
                    texts
                        .frame(height: 32)
                }
                .padding(.leading, Artwork.edge)
                .padding(.trailing, 6)
                .frame(height: PlayerCard.small)
                .contentShape(.rect)
            }
            .buttonStyle(Dim())
            .accessibilityHint("Goes to its tab")
            controls
                .offset(y: isOpen || Motion.isReduced ? 0 : 10)
                .opacity(isOpen ? 1 : 0)
                .allowsHitTesting(isOpen)
                .accessibilityHidden(!isOpen)
        }
        .frame(width: state.width, height: Self.tallest, alignment: .top)
        .animation(Motion.animation, value: song.length > 0)
        .animation(Motion.animation, value: song.isInList)
        .animation(Motion.animation, value: song.canSeek)
    }

    private var controls: some View {
        VStack(spacing: 0) {
            if song.length > 0 {
                Progress(song: song, state: state)
                    .padding(.horizontal, 10)
                    .frame(height: Self.bar)
                    .transition(.opacity)
            }
            HStack(spacing: 11) {
                side(forward: false)
                button(song.isPlaying ? "pause.fill" : "play.fill", song.isPlaying ? "Pause" : "Play", size: 15) { Player.toggle() }
                side(forward: true)
            }
            // The volume slides out over them.
            .opacity(song.isVolumeOpen ? 0 : 1)
            .animation(song.isVolumeOpen ? .easeOut(duration: 0.12) : .easeOut(duration: 0.2).delay(0.14), value: song.isVolumeOpen)
            .offset(x: song.isVolumeOpen && !Motion.isReduced ? 16 : 0)
            .allowsHitTesting(!song.isVolumeOpen)
            .accessibilityHidden(song.isVolumeOpen)
            .frame(maxWidth: .infinity)
            // Its icon is in line with the bar above.
            .overlay(alignment: .leading) { Volume(song: song, state: state, room: state.width - 10 - Self.edge).padding(.leading, Self.edge) }
            .padding(.top, 2)
            .frame(height: Self.buttons, alignment: .top)
        }
    }

    /// The buttons next to the play button. Something that isn't in a list goes back and forward 10 seconds.
    @ViewBuilder private func side(forward: Bool) -> some View {
        if song.isInList {
            button(forward ? "forward.fill" : "backward.fill", forward ? "Next" : "Previous", size: 13) { Player.skip(forward) }
                .disabled(!(forward ? song.canSkipForward : song.canSkipBack))
                .transition(.opacity)
        } else if song.canSeek, song.length > 0 {
            button(forward ? "goforward.10" : "gobackward.10", forward ? "Forward 10 Seconds" : "Back 10 Seconds", size: 15) { Player.jump(forward ? 10 : -10) }
                .transition(.opacity)
        }
    }

    private var texts: some View {
        ZStack(alignment: .leading) {
            VStack(alignment: .leading, spacing: 1) {
                Line(text: song.title, isPointed: state.isOpen).font(.system(size: 13)).foregroundStyle(.primary)
                if !song.artist.isEmpty { Line(text: song.artist, isPointed: state.isOpen).font(.system(size: 11)).foregroundStyle(.secondary) }
            }
            .id(song.title + "\n" + song.artist)
            .transition(.opacity)
        }
        .animation(.easeInOut(duration: 0.3), value: song.title + "\n" + song.artist)
        .allowsHitTesting(false)
    }

    private func button(_ symbol: String, _ name: String, size: CGFloat, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: size, weight: .medium))
                .contentTransition(.symbolEffect(.replace.downUp, options: .speed(1.8)))
        }
        .buttonStyle(Round())
        .accessibilityLabel(name)
    }
}

private struct Dim: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .opacity(configuration.isPressed ? 0.5 : 1)
            .animation(configuration.isPressed ? .easeOut(duration: 0.06) : .easeOut(duration: 0.25), value: configuration.isPressed)
    }
}

private struct Round: ButtonStyle {
    static let size: CGFloat = 28
    func makeBody(configuration: Configuration) -> some View { Label(configuration: configuration) }

    private struct Label: View {
        let configuration: Configuration
        @Stored private var isPointed = false
        @Environment(\.isEnabled) private var isEnabled
        var body: some View {
            configuration.label
                .opacity(isEnabled ? 1 : 0.3)
                .frame(width: Round.size, height: Round.size)
                .background(Ink(opacity: configuration.isPressed ? 0.16 : isPointed && isEnabled ? 0.1 : 0), in: .circle)
                .contentShape(.circle)
                .scaleEffect(configuration.isPressed && !Motion.isReduced ? 0.88 : 1)
                .animation(.spring(response: 0.25, dampingFraction: 0.7), value: configuration.isPressed)
                .animation(.easeOut(duration: 0.12), value: isPointed)
                .onHover { isPointed = $0 }
        }
    }
}

/// A name that doesn't fit fades out like tabs do. While the pointer is on the card it goes around, so it can be read.
private struct Line: View {
    let text: String
    let isPointed: Bool
    @Stored private var width: CGFloat = 0
    @Stored private var room: CGFloat = 0
    @Stored private var place: CGFloat = 0
    @Stored private var isMoving = false

    private static let gap: CGFloat = 36, speed: CGFloat = 32
    private var isTooLong: Bool { room > 0 && width > room + 0.5 }
    private var lap: CGFloat { width + Self.gap }

    var body: some View {
        HStack(spacing: Self.gap) {
            Text(text).onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
            if isTooLong { Text(text).accessibilityHidden(true) }
        }
        .lineLimit(1)
        .fixedSize()
        .offset(x: place)
        .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { room = $0 }
        .mask {
            HStack(spacing: 0) {
                fade(isMoving, .leading, .trailing)
                Rectangle()
                fade(isTooLong, .trailing, .leading)
            }
        }
        .task(id: isPointed && isTooLong && !Motion.isReduced) {
            if isPointed, isTooLong, !Motion.isReduced { await goAround() }
        }
    }

    private func fade(_ fades: Bool, _ from: UnitPoint, _ to: UnitPoint) -> some View {
        LinearGradient(colors: [.black.opacity(fades ? 0 : 1), .black], startPoint: from, endPoint: to).frame(width: 12)
    }

    private func goAround() async {
        try? await Task.sleep(for: .seconds(0.9))
        while !Task.isCancelled {
            place = 0
            let time = lap / Self.speed
            withAnimation(.easeOut(duration: 0.3)) { isMoving = true }
            withAnimation(.linear(duration: time)) { place = -lap }
            try? await Task.sleep(for: .seconds(time))
            if Task.isCancelled { withAnimation(Motion.animation) { place = 0 } }
            withAnimation(.easeOut(duration: 0.3)) { isMoving = false }
            try? await Task.sleep(for: .seconds(1.6))
        }
    }
}

private struct Artwork: View {
    static let edge: CGFloat = 8
    private static let corner = PlayerView.corner - edge
    let image: NSImage?
    var body: some View {
        ZStack {
            if let image {
                Image(nsImage: image).resizable().interpolation(.high).aspectRatio(contentMode: .fill)
                    .frame(width: 32, height: 32)
                    .id(ObjectIdentifier(image))
                    .transition(.opacity)
            } else {
                Rectangle().fill(Ink(opacity: 0.1))
                Image(systemName: "music.note").font(.system(size: 14, weight: .medium)).foregroundStyle(.secondary)
            }
        }
        .frame(width: 32, height: 32)
        .clipShape(.rect(cornerRadius: Self.corner, style: .circular))
        .overlay { RoundedRectangle(cornerRadius: Self.corner, style: .circular).strokeBorder(Ink(opacity: 0.1), lineWidth: 0.5) }
        .animation(.easeInOut(duration: 0.3), value: image.map(ObjectIdentifier.init))
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// An icon that opens into a bar.
private struct Volume: View {
    let song: Song
    let state: PlayerState
    let room: CGFloat
    @Stored private var isDragged = false
    @Stored private var isPointed = false

    private var isOpen: Bool { song.isVolumeOpen }
    private var width: CGFloat { max(0, room - Round.size - 4) }

    var body: some View {
        HStack(spacing: 0) {
            Button { Player.mute() } label: {
                Image(systemName: song.volume == 0 ? "speaker.slash.fill" : "speaker.wave.3.fill", variableValue: song.volume)
                    .font(.system(size: 11, weight: .medium))
                    .opacity(isOpen || isPointed ? 1 : 0.5)
                    .contentTransition(.symbolEffect(.replace.downUp, options: .speed(1.8)))
            }
            .buttonStyle(Round())
            .disabled(!song.hasVolume)
            .accessibilityLabel(song.volume == 0 ? "Unmute" : "Mute")
            Bar(part: song.volume, isThick: true, animation: isDragged ? nil : .easeOut(duration: 0.12))
                .frame(width: isOpen ? width : 0, height: Round.size)
                .opacity(isOpen ? 1 : 0)
                .padding(.leading, isOpen ? 4 : 0)
                .contentShape(.rect)
                .gesture(DragGesture(minimumDistance: 0)
                    .onChanged { drag in
                        (isDragged, state.isDragging) = (true, true)
                        Player.changeVolume(to: drag.location.x / max(1, width))
                    }
                    .onEnded { _ in
                        (isDragged, state.isDragging) = (false, false)
                        Player.pointAtVolume(isPointed)
                    })
                .allowsHitTesting(isOpen)
                .accessibilityElement()
                .accessibilityLabel("Volume")
                .accessibilityValue("\(Int((song.volume * 100).rounded()))%")
                .accessibilityAdjustableAction { Player.turnVolume(by: $0 == .increment ? 0.05 : -0.05) }
        }
        .frame(width: isOpen ? room : Round.size, height: Round.size, alignment: .leading)
        .contentShape(.rect)
        .onHover {
            isPointed = $0
            Player.pointAtVolume($0 || isDragged)
        }
    }
}

private struct Bar: View {
    let part: Double, isThick: Bool, animation: Animation?
    var body: some View {
        GeometryReader { area in
            ZStack(alignment: .leading) {
                Capsule().fill(Ink(opacity: 0.14))
                Rectangle().fill(Ink(opacity: 0.8))
                    .frame(width: max(0, area.size.width * min(max(part, 0), 1)))
                    .animation(animation, value: part)
            }
            .frame(height: isThick ? 6 : 4)
            .clipShape(.capsule)
            .frame(maxHeight: .infinity)
            .animation(.spring(response: 0.25, dampingFraction: 0.8), value: isThick)
        }
    }
}

private struct Progress: View {
    let song: Song
    let state: PlayerState
    @Stored private var dragged: Double?
    @Stored private var width: CGFloat = 1
    @Stored private var isPointed = false

    var body: some View {
        // Nothing has to be drawn again while it's out of sight or paused.
        TimelineView(.periodic(from: .now, by: song.isPlaying && state.isOpen ? 0.5 : 3600)) { context in
            let position = dragged ?? song.position(at: max(context.date, song.moment))
            VStack(spacing: 2) {
                Bar(part: position / song.length, isThick: isPointed || dragged != nil, animation: dragged == nil && song.isPlaying ? .linear(duration: 0.5) : nil)
                    .frame(height: 12)
                HStack {
                    Text(time(position)).contentTransition(.identity)
                    Spacer()
                    Text(time(song.length))
                }
                .font(.system(size: 10).monospacedDigit())
                .foregroundStyle(.secondary)
            }
        }
        // The times count too, so a click just below the bar doesn't go to the tab.
        .contentShape(.rect)
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = max(1, $0) }
        .onHover { isPointed = $0 && song.canSeek }
        .gesture(DragGesture(minimumDistance: 0)
            .onChanged { drag in
                guard song.canSeek else { return }
                state.isDragging = true
                dragged = song.length * min(max(drag.location.x / width, 0), 1)
            }
            .onEnded { _ in
                if let dragged { Player.go(to: dragged) }
                dragged = nil
                state.isDragging = false
            })
        .accessibilityElement()
        .accessibilityLabel("Position")
        .accessibilityValue(time(song.position(at: .now)))
        .accessibilityAdjustableAction { direction in
            guard song.canSeek else { return }
            Player.jump(direction == .increment ? 10 : -10)
        }
    }

    private func time(_ seconds: Double) -> String {
        Duration.seconds(seconds.rounded(.down)).formatted(.time(pattern: seconds >= 3600 ? .hourMinuteSecond : .minuteSecond))
    }
}
