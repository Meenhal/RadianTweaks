// Adds Tweaks to the pages Radian's settings window shows.
//
// Radian describes its settings as plain values: a list of sidebar sections, and the page
// that's open with its sections and rows. Its own views draw whatever those say. So Tweaks is
// added to the values, and Radian does the rest, exactly as it does for its own pages.
import AppKit
import Observation

private struct Row {
    enum Control {
        case toggle(isOn: Bool, set: (Bool) -> Void)
        case button(String, action: () -> Void)
        case value(String)
    }
    var id: String, title: String, info: String? = nil, isEnabled = true
    var control: Control
}

private struct Card { var id: String, header: String? = nil, rows: [Row], footer: String? = nil }

// Laid out like the values of SettingsControl's cases. Closures have to be stored inside a
// struct, because Swift changes their shape when it handles them generically.
private struct ToggleValue { var isOn: Bool; var set: (Bool) -> Void }
private struct ButtonValue { var title: String; var destructive = false; var action: () -> Void }

/// Radian draws its settings again when this changes, like it does for its own settings.
@Observable private final class Changes {
    var count = 0
    init() {
        NotificationCenter.default.addObserver(forName: .RTStateChanged, object: nil, queue: nil) { [unowned self] _ in count += 1 }
    }
}

@objc(RTPage) final class Page: NSObject {
    private static let path = ["radianTweaks"], title = "Tweaks"
    /// One of the icons Radian draws for its settings, on a colored tile.
    private static let symbol = "browserDevelopment"
    private static let changes = Changes()

    // MARK: Radian's types

    private static let sectionsType = property("sections", of: RTRadianSettingsSidebar)
    private static let pageType = _typeByName("6Radian12SettingsPageV")

    private static func property(_ name: String, of owner: String) -> Any.Type? {
        RTClass(owner).flatMap(Layout.fields(ofClass:))?.first { $0.name == name }?.type
    }

    /// Whether this version of Radian describes its settings in a way we can add to.
    @objc static let isSupported: Bool = {
        func has(_ type: Any.Type?, _ expected: [String: Any.Type]) -> Bool {
            guard let type else { return false }
            let fields = Layout.fields(ofStruct: type)
            return expected.allSatisfy { name, type in fields.contains { $0.name == name && $0.type == type } }
        }
        func type(_ name: String, in owner: Any.Type?) -> Any.Type? { owner.flatMap { Layout.fields(ofStruct: $0).first { $0.name == name }?.type } }

        let sidebar = sectionsType.flatMap(Layout.element), item = type("items", in: sidebar).flatMap(Layout.element)
        let section = type("sections", in: pageType).flatMap(Layout.element), row = type("rows", in: section).flatMap(Layout.element)
        guard has(item, ["title": String.self]), let id = type("page", in: item), has(id, ["path": [String].self]),
              has(pageType, ["id": id, "title": String.self, "isLoading": Bool.self]),
              has(section, ["id": String.self, "header": String?.self, "footer": String?.self]),
              has(row, ["id": String.self, "title": String.self, "info": String?.self, "isEnabled": Bool.self]),
              type("stack", in: property("navigation", of: RTRadianSettingsController)).flatMap(Layout.element) == id else { return false }

        guard let optionalIcon = type("icon", in: item), type("icon", in: pageType) == optionalIcon, let icon = Layout.wrapped(optionalIcon),
              let symbols = Layout.enumCase("settings", of: icon)?.type, Layout.size(symbols) == 1, Layout.isPlain(symbols),
              Layout.enumCase(symbol, of: symbols) != nil else { return false }

        guard let control = type("control", in: row) else { return false }
        return Layout.enumCase("toggle", of: control)?.type == (Bool, set: (Bool) -> Void).self
            && Layout.enumCase("button", of: control)?.type == (String, destructive: Bool, action: () -> Void).self
            && Layout.enumCase("value", of: control)?.type == String.self
    }()

    /// The classes of the arrays that hold the sidebar's sections and the open pages.
    @objc static let sectionsStorage: AnyClass = storage(sectionsType!)
    @objc static let pagesStorage: AnyClass = storage(array(of: pageType!))

    private static func array(of element: Any.Type) -> Any.Type {
        func array<T>(_: T.Type) -> Any.Type { [T].self }
        return _openExistential(element, do: array)
    }

    private static func storage(_ array: Any.Type) -> AnyClass {
        func storage<T>(_: T.Type) -> AnyClass {
            var array: [T] = []
            array.reserveCapacity(1)
            return type(of: unsafeBitCast(array, to: AnyObject.self))
        }
        return _openExistential(Layout.element(array)!, do: storage)
    }

    // MARK: Adding Tweaks

    private static func stack(of controller: NSObject) -> Value { Value(controller, "navigation")!["stack"]! }

    /// Whether Tweaks is the page to show.
    @objc static func isOpen(in controller: NSObject) -> Bool { stack(of: controller).elements.first?["path"]!.get() == path }

    /// Called with the arrays Radian just filled in and is about to show. Radian doesn't know the
    /// Tweaks page, so when that's the one to show it has gone back to its first page by now.
    @objc static func add(toSections sections: UnsafeMutableRawPointer, pages: UnsafeMutableRawPointer, of controller: NSObject, open: Bool) {
        _ = changes.count
        let all = Value(sectionsType!, at: sections, in: controller), list = all.elements
        guard let items = list.last?["items"], let template = items.elements.last else { return }
        let item = Value(copying: template), id = item["page"]!
        id["path"]!.set(path)
        item["title"]!.set(title)
        setIcon(item["icon"]!)
        items.set(elements: items.elements + [item])
        all.set(elements: list)

        guard open else { return }
        let shown = Value(array(of: pageType!), at: pages, in: controller)
        guard let first = shown.elements.first, let page = page(like: first, id: id) else { return }
        shown.set(elements: [page])
        stack(of: controller).set(elements: [id])
    }

