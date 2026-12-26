// The search field above Radian's settings sidebar. It's drawn like one of Radian's cards, and lines up with the rows below it.
import AppKit

@objc(RTSearchField) final class SearchField: NSView, NSTextFieldDelegate {
    private static let height: CGFloat = 34, gap: CGFloat = 10  // to the first row
    private static var room: CGFloat { height + gap }
    private static let duration = 0.25

    private let glyph = NSImageView(), text = Text(), clearButton = NSButton(), card = CALayer(), outline = CALayer()

    // MARK: In the sidebar

    @objc(fieldIn:) static func field(in sidebar: NSView) -> SearchField? { sidebar.subviews.lazy.compactMap { $0 as? SearchField }.first }

    /// Something else was chosen, so typing ends too.
    static func clear() {
        for field in RTViews(RTRadianSettingsSidebar).compactMap(field) {
            field.string = ""
            if field.isFocused { field.window?.makeFirstResponder(nil) }
        }
    }

    /// Puts the field in the sidebar and moves the rows down for it, or the reverse.
    @objc(show:in:animated:) static func show(_ shows: Bool, in sidebar: NSView, animated: Bool) {
        let old = field(in: sidebar)
        guard shows != (old != nil), let scroll = (RTObject(sidebar, "scroll") as? NSView).flatMap({ RTObject($0, "scrollView") as? NSScrollView }) else { return }
        let atTop = scroll.contentView.bounds.minY <= -scroll.contentInsets.top
        let field = old ?? SearchField(frame: NSRect(x: 12, y: scroll.contentInsets.top, width: sidebar.bounds.width - 24, height: height))
        if shows { sidebar.addSubview(field) }
        scroll.contentInsets.top += shows ? room : -room
        fade(scroll, below: shows ? field : nil)

        if atTop { scroll.contentView.setBoundsOrigin(NSPoint(x: 0, y: -scroll.contentInsets.top)) }
        guard animated, sidebar.window?.isVisible == true, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else {
            if !shows { field.removeFromSuperview() }
            return
        }
        let curve = CAMediaTimingFunction(controlPoints: 0.2, 0.8, 0.2, 1)
        if atTop, let rows = scroll.documentView?.layer {
            // They're in their new place already, so they only have to look like they're on their way.
            let slide = CABasicAnimation(keyPath: "transform.translation.y")
            slide.fromValue = shows ? -room : room
            slide.toValue = 0
            slide.duration = duration
            slide.timingFunction = curve
            rows.add(slide, forKey: "RadianTweaks.slide")
        }
        // The field comes from under the window's buttons.
        let place = field.frame.origin, away = NSPoint(x: place.x, y: place.y - 12)
        if shows { field.alphaValue = 0; field.setFrameOrigin(away) }
        NSAnimationContext.runAnimationGroup { animation in
            animation.duration = duration
            animation.timingFunction = curve
            field.animator().alphaValue = shows ? 1 : 0
            field.animator().setFrameOrigin(shows ? place : away)
        } completionHandler: {
            if !shows { field.removeFromSuperview() }
        }
    }

    /// Rows that scroll up disappear before they reach the field.
    private static func fade(_ scroll: NSScrollView, below field: SearchField?) {
        guard let field, let rows = scroll.documentView, rows.frame.height + scroll.contentInsets.top > scroll.bounds.height else {
            scroll.layer?.mask = nil  // nothing to scroll
            return
        }
        let mask = scroll.layer?.mask as? CAGradientLayer ?? CAGradientLayer()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        mask.frame = CGRect(origin: .zero, size: scroll.bounds.size)
        let end = field.frame.maxY + gap, all = scroll.bounds.height
        mask.colors = [CGColor.clear, CGColor.clear, CGColor.black, CGColor.black]
        mask.locations = [0, field.frame.maxY / all, end / all, 1].map { NSNumber(value: $0) }
        // Which way is up depends on the layer.
        let flipped = scroll.layer?.contentsAreFlipped() == true
        (mask.startPoint, mask.endPoint) = flipped ? (CGPoint(x: 0.5, y: 0), CGPoint(x: 0.5, y: 1)) : (CGPoint(x: 0.5, y: 1), CGPoint(x: 0.5, y: 0))
        scroll.layer?.mask = mask
        CATransaction.commit()
    }

    /// Called when Radian has laid out its sidebar.
    @objc(layOutIn:) static func layOut(in sidebar: NSView) {
        guard let field = field(in: sidebar), let scroll = (RTObject(sidebar, "scroll") as? NSView).flatMap({ RTObject($0, "scrollView") as? NSScrollView }) else { return }
        fade(scroll, below: field)
    }

    // MARK: The field

    private final class Text: NSTextField {
        override func becomeFirstResponder() -> Bool {
            guard super.becomeFirstResponder() else { return false }
            (superview as? SearchField)?.isFocused = true
            return true
        }
    }

    private var string: String {
        get { text.stringValue }
        set { text.stringValue = newValue; changed() }
    }

