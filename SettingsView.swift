// Settings window (HIG settings.md): toolbar panes Look, Channels, General; title follows the pane; last pane restored;
// no minimise/zoom. One fixed size for every pane (user's choice over settings.md's "accommodates the size of the
// current pane"). Controls on the leading side, a small preview on the trailing side (layout.md: most important items
// near the top and leading side).
// Previews are schematic mocks drawn with SwiftUI shapes, like the thumbnails in System Settings: they appear at once
// (loading.md: "Show something as soon as possible") and follow every option as it changes. No real frames are rendered.
import AppKit
import ServiceManagement
import SwiftUI
import UniformTypeIdentifiers

/// the same for every pane; the height is set when the window opens to just fit General (the tallest pane), so its
/// space below the last row matches the 20 pt above the first on any macOS
var settingsSize = CGSize(width: 680, height: 460)

// MARK: model

final class SettingsModel: ObservableObject {
    @Published var s = Prefs.shared.settings { didSet { if s != oldValue { Prefs.shared.settings = s; changed(old: oldValue) } } }
    @Published var channels: [Channel] = []
    @Published var selected: String?   // channel open in the Channels pane
    /// folders folded shut in the Channels list (only how the list looks; the TV is not affected)
    @Published var collapsed = Set(UserDefaults.standard.stringArray(forKey: "collapsedFolders") ?? []) {
        didSet { UserDefaults.standard.set(Array(collapsed), forKey: "collapsedFolders") }
    }
    let radio: Radio
    var link: () -> String = { "" }
    var onPort: (Int) -> Void = { _ in }
    private var logos: [String: (version: String, image: NSImage?)] = [:]   // one per channel, the current version

    init(radio: Radio) { self.radio = radio; refreshChannels() }

    func refreshChannels() {
        channels = radio.allChannels
        if selected == nil || !channels.contains(where: { $0.slug == selected }) { selected = channels.first?.slug }
    }