    private static func setIcon(_ icon: Value) {
        let symbols = Layout.enumCase("settings", of: Layout.wrapped(icon.type)!)!.type!
        icon.set(case: "settings", UInt8(Layout.enumCase(symbol, of: symbols)!.tag))
    }

    /// A copy without anything that can be left out.
    private static func blank(_ template: Value) -> Value {
        let value = Value(copying: template)
        for field in Layout.fields(ofStruct: value.type) { value[field.name]!.clear() }
        return value
    }

    private static func page(like template: Value, id: Value) -> Value? {
        guard let section = template["sections"]!.elements.first(where: { !$0["rows"]!.elements.isEmpty }) else { return nil }
        let row = section["rows"]!.elements[0], page = blank(template)
        page["id"]!.set(id)
        page["title"]!.set(title)
        page["isLoading"]!.set(false)
        setIcon(page["icon"]!)
        page["sections"]!.set(elements: cards.map { card in
            let value = blank(section)
            value["id"]!.set(card.id)
            value["header"]!.set(card.header)
            value["footer"]!.set(card.footer)
            value["rows"]!.set(elements: card.rows.map { make($0, like: row) })
            return value
        })
        return page
    }

    private static func make(_ row: Row, like template: Value) -> Value {
        let value = blank(template), control = value["control"]!
        value["id"]!.set(row.id)
        value["title"]!.set(row.title)
        value["info"]!.set(row.info)
        value["isEnabled"]!.set(row.isEnabled)
        switch row.control {
        case .toggle(let isOn, let set): control.set(case: "toggle", ToggleValue(isOn: isOn, set: set))
        case .button(let title, let action): control.set(case: "button", ButtonValue(title: title, action: action))
        case .value(let text): control.set(case: "value", text)
        }
        return value
    }

    private static var cards: [Card] {
        let safe = RTSafeMode != .off, running = !safe && !RTPaused()
        var cards = [safe
            ? Card(id: "safe", rows: [Row(id: "safe", title: "Safe Mode", control: .button("Turn Off") { RTLeaveSafeMode() })],
                   footer: "Tweaks are off because Radian crashed twice.")
            : Card(id: "main", rows: [Row(id: "main", title: "Enable Tweaks", control: .toggle(isOn: !RTPaused()) { RTSetPaused(!$0) })])]
        for patch in UnsafeBufferPointer(start: RTPatches, count: RTPatchCount).compactMap({ $0 }) {
            let section = RTPatchSection(patch)!
            let row = Row(id: RTPatchKey(patch), title: RTPatchTitle(patch), info: RTPatchDetail(patch), isEnabled: running && RTSwitchWorks(patch),
                          control: RTPatchUnavailable(patch) ? .value("Needs an update") : .toggle(isOn: RTSavedOn(patch)) { RTSavePatch(patch, $0) })
            if cards.last?.header == section { cards[cards.count - 1].rows.append(row) } else { cards.append(Card(id: section, header: section, rows: [row])) }
        }
        guard !RTRadianUpdatesItself() else {
            cards.append(Card(id: "updates", header: "Updates", rows: updates))
            return cards
        }
        let radian = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? ""
        cards.append(Card(id: "updates", header: "Updates", rows: updates + [
            Row(id: "radian", title: "Radian \(radian)", control: RTNewerRadian() == nil && RTRadianChecked() != nil ? .value("Up to date")
                : .button(RTNewerRadian() == nil ? "Check for Updates" : "Relaunch to Update") { RTUpdateRadian() }),
        ], footer: updateNote))
        return cards
    }

    private static var updateNote: String {
        if let newer = RTNewerRadian() { return "Radian \(newer) is out. Radian opens without tweaks to install it, and they come back when it’s done." }
        if let checked = RTRadianChecked() { return "Checked \(checked.formatted(.relative(presentation: .named))). Radian checks each time it opens." }
        return "Radian hasn’t checked for updates in a while. Checking now reopens it for a few seconds."
    }

    private static var updates: [Row] {
        guard let version = RTInstalledVersion() else {
            return [Row(id: "version", title: "RadianTweaks", control: .value("Built from source"))]
        }
        let waiting = RTWaitingVersion()
        return [
            Row(id: "version", title: "RadianTweaks", control: waiting.map { .button("Relaunch for \($0)") { RTRelaunchToUpdate() } } ?? .value(version)),
            Row(id: "auto", title: "Update RadianTweaks Automatically", control: .toggle(isOn: RTAutoUpdate()) { RTSetAutoUpdate($0) }),
        ]
    }

    // MARK: Arrow keys

    /// Radian's arrow keys only know its own pages, so this handles moving to and from Tweaks.
    @objc static func moveSelection(by step: Int, in sidebar: NSView) -> Bool {
        let pages = Value(sidebar, "sections")!.elements.flatMap { $0["items"]!.elements }.compactMap { $0["page"]!["path"]!.get([String].self) }
        let rows = RTViews(RTRadianSettingsSidebarRow).filter { $0.isDescendant(of: sidebar) }
        guard let selected = rows.first(where: { RTBool($0, "isSelected") }).flatMap(page), let index = pages.firstIndex(of: selected),
              let tweaks = pages.firstIndex(of: path), index == tweaks || index + step == tweaks else { return false }
        if pages.indices.contains(index + step) { _ = rows.first { page($0) == pages[index + step] }?.accessibilityPerformPress() }
        return true
    }

    private static func page(_ row: NSView) -> [String]? {
        Value(row, "item")?.unwrapped?["page"]?["path"]?.get()
    }
}