    private override init(frame: NSRect) {
        super.init(frame: frame)
        autoresizingMask = [.width]
        wantsLayer = true
        outline.borderWidth = 1
        for part in [outline, card] {
            part.cornerCurve = .continuous
            layer?.addSublayer(part)
        }

        glyph.image = NSImage(data: Data("""
            <svg xmlns='http://www.w3.org/2000/svg' width='22' height='22' viewBox='0 0 44 44'>
            <g fill='none' stroke='black' stroke-width='3' stroke-linecap='round'><circle cx='20' cy='20' r='9'/><path d='M27 27L34 34'/></g></svg>
            """.utf8))
        glyph.image?.isTemplate = true
        glyph.contentTintColor = .secondaryLabelColor
        glyph.frame = NSRect(x: 8, y: 6, width: 22, height: 22)  // where the rows have their icons

        text.isBordered = false
        text.drawsBackground = false
        text.focusRingType = .none
        text.font = .systemFont(ofSize: 13)
        text.placeholderString = "Search"
        text.cell?.isScrollable = true
        text.cell?.wraps = false
        text.delegate = self
        text.setAccessibilitySubrole(.searchField)
        text.setAccessibilityLabel("Search Settings")
        text.frame = NSRect(x: 34, y: 9, width: frame.width - 34 - 30, height: 16)
        text.autoresizingMask = [.width]

        clearButton.isBordered = false
        clearButton.image = NSImage(systemSymbolName: "xmark.circle.fill", accessibilityDescription: "Clear")
        clearButton.symbolConfiguration = .init(pointSize: 13, weight: .regular)
        clearButton.contentTintColor = .secondaryLabelColor
        clearButton.target = self
        clearButton.action = #selector(clearText)
        clearButton.refusesFirstResponder = true
        clearButton.frame = NSRect(x: frame.width - 28, y: 7, width: 20, height: 20)
        clearButton.autoresizingMask = [.minXMargin]
        clearButton.alphaValue = 0
        clearButton.isEnabled = false

        for view in [glyph, text, clearButton] { addSubview(view) }
    }

    required init?(coder: NSCoder) { nil }
    override var isFlipped: Bool { true }
    override var mouseDownCanMoveWindow: Bool { false }
    override func mouseDown(with event: NSEvent) { focus() }
    override func resetCursorRects() { addCursorRect(NSRect(x: 0, y: 0, width: clearButton.frame.minX, height: bounds.height), cursor: .iBeam) }

    private var isFocused = false {
        didSet {
            needsDisplay = true
            if let clicks { NSEvent.removeMonitor(clicks) }
            // Most of Settings doesn't take the focus when it's clicked, so typing wouldn't end. The click still does what it does.
            clicks = !isFocused ? nil : NSEvent.addLocalMonitorForEvents(matching: .leftMouseDown) { [weak self] event in
                if let self, event.window === window, !bounds.contains(convert(event.locationInWindow, from: nil)) { window?.makeFirstResponder(nil) }
                return event
            }
        }
    }
    private var clicks: Any?
    private func focus() { window?.makeFirstResponder(text) }

    override var wantsUpdateLayer: Bool { true }
    override func updateLayer() {
        // The same as Radian's cards, whose line is outside them in light mode.
        let dark = effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
        card.backgroundColor = CGColor(gray: 1, alpha: dark ? 0.05 : 0.75)
        card.cornerRadius = 12
        card.frame = bounds
        outline.borderColor = CGColor(gray: dark ? 1 : 0, alpha: isFocused ? 0.2 : 0.08)
        outline.cornerRadius = dark ? 12 : 13
        outline.frame = dark ? bounds : bounds.insetBy(dx: -1, dy: -1)
    }

    override func viewWillMove(toWindow window: NSWindow?) {
        super.viewWillMove(toWindow: window)
        if window == nil { isFocused = false }
    }

    override func setFrameSize(_ size: NSSize) {
        super.setFrameSize(size)
        needsDisplay = true
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        guard event.modifierFlags.intersection(.deviceIndependentFlagsMask) == .command, event.charactersIgnoringModifiers == "f" else { return super.performKeyEquivalent(with: event) }
        focus()
        return true
    }

    // MARK: Typing

    private func changed() {
        let hasText = !string.isEmpty
        clearButton.isEnabled = hasText
        clearButton.animator().alphaValue = hasText ? 1 : 0
    }

    @objc private func clearText() {
        string = ""
        search()
    }

    private func search() { if let controller = window?.windowController { Search.search(for: string, in: controller) } }

    func controlTextDidChange(_ notification: Notification) {
        changed()
        search()
    }

    func controlTextDidEndEditing(_ notification: Notification) { isFocused = false }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy command: Selector) -> Bool {
        switch command {
        case #selector(cancelOperation): string.isEmpty ? _ = window?.makeFirstResponder(nil) : clearText()
        case #selector(insertNewline): if let controller = window?.windowController { Search.openBest(in: controller) }
        default: return false
        }
        return true
    }
}
