import AppKit
import ServiceManagement

/// Wo Notch Island Einstellungen und Zeiten speichert. Frei wählbar, z. B. ein Ordner in iCloud Drive oder Dropbox.
enum DataFolder {
    static func pick(message: String) -> URL? {
        NSApp.activate(ignoringOtherApps: true)
        let p = NSOpenPanel()
        p.message = message
        p.prompt = "Diesen Ordner nehmen"
        p.canChooseDirectories = true
        p.canChooseFiles = false
        p.canCreateDirectories = true
        p.allowsMultipleSelection = false
        p.directoryURL = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Documents")
        return p.runModal() == .OK ? p.url : nil
    }

    static func askFirstTime() {
        let u = pick(message: "Wo soll Notch Island deine Zeiten und Einstellungen speichern? Abbrechen nimmt „Dokumente/Notch Island“.")
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Documents/Notch Island")
        UserDefaults.standard.set(u.path, forKey: Paths.dataFolderKey)
    }

    /// Neuen Ordner wählen und die App neu starten, damit alles von dort gelesen wird.
    static func change() {
        guard let u = pick(message: "Neuer Datenordner. Vorhandene Dateien werden nicht verschoben, kopiere sie bei Bedarf selbst.") else { return }
        UserDefaults.standard.set(u.path, forKey: Paths.dataFolderKey)
        relaunch()
    }

    static func relaunch() {
        let path = Bundle.main.bundlePath
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/sh")
        p.arguments = ["-c", "sleep 1; /usr/bin/open \"$0\"", path]
        try? p.run()
        NSApp.terminate(nil)
    }
}

/// Start bei der Anmeldung über die Anmeldeobjekte von macOS.
enum LoginItem {
    static var enabled: Bool { SMAppService.mainApp.status == .enabled }
    static func toggle() {
        do {
            if enabled { try SMAppService.mainApp.unregister() } else { try SMAppService.mainApp.register() }
        } catch {
            NSLog("NotchIsland: Anmeldeobjekt: \(error)")
            NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.LoginItems-Settings.extension")!)
        }
    }
}
