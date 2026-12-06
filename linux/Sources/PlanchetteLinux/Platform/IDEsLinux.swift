import Foundation

/// The Linux half of `IDEs`: what is installed and running is read off `PATH`
/// and `/proc`, and an IDE is started through its command-line launcher. The
/// bundle IDs stay the macOS ones, so the shared rules keyed on them
/// (`FileOpenRequest`, `jetBrainsDirs`, `vsCodeDirs`, `resolve`) apply unchanged.
extension IDEs {
    static let known: [IDE] = [
        IDE(bundleID: "com.microsoft.VSCode", name: "Visual Studio Code", marker: ".vscode", opensFolders: true),
        IDE(bundleID: "com.todesktop.230313mzl4w4u92", name: "Cursor", marker: ".cursor", opensFolders: true),
        IDE(bundleID: "com.exafunction.windsurf", name: "Windsurf", marker: ".windsurf", opensFolders: true),
        IDE(bundleID: "dev.zed.Zed", name: "Zed", marker: ".zed", opensFolders: true),
        IDE(bundleID: "com.jetbrains.WebStorm", name: "WebStorm", marker: ".idea", opensFolders: true),
        IDE(bundleID: "com.jetbrains.intellij", name: "IntelliJ IDEA", marker: ".idea", opensFolders: true),
        IDE(bundleID: "com.jetbrains.intellij.ce", name: "IntelliJ IDEA CE", marker: ".idea", opensFolders: true),
        IDE(bundleID: "com.jetbrains.PhpStorm", name: "PhpStorm", marker: ".idea", opensFolders: true),
        IDE(bundleID: "com.jetbrains.pycharm", name: "PyCharm", marker: ".idea", opensFolders: true),
        IDE(bundleID: "com.sublimetext.4", name: "Sublime Text", marker: ".sublime", opensFolders: true),
    ]

    /// The launchers each IDE installs on Linux (distribution packages, the
    /// JetBrains Toolbox scripts, Flatpak exports), in the order they are tried.
    static let launchers: [String: [String]] = [
        "com.microsoft.VSCode": ["code", "code-insiders", "com.visualstudio.code"],
        "com.todesktop.230313mzl4w4u92": ["cursor"],
        "com.exafunction.windsurf": ["windsurf"],
        "dev.zed.Zed": ["zed", "zeditor", "dev.zed.Zed"],
        "com.jetbrains.WebStorm": ["webstorm", "webstorm.sh"],
        "com.jetbrains.intellij": ["idea", "intellij-idea-ultimate", "idea.sh"],
        "com.jetbrains.intellij.ce": ["idea-community", "intellij-idea-community", "idea.sh"],
        "com.jetbrains.PhpStorm": ["phpstorm", "phpstorm.sh"],
        "com.jetbrains.pycharm": ["pycharm", "pycharm-professional", "pycharm.sh"],
        "com.sublimetext.4": ["subl", "sublime_text"],
    ]

    /// The process names a running IDE shows in `/proc/<pid>/comm` (15 characters at most).
    static let processNames: [String: Set<String>] = [
        "com.microsoft.VSCode": ["code"],
        "com.todesktop.230313mzl4w4u92": ["cursor"],
        "com.exafunction.windsurf": ["windsurf"],
        "dev.zed.Zed": ["zed", "zed-editor"],
        "com.jetbrains.WebStorm": ["webstorm"],
        "com.jetbrains.intellij": ["idea"],
        "com.jetbrains.intellij.ce": ["idea"],
        "com.jetbrains.PhpStorm": ["phpstorm"],
        "com.jetbrains.pycharm": ["pycharm"],
        "com.sublimetext.4": ["sublime_text"],
    ]

    /// The first launcher of an IDE found on `PATH` (and in the JetBrains Toolbox's script folder).
    static func launcher(of ide: IDE) -> String? {
        let env = ProcessInfo.processInfo.environment
        var dirs = (env["PATH"] ?? "/usr/local/bin:/usr/bin:/bin").split(separator: ":").map(String.init)
        dirs += [NSHomeDirectory() + "/.local/share/JetBrains/Toolbox/scripts", NSHomeDirectory() + "/.local/bin",
                 "/var/lib/flatpak/exports/bin", NSHomeDirectory() + "/.local/share/flatpak/exports/bin", "/snap/bin"]
        for name in launchers[ide.bundleID] ?? [] {
            for dir in dirs {
                let path = (dir as NSString).appendingPathComponent(name)
                if FileManager.default.isExecutableFile(atPath: path) { return path }
            }
        }
        return nil
    }

    static func installed() -> [IDE] {
        let found = known.filter { launcher(of: $0) != nil }
        installedCache.withLock { $0 = (found, Date()) }
        return found
    }

    /// The known IDEs that run. AppState asks on the main actor, on every dev-server
    /// tick and click, so the answer is kept for 3 s and the scan reads only
    /// `/proc/<pid>/comm` (no `stat`, no other user's filter: an IDE runs as you).
    static func runningBundleIDs() -> Set<String> {
        let now = Date()
        if let cached = runningCache.withLock({ $0 }), now.timeIntervalSince(cached.at) < 3 { return cached.ids }
        let names = Set(ProcFS.allPIDs().compactMap(ProcFS.name(of:)))
        let ids = Set(processNames.filter { !$0.value.isDisjoint(with: names) }.keys)
        runningCache.withLock { $0 = (ids, now) }
        return ids
    }

    private static let runningCache = OSAllocatedUnfairLock<(ids: Set<String>, at: Date)?>(initialState: nil)

    static func open(directory: String, in ide: IDE) {
        guard let path = target(directory: directory, for: ide) else { return }
        guard let launcher = launcher(of: ide) else {
            Log.info("ide: \(ide.name) not installed")
            return
        }
        Telemetry.count(.ideOpened)
        run(launcher, [path], ide: ide)
    }

    static func open(file: String, line: Int?, column: Int?, in ide: IDE) {
        guard let launcher = launcher(of: ide) else {
            Log.info("ide: \(ide.name) not installed")
            return
        }
        switch FileOpenRequest.make(file: file, line: line, column: column, ide: ide,
                                    appPath: launcher, executable: launcher) {
        case .launcher(_, let arguments):
            run(launcher, arguments, ide: ide)
        case .url(let url):
            // VS Code and its forks: their launcher takes `-g file:line:column`.
            if ["com.microsoft.VSCode", "com.todesktop.230313mzl4w4u92", "com.exafunction.windsurf"].contains(ide.bundleID) {
                let place = [file, line.map(String.init), column.map(String.init)].compactMap { $0 }.joined(separator: ":")
                run(launcher, ["-g", place], ide: ide)
            } else {
                Desktop.open(url)
            }
        case .plain:
            run(launcher, [file], ide: ide)
        }
    }

    private static func run(_ executable: String, _ arguments: [String], ide: IDE) {
        DispatchQueue.global(qos: .userInitiated).async {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: executable)
            process.arguments = arguments
            process.standardOutput = FileHandle.nullDevice
            process.standardError = FileHandle.nullDevice
            do { try process.run() } catch {
                Log.error("ide.launcher_failed", "ide: \(ide.name) launcher failed: \(error)")
            }
        }
    }
}
