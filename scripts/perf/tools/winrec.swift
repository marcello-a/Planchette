import AppKit
import AVFoundation
import CoreMedia
import Foundation
import ScreenCaptureKit

// usage: winrec <window-id> <out.mov> [fps=60]
//
// Records one window into a ProRes 4444 movie, alpha kept (the rounded corners stay transparent,
// so a backdrop and a shadow can be laid under it afterwards), at the window's own pixel scale and
// with the pointer in it. The picture is the window's rectangle with every window of the same app
// in it — a sheet or a popover is a window of its own and would be missing otherwise — and
// nothing of any other app: a window of another app in front of it does not show. Runs until
// SIGINT or SIGTERM, then finishes the file and exits 0. Prints "recording" once the first frame
// is written, and "saved <path> <frames>" at the end.
//
// ScreenCaptureKit sends a frame only when the window changes, so the movie has a variable frame
// rate; `ffmpeg -r <fps>` makes it constant. Needs the Screen Recording permission for the
// terminal that starts it.

setvbuf(stdout, nil, _IOLBF, 0)
// ScreenCaptureKit needs a connection to the window server, which a command-line tool lacks.
_ = NSApplication.shared

let arguments = CommandLine.arguments
guard arguments.count >= 3, let windowID = CGWindowID(arguments[1]) else {
    fputs("usage: winrec <window-id> <out.mov> [fps=60]\n", stderr)
    exit(2)
}
let output = URL(fileURLWithPath: arguments[2])
let fps = Int32(arguments.count > 3 ? arguments[3] : "60") ?? 60

final class Recorder: NSObject, SCStreamOutput, SCStreamDelegate {
    let writer: AVAssetWriter
    let input: AVAssetWriterInput
    var started = false
    var frames = 0
    let queue = DispatchQueue(label: "winrec.frames")

    init(url: URL, width: Int, height: Int) throws {
        try? FileManager.default.removeItem(at: url)
        writer = try AVAssetWriter(outputURL: url, fileType: .mov)
        input = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.proRes4444,
            AVVideoWidthKey: width,
            AVVideoHeightKey: height,
        ])
        input.expectsMediaDataInRealTime = true
        writer.add(input)
    }

    func stream(_ stream: SCStream, didOutputSampleBuffer buffer: CMSampleBuffer, of type: SCStreamOutputType) {
        guard type == .screen, buffer.isValid,
              let attachments = CMSampleBufferGetSampleAttachmentsArray(buffer, createIfNecessary: false)
                as? [[SCStreamFrameInfo: Any]],
              let raw = attachments.first?[.status] as? Int,
              SCFrameStatus(rawValue: raw) == .complete
        else { return }
        if !started {
            writer.startWriting()
            writer.startSession(atSourceTime: buffer.presentationTimeStamp)
            started = true
            print("recording")
        }
        if input.isReadyForMoreMediaData, input.append(buffer) {
            frames += 1
        }
    }

    func stream(_ stream: SCStream, didStopWithError error: Error) {
        fputs("winrec: the stream stopped: \(error.localizedDescription)\n", stderr)
        exit(1)
    }

    func finish() async {
        guard started else {
            fputs("winrec: no frame arrived\n", stderr)
            exit(1)
        }
        input.markAsFinished()
        await writer.finishWriting()
        if writer.status != .completed {
            fputs("winrec: \(writer.error?.localizedDescription ?? "the file was not finished")\n", stderr)
            exit(1)
        }
        print("saved \(output.path) \(frames)")
        exit(0)
    }
}

var stream: SCStream?
var recorder: Recorder?

func start() async throws {
    let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: false)
    guard let window = content.windows.first(where: { $0.windowID == windowID }) else {
        fputs("winrec: no window \(windowID)\n", stderr)
        exit(1)
    }
    let center = CGPoint(x: window.frame.midX, y: window.frame.midY)
    guard let display = content.displays.first(where: { $0.frame.contains(center) }) else {
        fputs("winrec: the window is on no display\n", stderr)
        exit(1)
    }
    // Every other app left out (the wallpaper and the Dock are apps too): what the app opens later —
    // a sheet, a popover — is in the picture without being named here.
    let pid = window.owningApplication?.processID
    let others = content.applications.filter { $0.processID != pid }
    let filter = SCContentFilter(display: display, excludingApplications: others, exceptingWindows: [])
    let scale = CGFloat(filter.pointPixelScale)
    let width = Int(window.frame.width * scale) & ~1, height = Int(window.frame.height * scale) & ~1

    let config = SCStreamConfiguration()
    config.sourceRect = CGRect(x: window.frame.minX - display.frame.minX, y: window.frame.minY - display.frame.minY,
                               width: window.frame.width, height: window.frame.height)
    config.backgroundColor = CGColor.clear
    config.width = width
    config.height = height
    config.pixelFormat = kCVPixelFormatType_32BGRA
    config.showsCursor = true
    config.minimumFrameInterval = CMTime(value: 1, timescale: fps)
    config.queueDepth = 8
    config.ignoreShadowsSingleWindow = true

    let made = try Recorder(url: output, width: width, height: height)
    let capture = SCStream(filter: filter, configuration: config, delegate: made)
    try capture.addStreamOutput(made, type: .screen, sampleHandlerQueue: made.queue)
    try await capture.startCapture()
    recorder = made
    stream = capture
}

func stop() async {
    if let stream { try? await stream.stopCapture() }
    guard let recorder else { exit(1) }
    // The last frames are still on the queue: let them land before the file is closed.
    await withCheckedContinuation { done in recorder.queue.async { done.resume() } }
    await recorder.finish()
}

var signalSources: [DispatchSourceSignal] = []
for number in [SIGINT, SIGTERM] {
    signal(number, SIG_IGN)
    let source = DispatchSource.makeSignalSource(signal: number, queue: .main)
    source.setEventHandler { Task { await stop() } }
    source.resume()
    signalSources.append(source)
}

Task {
    do {
        try await start()
    } catch {
        fputs("winrec: \(error.localizedDescription)\n", stderr)
        exit(1)
    }
}
dispatchMain()