    /// the small picture in the channel list: the icon alone (the name is right next to it), or the user's picture
    func badge(_ c: Channel) -> NSImage {
        if s.channels[c.slug]?.logo == "file", let l = logo(c) { return l }
        return iconImage(iconFor(c), logoColour(c), 22)
    }
    func setLogo(_ slug: String, _ v: String?) { s.channels[slug, default: ChannelPrefs()].logo = v }
    func colour(_ c: Channel) -> Binding<Color> {
        Binding(get: { Color(logoColour(c)) }, set: { v in
            if let cg = NSColor(v).usingColorSpace(.sRGB)?.cgColor { self.s.channels[c.slug, default: ChannelPrefs()].colour = hexString(cg) }
        })
    }
    /// asks for a PNG (or SVG, where macOS can draw it: 13 and later), keeps a 512 px PNG copy as the channel's logo
    func chooseLogo(for slug: String) {
        let p = NSOpenPanel()
        p.allowedContentTypes = [.png] + (NSImage.imageTypes.contains(UTType.svg.identifier) ? [.svg] : [])
        p.message = "Choose a logo for this channel: a PNG" + (p.allowedContentTypes.count > 1 ? " or SVG" : "") + ". A see-through background looks best on the TV."
        guard p.runModal() == .OK, let u = p.url, let img = NSImage(contentsOf: u), img.size.width > 0, img.size.height > 0 else { return }
        // fit into 512 x 512, see-through around it
        let S = 512.0, k = min(S / img.size.width, S / img.size.height), w = img.size.width * k, h = img.size.height * k
        let c = bitmap(Int(S), Int(S)); c.interpolationQuality = .high
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: c, flipped: false)
        img.draw(in: NSRect(x: (S - w) / 2, y: (S - h) / 2, width: w, height: h))
        NSGraphicsContext.restoreGraphicsState()
        guard let out = c.makeImage(), let dst = CGImageDestinationCreateWithURL(logoFile(slug) as CFURL, UTType.png.identifier as CFString, 1, nil) else { return }
        CGImageDestinationAddImage(dst, out, nil)
        guard CGImageDestinationFinalize(dst) else { return }
        s.channels[slug, default: ChannelPrefs()].logo = "file"
        objectWillChange.send()   // same setting as before when replacing a picture: still show the new one
    }

    func logo(_ c: Channel) -> NSImage? {
        let v = logoVersion(c)
        if let hit = logos[c.slug], hit.version == v { return hit.image }
        let l = channelLogo(c).flatMap(NSImage.init(data:)); logos[c.slug] = (v, l); return l
    }

    private func changed(old: Settings) {
        if s.port != old.port { onPort(s.port) }
        if s.keepAwake != old.keepAwake { radio.updateAwake() }
        let orderChanged = s.order != old.order || s.sort != old.sort || s.byFolder != old.byFolder || s.folderOrder != old.folderOrder
        if orderChanged { channels = ordered(channels, s.order, sort: s.sort, byFolder: s.byFolder, folders: s.folderOrder) }
        if s.hidden != old.hidden || orderChanged { radio.changed() }
    }

    /// the look channel `slug` uses (its own, or the default)
    func lookOf(_ slug: String) -> Look { s.channels[slug]?.look ?? s.style.look }

    /// the Look picker: layouts only ("" = default). While the channel plays its own video it shows the layout it goes back to
    func layout(_ slug: String) -> Binding<String> {
        Binding(get: { let l = self.s.channels[slug]?.look; return l == nil || l == .video ? "" : l!.rawValue },
                set: { v in self.s.channels[slug, default: ChannelPrefs()].look = Look(rawValue: v) })
    }
    /// the Your video switch; the file is picked with its own button. Off goes back to the default look, keeping the file.
    /// On without a file shows the default look until one is chosen (Prefs.look falls back)
    func videoOn(_ slug: String) -> Binding<Bool> {
        Binding(get: { self.s.channels[slug]?.look == .video },
                set: { on in self.s.channels[slug, default: ChannelPrefs()].look = on ? .video : nil })
    }
    /// the channel name switch: set to the same as the default = follow the default again
    func channelName(_ slug: String) -> Binding<Bool> {
        Binding(get: { self.s.style(for: slug).channelName }, set: { v in
            var cp = self.s.channels[slug] ?? ChannelPrefs()
            cp.channelName = v == self.s.style.channelName ? nil : v
            self.s.channels[slug] = cp
        })
    }
    /// the channels a move can shuffle among: the same folder when grouped by folder, otherwise all of them
    func scope(of slug: String) -> [Int] {
        guard let c = channels.first(where: { $0.slug == slug }) else { return [] }
        return channels.indices.filter { !s.byFolder || channels[$0].group == c.group }
    }
    /// moves within a folder (or the whole list). Any move switches the sort to Custom, with the list as it now stands
    /// as the custom order; the TV numbers channels in this order
    func move(in group: String?, _ from: IndexSet, to: Int) {
        var list = channels
        let idx = list.indices.filter { group == nil || list[$0].group == group }
        var sub = idx.map { list[$0] }
        sub.move(fromOffsets: from, toOffset: to)
        for (k, i) in idx.enumerated() { list[i] = sub[k] }
        s.order = list.map(\.slug); s.sort = .custom
    }
    /// list ids: a channel's slug, or "folder:" + folder name for a folder row
    static func folderID(_ name: String) -> String { "folder:" + name }
    static func folderName(_ id: String) -> String? { id.hasPrefix("folder:") ? String(id.dropFirst(7)) : nil }

    /// moves a channel within its scope, or a folder among the folders, to `pos` (clamped): 0 = top, Int.max = bottom
    func move(_ id: String, to pos: Int) {
        if let f = SettingsModel.folderName(id) {
            var names = folders.map(\.name)
            guard let i = names.firstIndex(of: f) else { return }
            names.remove(at: i); names.insert(f, at: max(0, min(names.count, pos)))
            s.folderOrder = names
            return
        }
        let sc = scope(of: id)
        guard let i = sc.firstIndex(where: { channels[$0].slug == id }) else { return }
        let j = max(0, min(sc.count - 1, pos))
        if i != j { move(in: s.byFolder ? channels[sc[i]].group : nil, IndexSet(integer: i), to: j > i ? j + 1 : j) }
    }
    func move(_ id: String, by step: Int) { if let p = place(id) { move(id, to: p.0 + step) } }
    /// where a channel sits in its scope, or a folder among the folders: (index, count)
    func place(_ id: String?) -> (Int, Int)? {
        guard let id = id else { return nil }
        if let f = SettingsModel.folderName(id) { return folders.firstIndex { $0.name == f }.map { ($0, folders.count) } }
        let sc = scope(of: id)
        return sc.firstIndex { channels[$0].slug == id }.map { ($0, sc.count) }
    }
    /// folders in list order, each with its channels (only used when grouped by folder)
    var folders: [(name: String, channels: [Channel])] {
        var out: [(name: String, channels: [Channel])] = []
        for c in channels { if out.last?.name == c.group { out[out.count - 1].channels.append(c) } else { out.append((c.group, [c])) } }
        return out
    }
    /// the grouped list as one run of rows: each folder's row, then its channels (so folders can be dragged too)
    var rows: [String] {
        folders.flatMap { [SettingsModel.folderID($0.name)] + (collapsed.contains($0.name) ? [] : $0.channels.map(\.slug)) }
    }
    func toggle(_ folder: String) { if collapsed.contains(folder) { collapsed.remove(folder) } else { collapsed.insert(folder) } }
    /// a drag in the grouped list: a folder lands among the folders, a channel stays inside its own folder
    func dragGrouped(_ from: IndexSet, to t: Int) {
        dragGrouped_(from, to: t)
    }
    /// SwiftUI reports a drop on the list's top edge, just above the first row, as "after the last row" (seen with a
    /// real mouse: 17 of 17). A drop "at the end" while the pointer is at the top of the list means the top.
    static func dropIndex(_ t: Int, count: Int) -> Int {
        guard t == count, let w = NSApp.keyWindow else { return t }
        let top = w.contentLayoutRect.maxY, y = w.mouseLocationOutsideOfEventStream.y
        return top - y < 24 ? 0 : t
    }
    private func dragGrouped_(_ from: IndexSet, to t: Int) {
        guard let i = from.first else { return }
        let rows = self.rows, t = SettingsModel.dropIndex(t, count: rows.count), id = rows[i], before = rows[..<t].enumerated().filter { $0.offset != i }.map(\.element)
        if SettingsModel.folderName(id) != nil {
            move(id, to: before.filter { SettingsModel.folderName($0) != nil }.count)
        } else if let c = channels.first(where: { $0.slug == id }) {
            move(id, to: before.filter { b in channels.first { $0.slug == b }?.group == c.group }.count)
        }
    }

    func onTV(_ slug: String) -> Binding<Bool> {
        Binding(get: { !self.s.hidden.contains(slug) }, set: { on in if on { self.s.hidden.remove(slug) } else { self.s.hidden.insert(slug) } })
    }
    func chooseVideo(for slug: String) { if let p = chooseVideo() { s.channels[slug, default: ChannelPrefs()].video = p; s.channels[slug]?.look = .video } }
    private func chooseVideo() -> String? {
        let p = NSOpenPanel()
        p.allowedContentTypes = [.movie]
        p.message = "Choose a video to play behind the songs. It loops, and its own sound isn't used."
        return p.runModal() == .OK ? p.url?.path : nil
    }
}

// MARK: window

final class SettingsTabs: NSTabViewController {
    var ready = false   // adding the first pane selects it: don't let that overwrite the remembered pane
    override func tabView(_ tabView: NSTabView, didSelect item: NSTabViewItem?) {
        super.tabView(tabView, didSelect: item)
        if ready { UserDefaults.standard.set(selectedTabViewItemIndex, forKey: "settingsPane") }   // reopen on the last pane
        view.window?.title = item?.label ?? "Telly FM Settings"
        DispatchQueue.main.async { self.view.window?.makeFirstResponder(nil) }   // don't drop people into the port field
    }
}

