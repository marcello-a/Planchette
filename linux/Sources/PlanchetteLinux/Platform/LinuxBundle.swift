import Foundation

/// Where an installed Linux Planchette keeps what the macOS app keeps in its
/// bundle. The layout (linux/scripts/package.sh):
///
///     <prefix>/bin/planchette-app
///     <prefix>/share/planchette/        planchette-hook (script), planchette (CLI),
///                                       screen-rules.json, skills/, hints/, .bundle
///     <prefix>/libexec/planchette/      planchette-hook (native helper)
///
/// Only a folder that carries the `.bundle` marker counts: a dev run
/// (`.build/debug/PlanchetteLinux`) has none, and must not copy anything over
/// the installed hook or CLI — the macOS rule (`HookInstaller.bundledResource`).
enum LinuxBundle {
    static var prefix: URL? {
        let exe = URL(fileURLWithPath: "/proc/self/exe").resolvingSymlinksInPath()
        return exe.deletingLastPathComponent().deletingLastPathComponent()
    }

    static var resources: URL? {
        if let override = ProcessInfo.processInfo.environment["PLANCHETTE_RESOURCES"] {
            return URL(fileURLWithPath: override, isDirectory: true)
        }
        guard let dir = prefix?.appendingPathComponent("share/planchette", isDirectory: true),
              FileManager.default.fileExists(atPath: dir.appendingPathComponent(".bundle").path)
        else { return nil }
        return dir
    }

    static var helpers: URL? {
        guard resources != nil, let dir = prefix?.appendingPathComponent("libexec/planchette", isDirectory: true)
        else { return nil }
        return dir
    }
}
