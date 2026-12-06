import CGtk
import Foundation

// Planchette for Linux. GTK runs the main loop; Foundation's main run loop
// (timers, the main dispatch queue, the main actor) is pumped from it.

signal(SIGPIPE, SIG_IGN)
setlocale(LC_ALL, "")

if CommandLine.arguments.contains("--version") {
    print("Planchette (Linux) \(PlanchetteLinuxApp.version)")
    exit(0)
}

MainActor.assumeIsolated {
    PlanchetteLinuxApp.shared.run()
}