enum SettingsWindow {
    private static var window: NSWindow?
    private static var model: SettingsModel?

    /// While Settings is open Telly FM is a normal app: a Dock icon and its own menu bar (Telly FM, Edit, Window),
    /// so ⌘C/⌘V/⌘A work in its text fields and ⌘Q/⌘W/⌘H do what people expect. A menu-bar-only app never gets the
    /// menu bar. Back to menu-bar-only when the window closes.
    private static func becomeRegular() {
        if NSApp.mainMenu == nil {
            let bar = NSMenu()
            func sub(_ title: String, _ items: [NSMenuItem]) { let i = NSMenuItem(), m = NSMenu(title: title); items.forEach(m.addItem); i.submenu = m; bar.addItem(i) }
            func item(_ t: String, _ a: Selector, _ k: String, _ target: AnyObject? = nil, _ mods: NSEvent.ModifierFlags = .command) -> NSMenuItem {
                let i = NSMenuItem(title: t, action: a, keyEquivalent: k); i.target = target; i.keyEquivalentModifierMask = mods; return i
            }
            let menu = MenuActions.shared
            sub("Telly FM", [item("About Telly FM", #selector(MenuActions.about), "", menu), .separator(),
                             item("Settings…", #selector(MenuActions.settings), ",", menu), .separator(),
                             item("Hide Telly FM", #selector(NSApplication.hide(_:)), "h"),
                             item("Hide Others", #selector(NSApplication.hideOtherApplications(_:)), "h", nil, [.command, .option]),
                             item("Show All", #selector(NSApplication.unhideAllApplications(_:)), ""), .separator(),
                             item("Quit Telly FM", #selector(NSApplication.terminate(_:)), "q")])
            sub("Edit", [item("Undo", Selector(("undo:")), "z"), item("Redo", Selector(("redo:")), "z", nil, [.command, .shift]), .separator(),
                         item("Cut", #selector(NSText.cut(_:)), "x"), item("Copy", #selector(NSText.copy(_:)), "c"),
                         item("Paste", #selector(NSText.paste(_:)), "v"), item("Select All", #selector(NSText.selectAll(_:)), "a")])
            sub("Window", [item("Close", #selector(NSWindow.performClose(_:)), "w")])
            NSApp.mainMenu = bar
        }
        NSApp.setActivationPolicy(.regular)
    }

    private final class MenuActions: NSObject {
        static let shared = MenuActions()
        @objc func about() { if let m = SettingsWindow.model { SettingsWindow.show(m, pane: 3) } }
        @objc func settings() { if let m = SettingsWindow.model { SettingsWindow.show(m) } }
    }

    /// `pane`: open on this pane (3 = About), otherwise on the last one used
    static func show(_ model: SettingsModel, pane open: Int? = nil) {
        model.refreshChannels()
        if window == nil {
            let fit = NSHostingController(rootView: GeneralPane(m: model).frame(width: settingsSize.width)).view.fittingSize.height
            if fit > 300 { settingsSize.height = fit.rounded(.up) }
            let tabs = SettingsTabs()
            tabs.tabStyle = .toolbar
            func pane<V: View>(_ v: V, _ label: String, _ symbol: String) {
                let host = NSHostingController(rootView: v.frame(width: settingsSize.width, height: settingsSize.height, alignment: .topLeading))
                host.preferredContentSize = settingsSize
                host.title = label   // the tab controller titles the window from the pane's own title
                let item = NSTabViewItem(viewController: host)
                item.label = label
                item.image = NSImage(systemSymbolName: symbol, accessibilityDescription: label)
                tabs.addTabViewItem(item)
            }
            pane(LookPane(m: model), "Look", "paintbrush")
            pane(ChannelsPane(m: model), "Channels", "square.stack")
            pane(GeneralPane(m: model), "General", "gearshape")
            pane(AboutPane(), "About", "info.circle")
            let w = NSWindow(contentViewController: tabs)
            w.styleMask = [.titled, .closable]          // no minimise or zoom for settings
            w.toolbar?.allowsUserCustomization = false
            w.isReleasedWhenClosed = false
            tabs.selectedTabViewItemIndex = min(3, max(0, UserDefaults.standard.integer(forKey: "settingsPane")))
            tabs.ready = true
            w.title = tabs.tabViewItems[tabs.selectedTabViewItemIndex].label
            w.setContentSize(settingsSize)             // the same size for every pane
            w.center()
            window = w
            NotificationCenter.default.addObserver(forName: NSWindow.willCloseNotification, object: w, queue: .main) { _ in
                NSApp.setActivationPolicy(.accessory)
            }
        }
        self.model = model
        becomeRegular()
        if let i = open, let tabs = window?.contentViewController as? NSTabViewController { tabs.selectedTabViewItemIndex = i }
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
        DispatchQueue.main.async { window?.makeFirstResponder(nil) }
    }
}

// MARK: the TV mock

/// A drawn sketch of what a channel looks like on the TV: shapes stand in for the cover and the text, like the
/// previews in System Settings. Coordinates are in hundredths of the width (the screen is 100 x 56.25).
struct TVMock: View {
    let look: Look
    let style: Style
    var hue: Double = 0.95             // tint of the sample "cover" (and the background when it follows the cover)
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        GeometryReader { g in
            let u = g.size.width / 100
            ZStack(alignment: .topLeading) {
                background
                switch look {
                case .stack: stack(u)
                case .centered: centered(u)
                case .side: side(u)
                case .video: video(u)
                }
                if style.channelName {
                    RoundedRectangle(cornerRadius: 0.7 * u).strokeBorder(accent, lineWidth: max(0.5, 0.3 * u))
                        .frame(width: 11 * u, height: 3 * u).offset(x: 6 * u, y: 4.5 * u).transition(.opacity)
                }
            }
        }
        .aspectRatio(16 / 9, contentMode: .fit)
        .clipShape(RoundedRectangle(cornerRadius: 5, style: .continuous))
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.2), value: style)
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.2), value: look)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Sketch of the \(look.title) look on the TV")
    }

    var accent: Color { Color(hue: hue, saturation: 0.45, brightness: 1) }
    var coverFill: LinearGradient {
        LinearGradient(colors: [Color(hue: (hue + 0.04).truncatingRemainder(dividingBy: 1), saturation: 0.55, brightness: 1),
                                Color(hue: (hue + 0.94).truncatingRemainder(dividingBy: 1), saturation: 0.7, brightness: 0.7)],
                       startPoint: .topLeading, endPoint: .bottomTrailing)
    }
    @ViewBuilder var background: some View {
        if look == .video {
            ZStack {  // a landscape stands for "your video"
                LinearGradient(colors: [Color(red: 0.22, green: 0.28, blue: 0.48), Color(red: 0.85, green: 0.52, blue: 0.48)], startPoint: .top, endPoint: .bottom)
                GeometryReader { g in
                    Ellipse().fill(Color(red: 0.16, green: 0.14, blue: 0.26)).frame(width: g.size.width * 0.9, height: g.size.height * 0.5).offset(x: -g.size.width * 0.2, y: g.size.height * 0.62)
                    Ellipse().fill(Color(red: 0.10, green: 0.09, blue: 0.18)).frame(width: g.size.width * 1.0, height: g.size.height * 0.5).offset(x: g.size.width * 0.35, y: g.size.height * 0.7)
                }
            }
        } else if style.coverColour {
            LinearGradient(colors: [Color(hue: hue, saturation: 0.5, brightness: 0.24), Color(hue: hue, saturation: 0.5, brightness: 0.09)],
                           startPoint: .topLeading, endPoint: .bottomTrailing)
        } else {
            Color(white: 0.05)
        }
    }

    func cover(_ size: CGFloat, _ u: CGFloat) -> some View {
        RoundedRectangle(cornerRadius: 0.8 * u).fill(coverFill).frame(width: size * u, height: size * u)
            .shadow(color: .black.opacity(0.35), radius: 1.2 * u, y: 0.6 * u)
    }
    func bar(_ w: CGFloat, _ h: CGFloat, _ color: Color, _ u: CGFloat) -> some View {
        Capsule().fill(color).frame(width: w * u, height: h * u)
    }
    /// label, title, artist, progress bar, up next; `center` lines them up on a middle line
    func textBlock(_ u: CGFloat, center: Bool = false, scale: CGFloat = 1) -> some View {
        VStack(alignment: center ? .center : .leading, spacing: 1.3 * u * scale) {
            bar(7 * scale, 1 * scale, accent.opacity(0.9), u)
            bar(24 * scale, 2.4 * scale, .white.opacity(0.92), u)
            bar(14 * scale, 1.5 * scale, .white.opacity(0.5), u)
            if style.progress {
                ZStack(alignment: .leading) {
                    bar(26 * scale, 0.7 * scale, .white.opacity(0.22), u)
                    bar(11 * scale, 0.7 * scale, .white.opacity(0.9), u)
                }.padding(.top, 0.6 * u).transition(.opacity)
            }
            if style.upNext {
                HStack(spacing: 1 * u) { bar(5 * scale, 0.9 * scale, accent.opacity(0.9), u); bar(15 * scale, 0.9 * scale, .white.opacity(0.4), u) }
                    .padding(.top, 1.2 * u).transition(.opacity)
            }
        }
    }
    func stack(_ u: CGFloat) -> some View {
        ZStack(alignment: .topLeading) {
            cover(21, u).opacity(0.55).offset(x: 72 * u, y: 12 * u)       // next song's cover peeking out
            cover(26, u).offset(x: 63 * u, y: 17 * u)
            textBlock(u).offset(x: 8 * u, y: 26 * u)
        }
    }
    func centered(_ u: CGFloat) -> some View {
        VStack(spacing: 2.4 * u) { cover(22, u); textBlock(u, center: true, scale: 0.9) }
            .frame(width: 100 * u).padding(.top, 6 * u)
    }
    func side(_ u: CGFloat) -> some View {
        HStack(alignment: .center, spacing: 7 * u) { cover(32, u); textBlock(u, scale: 1.1) }
            .frame(width: 100 * u, height: 56.25 * u)
    }
    func video(_ u: CGFloat) -> some View {
        ZStack(alignment: .topLeading) {
            LinearGradient(colors: [.clear, .black.opacity(0.55)], startPoint: .top, endPoint: .bottom).frame(width: 100 * u, height: 22 * u).offset(y: 34.25 * u)
            HStack(alignment: .center, spacing: 2 * u) { cover(9, u); textBlock(u, scale: 0.6) }.offset(x: 5 * u, y: 41 * u)
        }
    }
}

/// a picture that is a choice, the way System Settings shows Appearance: sketch, ring when chosen, name under it
struct LookCard: View {
    let look: Look, style: Style, selected: Bool, action: () -> Void
    var body: some View {
        Button(action: action) {
            VStack(spacing: 6) {
                TVMock(look: look, style: style)
                    .frame(width: 92)
                    .padding(3)
                    .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .strokeBorder(selected ? Color.accentColor : Color.primary.opacity(0.12), lineWidth: selected ? 3 : 1))
                Text(look.title).font(.caption).fontWeight(selected ? .semibold : .regular).foregroundColor(selected ? .primary : .secondary)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(look.title)
        .accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton)
    }
}

/// a titled group of rows on a rounded panel, as in System Settings (macOS 13's grouped Form, drawn so it also
/// looks right on macOS 12)
struct Group_<C: View>: View {
    let title: String, content: C
    init(_ t: String, @ViewBuilder _ c: () -> C) { title = t; content = c() }
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Heading(title).padding(.leading, 4)
            VStack(spacing: 0) { content }
                .padding(.bottom, -1)   // hides the hairline under the last row
                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color(nsColor: .controlBackgroundColor).opacity(0.6)))
                .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(Color.primary.opacity(0.08)))
        }
    }
}

/// one row of a group: name (and a note under it) on the leading side, its control on the trailing side, a hairline
/// between rows
struct FormRow<C: View, B: View>: View {
    let title: String, note: String?, control: C, below: B
    init(_ t: String, _ n: String?, @ViewBuilder _ c: () -> C, @ViewBuilder below b: () -> B) { title = t; note = n; control = c(); below = b() }
    var body: some View {
        VStack(spacing: 0) {
            HStack(alignment: .center, spacing: 12) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(title)
                    below
                    if let n = note { Text(n).font(.caption).foregroundColor(.secondary).fixedSize(horizontal: false, vertical: true) }
                }
                Spacer(minLength: 12)
                control
            }
            .padding(.horizontal, 12).padding(.vertical, 8)
            Divider().padding(.leading, 12)
        }
    }
}
extension FormRow where B == EmptyView {
    init(_ t: String, _ n: String?, @ViewBuilder _ c: () -> C) { self.init(t, n, c, below: { EmptyView() }) }
}

/// small grey section heading, as in System Settings
struct Heading: View {
    let text: String
    init(_ t: String) { text = t }
    var body: some View { Text(text).font(.subheadline.weight(.semibold)).foregroundColor(.secondary) }
}

/// the preview column: the sketch on a quiet tile, a caption under it
struct PreviewColumn: View {
    let mock: TVMock, caption: String
    var width: CGFloat = 232
    var body: some View {
        VStack(spacing: 8) {
            mock.frame(width: width)
                .padding(10)
                .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.primary.opacity(0.05)))
            Text(caption).font(.caption).foregroundColor(.secondary).multilineTextAlignment(.center).frame(width: width)
        }
    }
}

// MARK: Look

struct LookPane: View {
    @ObservedObject var m: SettingsModel
    var body: some View {
        HStack(alignment: .top, spacing: 28) {
            VStack(alignment: .leading, spacing: 22) {
                VStack(alignment: .leading, spacing: 10) {
                    Heading("Layout")
                    HStack(spacing: 12) {
                        ForEach([Look.stack, .centered, .side]) { l in
                            LookCard(look: l, style: m.s.style, selected: m.s.style.look == l) { m.s.style.look = l }
                        }
                    }
                }
                VStack(alignment: .leading, spacing: 8) {
                    Heading("Show")
                    Toggle("Channel name", isOn: $m.s.style.channelName)
                    Toggle("Progress bar", isOn: $m.s.style.progress)
                    Toggle("Up next", isOn: $m.s.style.upNext)
                }
                VStack(alignment: .leading, spacing: 8) {
                    Heading("Background")
                    Picker("Background", selection: $m.s.style.coverColour) {
                        Text("Colour from the album cover").tag(true)
                        Text("Black").tag(false)
                    }.pickerStyle(.radioGroup).labelsHidden()
                }
            }
            .frame(width: 340, alignment: .leading)
            PreviewColumn(mock: TVMock(look: m.s.style.look, style: m.s.style),
                          caption: "Applies to every channel. Changes show on the TV when the next song starts.")
        }
        .padding(24)
    }
}

// MARK: Channels

struct ChannelsPane: View {
    @ObservedObject var m: SettingsModel
    var body: some View {
        if m.channels.isEmpty {
            VStack(spacing: 8) {
                Image(systemName: "music.note.list").font(.system(size: 32)).foregroundColor(.secondary)
                Text("No Channels Yet").font(.headline)
                Text("Telly FM makes a channel from each playlist in Music that has songs stored on this Mac.")
                    .foregroundColor(.secondary).multilineTextAlignment(.center).frame(width: 320)
                Button("Read Playlists Again") { DispatchQueue.global().async { m.radio.reload(); DispatchQueue.main.async { m.refreshChannels() } } }
            }.frame(width: settingsSize.width, height: settingsSize.height)
        } else {
            HStack(spacing: 0) {
                VStack(spacing: 0) {
                    List(selection: $m.selected) {
                        if m.s.byFolder {
                            ForEach(m.rows, id: \.self) { id in
                                if let f = SettingsModel.folderName(id) { folderRow(f) }
                                else if let c = m.channels.first(where: { $0.slug == id }) { row(c) }
                            }
                            .onMove { m.dragGrouped($0, to: $1) }
                        } else {
                            ForEach(m.channels, id: \.slug) { c in row(c) }
                                .onMove { m.move(in: nil, $0, to: SettingsModel.dropIndex($1, count: m.channels.count)) }
                        }
                    }
                    .listStyle(.sidebar)
                    Divider()
                    HStack(spacing: 2) {   // bar under the list, like Finder and Mail sidebars
                        let p = m.place(m.selected), first = p.map { $0.0 == 0 } ?? true, last = p.map { $0.0 == $0.1 - 1 } ?? true
                        bar("arrow.up.to.line", "Move to Top", first) { m.move($0, to: 0) }
                        bar("chevron.up", "Move Up", first) { m.move($0, by: -1) }
                        bar("chevron.down", "Move Down", last) { m.move($0, by: 1) }
                        bar("arrow.down.to.line", "Move to Bottom", last) { m.move($0, to: .max) }
                        Spacer()
                        if m.s.byFolder {
                            let anyOpen = m.folders.contains { !m.collapsed.contains($0.name) }
                            let label = anyOpen ? "Collapse All Folders" : "Expand All Folders"
                            Button { withAnimation(.easeInOut(duration: 0.15)) { m.collapsed = anyOpen ? Set(m.folders.map(\.name)) : [] } } label: {
                                Image(systemName: anyOpen ? "rectangle.compress.vertical" : "rectangle.expand.vertical").frame(width: 20, height: 20)
                            }
                            .help(label).accessibilityLabel(label)
                        }
                        Menu {
                            Picker("Sort By", selection: $m.s.sort) {
                                ForEach(ChannelSort.allCases) { Text($0.title).tag($0) }
                            }.pickerStyle(.inline)
                            Divider()
                            Toggle("Group by Folder", isOn: $m.s.byFolder)
                        } label: { Image(systemName: "arrow.up.arrow.down") }
                            .menuStyle(.borderlessButton).fixedSize().help("Sort Channels").accessibilityLabel("Sort Channels")
                    }
                    .buttonStyle(.borderless)
                    .padding(.horizontal, 8).frame(height: 28)
                }
                .frame(width: 210)
                Divider()
                if let id = m.selected, let f = SettingsModel.folderName(id) { folderDetail(f) }
                else if let slug = m.selected, let c = m.channels.first(where: { $0.slug == slug }) { detail(c) } else { Spacer() }
            }
        }
    }

