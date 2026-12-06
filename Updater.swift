// Check for Updates (adapted from LiteTV for Mac): asks GitHub for the newest release; when it is newer, offers to
// download its DMG into Downloads and opens it, so the person drags Telly FM onto Applications and chooses Replace
// (no self-replacing while running). Checks by itself at launch and once a day, since the app runs for weeks.
import AppKit

final class Updater: NSObject {
    static let api = URL(string: "https://api.github.com/repos/hertn/telly-fm/releases/latest")!
    let mine = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "0"

    static func newer(_ a: String, than b: String) -> Bool {
        let x = a.split(separator: ".").map { Int($0) ?? 0 }, y = b.split(separator: ".").map { Int($0) ?? 0 }
        for i in 0..<max(x.count, y.count) {
            let p = i < x.count ? x[i] : 0, q = i < y.count ? y[i] : 0
            if p != q { return p > q }
        }
        return false
    }

    func start() {
        Timer.scheduledTimer(withTimeInterval: 24 * 3600, repeats: true) { [weak self] _ in self?.run(quiet: true) }
        DispatchQueue.main.asyncAfter(deadline: .now() + 10) { self.run(quiet: true) }
    }

    @objc func check(_ sender: Any?) { run(quiet: false) }

    /// quiet = automatic: says nothing unless there's a newer version, and offers each version only once
    func run(quiet: Bool) {
        if quiet && !Prefs.shared.settings.checkUpdates { return }
        URLSession.shared.dataTask(with: Updater.api) { d, _, _ in
            let j = d.flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] }
            let tag = (j?["tag_name"] as? String ?? "").trimmingCharacters(in: CharacterSet(charactersIn: "v"))
            let dmg = (j?["assets"] as? [[String: Any]])?.compactMap { $0["browser_download_url"] as? String }
                .compactMap(URL.init(string:))
                .first { $0.host == "github.com" && $0.path.hasPrefix("/hertn/telly-fm/") && $0.pathExtension == "dmg" }
            DispatchQueue.main.async {
                let offered = UserDefaults.standard.string(forKey: "updateOffered")
                if let dmg = dmg, !tag.isEmpty, Updater.newer(tag, than: self.mine) {
                    if !quiet || offered != tag { UserDefaults.standard.set(tag, forKey: "updateOffered"); self.offer(tag, dmg) }
                } else if !quiet {
                    j?["tag_name"] == nil ? self.say("Couldn't check for updates", "Check your internet connection and try again.")
                                          : self.say("Telly FM is up to date", "You have version \(self.mine), the newest.")
                }
            }
        }.resume()
    }

    func say(_ title: String, _ text: String) {
        NSApp.activate(ignoringOtherApps: true)   // a menu bar app: bring the alert to the front
        let a = NSAlert(); a.messageText = title; a.informativeText = text; a.runModal()
    }

    func offer(_ tag: String, _ dmg: URL) {
        NSApp.activate(ignoringOtherApps: true)
        let a = NSAlert()
        a.messageText = "Telly FM \(tag) is available"
        a.informativeText = "You have version \(mine). After the download, quit Telly FM, drag it onto Applications and choose Replace."
        a.addButton(withTitle: "Download"); a.addButton(withTitle: "Later")
        guard a.runModal() == .alertFirstButtonReturn else { return }
        URLSession.shared.downloadTask(with: dmg) { tmp, resp, _ in
            let ok = tmp != nil && (resp as? HTTPURLResponse)?.statusCode == 200
            let dest = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask)[0].appendingPathComponent(dmg.lastPathComponent)
            if ok { try? FileManager.default.removeItem(at: dest) }
            let saved = ok && (try? FileManager.default.moveItem(at: tmp!, to: dest)) != nil
            DispatchQueue.main.async {
                if saved { NSWorkspace.shared.open(dest) }
                else { self.say("The download didn't finish", "Try again later, or get it from github.com/hertn/telly-fm.") }
            }
        }.resume()
    }
}
let updater = Updater()