    func bar(_ symbol: String, _ label: String, _ off: Bool, _ act: @escaping (String) -> Void) -> some View {
        Button { if let sl = m.selected { act(sl) } } label: { Image(systemName: symbol).frame(width: 20, height: 20) }
            .help(label).accessibilityLabel(label).disabled(off)
    }

    func row(_ c: Channel) -> some View {
        let p = m.place(c.slug), first = p.map { $0.0 == 0 } ?? true, last = p.map { $0.0 == $0.1 - 1 } ?? true
        return HStack(spacing: 8) {
            Text(m.s.hidden.contains(c.slug) ? "–" : "\(number(c.slug))")
                .font(.caption.monospacedDigit()).foregroundColor(.secondary).frame(width: 18, alignment: .trailing)
            Image(nsImage: m.badge(c)).resizable().frame(width: 22, height: 22).cornerRadius(5).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 1) {
                Text(c.name).lineLimit(1)
                Text(m.s.hidden.contains(c.slug) ? "Hidden" : lookName(c.slug)).font(.caption).foregroundColor(.secondary).lineLimit(1)
            }
            Spacer(minLength: 4)
            handle
        }
        .padding(.leading, m.s.byFolder ? 10 : 0)   // channels sit under their folder
        .opacity(m.s.hidden.contains(c.slug) ? 0.5 : 1)
        .tag(Optional(c.slug))
        .padding(.vertical, 2)
        .contextMenu {
            Button("Move to Top") { m.move(c.slug, to: 0) }.disabled(first)
            Button("Move Up") { m.move(c.slug, by: -1) }.disabled(first)
            Button("Move Down") { m.move(c.slug, by: 1) }.disabled(last)
            Button("Move to Bottom") { m.move(c.slug, to: .max) }.disabled(last)
            Divider()
            Button(m.s.hidden.contains(c.slug) ? "Show on TV" : "Hide from TV") { m.onTV(c.slug).wrappedValue.toggle() }
        }
    }
    /// the grab handle: the whole row drags, this shows that it can
    var handle: some View {
        Image(systemName: "line.3.horizontal").foregroundColor(.secondary).font(.system(size: 11, weight: .medium)).accessibilityHidden(true)
    }

    func folderRow(_ name: String) -> some View {
        let p = m.place(SettingsModel.folderID(name)), first = p.map { $0.0 == 0 } ?? true, last = p.map { $0.0 == $0.1 - 1 } ?? true
        let id = SettingsModel.folderID(name)
        let open = !m.collapsed.contains(name)
        return HStack(spacing: 6) {
            Button {   // Option-click folds or opens every folder, as in Finder
                withAnimation(.easeInOut(duration: 0.15)) {
                    if NSEvent.modifierFlags.contains(.option) { m.collapsed = open ? Set(m.folders.map(\.name)) : [] } else { m.toggle(name) }
                }
            } label: {
                Image(systemName: "chevron.right").font(.system(size: 10, weight: .semibold)).foregroundColor(.secondary)
                    .rotationEffect(.degrees(open ? 90 : 0)).frame(width: 14, height: 18).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(open ? "Collapse \(name.isEmpty ? "Not in a Folder" : name)" : "Expand \(name.isEmpty ? "Not in a Folder" : name)")
            Image(systemName: "folder").foregroundColor(.secondary).accessibilityHidden(true)
            Text(name.isEmpty ? "Not in a Folder" : name).fontWeight(.semibold).lineLimit(1)
            if !open { Text("\(m.channels.filter { $0.group == name }.count)").font(.caption).foregroundColor(.secondary) }
            Spacer(minLength: 4)
            handle
        }
        .padding(.top, 4)
        .tag(Optional(id))
        .contextMenu {
            Button("Move Folder to Top") { m.move(id, to: 0) }.disabled(first)
            Button("Move Folder Up") { m.move(id, by: -1) }.disabled(first)
            Button("Move Folder Down") { m.move(id, by: 1) }.disabled(last)
            Button("Move Folder to Bottom") { m.move(id, to: .max) }.disabled(last)
            Divider()
            Button(open ? "Collapse" : "Expand") { m.toggle(name) }
        }
    }

    func folderDetail(_ name: String) -> some View {
        let chans = m.channels.filter { $0.group == name }
        return VStack(alignment: .leading, spacing: 10) {
            Label(name.isEmpty ? "Not in a Folder" : name, systemImage: "folder").font(.title2.weight(.semibold)).lineLimit(1)
            Text("\(chans.count) channel\(chans.count == 1 ? "" : "s"), \(chans.filter { !m.s.hidden.contains($0.slug) }.count) on the TV")
                .foregroundColor(.secondary)
            Text(name.isEmpty ? "Playlists that aren't in a folder in Music. On the TV they each get their own category."
                              : "A folder in Music. On the TV its channels share the \"\(name)\" category.")
                .font(.caption).foregroundColor(.secondary).fixedSize(horizontal: false, vertical: true)
            Text("Drag the folder, or use the buttons under the list, to move it with all its channels.")
                .font(.caption).foregroundColor(.secondary).fixedSize(horizontal: false, vertical: true)
        }
        .frame(width: 260, alignment: .leading)
        .padding(20)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    /// the channel number the TV shows: position among the channels that are on the TV
    func number(_ slug: String) -> Int {
        (m.channels.filter { !m.s.hidden.contains($0.slug) }.firstIndex { $0.slug == slug } ?? 0) + 1
    }

    func lookName(_ slug: String) -> String {
        guard let l = m.s.channels[slug]?.look else { return "Default look" }
        if l == .video, let v = m.s.channels[slug]?.video { return (v as NSString).lastPathComponent }
        return l.title
    }

    func detail(_ c: Channel) -> some View {
        let video = m.s.channels[c.slug]?.look == .video, file = m.s.channels[c.slug]?.video
        return VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 12) {
                LogoTile(m: m, c: c)
                VStack(alignment: .leading, spacing: 2) {
                    Text(c.name).font(.title2.weight(.semibold)).lineLimit(1)
                    Text((m.s.hidden.contains(c.slug) ? "Not on the TV" : "Channel \(number(c.slug))") + " · \(c.tracks.count) song\(c.tracks.count == 1 ? "" : "s")"
                         + (c.group.isEmpty ? "" : " · \(c.group)"))
                        .font(.callout).foregroundColor(.secondary).lineLimit(1)
                }
                Spacer(minLength: 12)
                TVMock(look: m.lookOf(c.slug), style: m.s.style(for: c.slug), hue: hue(c.name))
                    .frame(width: 128)
                    .opacity(m.s.hidden.contains(c.slug) ? 0.4 : 1)
            }
            Group_("On the TV") {
                FormRow("Show on TV", nil) { Toggle("Show on TV", isOn: m.onTV(c.slug)).toggleStyle(.switch).controlSize(.mini).labelsHidden() }
                FormRow("Channel name", "Shows the channel's name in the top corner.") {
                    Toggle("Channel name", isOn: m.channelName(c.slug)).toggleStyle(.switch).controlSize(.mini).labelsHidden()
                }
            }
            Group_("Appearance") {
                FormRow("Look", nil) {
                    Picker("Look", selection: m.layout(c.slug)) {
                        Text("Default (\(m.s.style.look == .video ? Look.stack.title : m.s.style.look.title))").tag("")
                        Divider()
                        ForEach(Look.allCases.filter { $0 != .video }) { Text($0.title).tag($0.rawValue) }
                    }.labelsHidden().frame(width: 170).disabled(video)
                }
                FormRow("Your video", video ? (file as NSString?)?.lastPathComponent ?? "Choose a video file to play." : "Plays a video of your own behind the songs.") {
                    HStack(spacing: 8) {
                        Button("Choose…") { m.chooseVideo(for: c.slug) }.controlSize(.small).disabled(!video)
                        Toggle("Your video", isOn: m.videoOn(c.slug)).toggleStyle(.switch).controlSize(.mini).labelsHidden()
                    }
                }
                FormRow("Logo", nil) { LogoPicker(m: m, c: c) }
            }
        }
        .padding(20)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    /// a steady tint per channel, so each sketch looks a little different
    func hue(_ name: String) -> Double {
        var h: UInt32 = 2166136261
        for b in name.utf8 { h = (h ^ UInt32(b)) &* 16777619 }
        return Double(h % 1000) / 1000
    }
}

/// the channel's logo on a dark tile, as IPTV apps show it
struct LogoTile: View {
    @ObservedObject var m: SettingsModel
    let c: Channel
    var body: some View {
        Group { if let l = m.logo(c) { Image(nsImage: l).resizable().interpolation(.high).frame(width: 40, height: 40) } }
            .frame(width: 52, height: 52)
            .background(RoundedRectangle(cornerRadius: 11, style: .continuous).fill(Color(white: 0.16)))
            .accessibilityLabel("Channel logo")
    }
}

/// the controls that change a channel's logo: colour, and a popover of icons (or the user's own picture)
struct LogoPicker: View {
    @ObservedObject var m: SettingsModel
    let c: Channel
    @State private var open = false
    @State private var query = ""
    var current: String? { m.s.channels[c.slug]?.logo }
    static let columns = [GridItem](repeating: GridItem(.fixed(36), spacing: 4), count: 9)
    static let width: CGFloat = 9 * 36 + 8 * 4 + 28

    var body: some View {
        HStack(spacing: 8) {
            if m.s.channels[c.slug]?.logo != "file" {
                if m.s.channels[c.slug]?.colour != nil {
                    Button("Reset") { m.s.channels[c.slug]?.colour = nil }.buttonStyle(.link).font(.caption)
                }
                ColorPicker("Colour", selection: m.colour(c), supportsOpacity: false).labelsHidden()
            }
            Button("Change…") { query = ""; open = true }.controlSize(.small)
                .popover(isPresented: $open, arrowEdge: .trailing) { picker }
        }
    }

    func cell(_ ic: Icon, _ colour: CGColor) -> some View {
        let shown = current == "icon:" + ic.id || (current == nil && autoIcon(c.name).id == ic.id)
        let box: Color = shown ? Color.accentColor.opacity(0.35) : Color(white: 0.16)
        return Button { m.setLogo(c.slug, "icon:" + ic.id); open = false } label: {
            Image(nsImage: iconImage(ic, colour, 24)).frame(width: 36, height: 36)
                .background(RoundedRectangle(cornerRadius: 7).fill(box))
        }
        .buttonStyle(.plain).help(ic.title).accessibilityLabel(ic.title)
    }

    var picker: some View {
        let colour = logoColour(c)
        return VStack(alignment: .leading, spacing: 10) {
            TextField("Search 1,500 icons", text: $query).textFieldStyle(.roundedBorder)
            ScrollView {
                LazyVGrid(columns: LogoPicker.columns, spacing: 4) {
                    ForEach(searchIcons(query).prefix(270)) { ic in cell(ic, colour) }
                }
            }
            .frame(height: 5 * 36 + 4 * 4)
            if !query.isEmpty && searchIcons(query).isEmpty {
                Text("No icons match “\(query)”.").font(.caption).foregroundColor(.secondary)
            }
            Divider()
            HStack {
                Button("Automatic") { m.setLogo(c.slug, nil); open = false }.disabled(current == nil)
                Spacer()
                Button("Choose Image…") { open = false; DispatchQueue.main.async { m.chooseLogo(for: c.slug) } }
            }
            Text(query.isEmpty ? "Suggested icons. Automatic picks one from the playlist name." : "Icons from Phosphor (phosphoricons.com).")
                .font(.caption).foregroundColor(.secondary)
        }
        .padding(14)
        .frame(width: LogoPicker.width)
    }
}

// MARK: General

struct GeneralPane: View {
    @ObservedObject var m: SettingsModel
    @State private var atLogin = false
    @State private var portText = ""
    @State private var copied = false

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
                Group_("TV Link") {
                    FormRow("Playlist link", "Add it as an M3U playlist in your TV's IPTV app. The TV guide is found automatically.") {
                        Button(copied ? "Copied" : "Copy Link") {
                            NSPasteboard.general.clearContents(); NSPasteboard.general.setString(m.link(), forType: .string)
                            copied = true
                            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { copied = false }
                        }
                    } below: {
                        Text(m.link()).font(.callout.monospaced()).textSelection(.enabled).foregroundColor(.secondary)
                    }
                    FormRow("Port", "Change it only if another app uses port \(String(m.s.port)). TVs then need the new link.") {
                        HStack(spacing: 6) {
                            TextField("Port", text: $portText).frame(width: 64).multilineTextAlignment(.trailing).labelsHidden().onSubmit(applyPort)
                            Button("Apply", action: applyPort).disabled(Int(portText) == m.s.port)
                        }
                    }
                }
                Group_("Playback") {
                    FormRow("Even out song volumes", "Uses the Sound Check levels from Music.") {
                        Toggle("Even out song volumes", isOn: $m.s.soundCheck).toggleStyle(.switch).labelsHidden()
                    }
                    FormRow("Sound quality", "256 kbps (Apple Music's own) sounds like a 320 kbps MP3. Applies from a channel's next start.") {
                        Picker("Sound quality", selection: $m.s.audioKbps) {
                            ForEach([320, 256, 192], id: \.self) { Text("\($0) kbps").tag($0) }
                        }.labelsHidden().fixedSize()
                    }
                    FormRow("Keep this Mac awake while someone watches", "A TV tuning in wakes the Mac. The screen can still turn off; the Mac sleeps again once nobody is watching.") {
                        Toggle("Keep this Mac awake while someone watches", isOn: $m.s.keepAwake).toggleStyle(.switch).labelsHidden()
                    }
                }
                Group_("App") {
                    if #available(macOS 13, *) {
                        FormRow("Open at login", nil) {
                            Toggle("Open at login", isOn: $atLogin).toggleStyle(.switch).labelsHidden()
                                .onAppear { atLogin = SMAppService.mainApp.status == .enabled }
                                .onChange(of: atLogin) { on in
                                    do { if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() } }
                                    catch { log("open at login: \(error.localizedDescription)"); atLogin = SMAppService.mainApp.status == .enabled }
                                }
                        }
                    }
                    FormRow("Check for updates automatically", "Version \(updater.mine). Looks on GitHub once a day.") {
                        HStack(spacing: 10) {
                            Button("Check Now") { updater.check(nil) }
                            Toggle("Check for updates automatically", isOn: $m.s.checkUpdates).toggleStyle(.switch).labelsHidden()
                        }
                    }
                }
        }
        .padding(20)
        .onAppear { portText = String(m.s.port) }
    }

    func applyPort() {
        guard let p = Int(portText), (1024...65000).contains(p) else { portText = String(m.s.port); return }
        m.s.port = p
    }
}

// MARK: About

let repoURL = URL(string: "https://github.com/hertn/telly-fm")!

/// the app's name, version, links and support, in the same grouped rows as General
struct AboutPane: View {
    let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "0"
    let build = Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? ""

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 14) {
                Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 64, height: 64).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Telly FM").font(.title2.weight(.semibold))
                    Text("Version \(version)" + (build.isEmpty || build == version ? "" : " (\(build))")).foregroundColor(.secondary).textSelection(.enabled)
                    Text("Your Apple Music playlists, live on your TV like radio stations.").font(.caption).foregroundColor(.secondary)
                }
                Spacer()
            }
            .padding(.horizontal, 4)
            Group_("Support") {
                FormRow("Buy me a coffee", "Telly FM is free, with no ads. A coffee on Ko-fi keeps it going.") {
                    Link(destination: URL(string: "https://ko-fi.com/hertn")!) { Label("Ko-fi", systemImage: "cup.and.saucer") }
                        .buttonStyle(.bordered)
                }
            }
            Group_("Links") {
                link("Website", "https://hertn.github.io/telly-fm/")
                link("Source Code", repoURL.absoluteString)
                link("What's New", repoURL.absoluteString + "/releases")
                link("Report a Problem", repoURL.absoluteString + "/issues/new")
                link("More Apps by hertn", "https://hertn.github.io/")
            }
            Text("© 2026 hertn · Released under the MIT License. Apple Music is a trademark of Apple Inc.; Telly FM is not made by Apple.")
                .font(.caption).foregroundColor(.secondary).padding(.horizontal, 4)
        }
        .padding(20)
    }

    func link(_ title: String, _ url: String) -> some View {
        FormRow(title, nil) {
            Link(destination: URL(string: url)!) { Image(systemName: "arrow.up.right.square") }
                .help("Open \(url)").accessibilityLabel("Open \(title)")
        }
    }
}
