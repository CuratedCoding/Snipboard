import AppKit
import AVFoundation
import ScreenCaptureKit

/// Screen recording: a distinct capture mode (RecordingSelection + RecordingOverlayToolbar).
/// Select an area, press Start, then pause/resume, stop or discard from the recording toolbar.
final class ScreenRecorder: NSObject, SCStreamOutput, SCStreamDelegate {
    static let shared = ScreenRecorder()
    enum State { case idle, ready, recording, paused }
    private(set) var state: State = .idle

    private var screen: NSScreen?
    private var rect: NSRect = .zero          // local top-left points on `screen`
    private var frameWindow: RecordingFrameWindow?
    /// Set when a single window is being recorded (followed if it moves); nil for an area or the whole screen.
    private var targetWindow: PickableWindow?
    private var followTimer: Timer?
    private var toolbar: RecordingToolbarWindow?
    private var stream: SCStream?
    private var writer: AVAssetWriter?
    private var videoInput: AVAssetWriterInput?
    private var audioInput: AVAssetWriterInput?
    private var micInput: AVAssetWriterInput?
    private var sessionStarted = false
    private var pauseOffset = CMTime.zero
    private var pausedAt: CMTime?
    private var lastPTS = CMTime.zero
    private var outputURL: URL?
    private var startDate = Date()
    private var pausedDuration: TimeInterval = 0
    private var pauseBegan: Date?
    private var onFinish: (() -> Void)?
    private let queue = DispatchQueue(label: "snipboard.recording")
    var micOn = AppSettings.shared.micByDefault
    var systemAudioOn = AppSettings.shared.systemAudioByDefault

    var elapsed: TimeInterval {
        let now = pauseBegan ?? Date()
        return max(0, now.timeIntervalSince(startDate) - pausedDuration)
    }

    func prepare(screen: NSScreen, localRect: NSRect, origin: CaptureOrigin, window: PickableWindow? = nil, onFinish: @escaping () -> Void) {
        self.screen = screen
        self.targetWindow = window
        self.rect = localRect.integral
        self.onFinish = onFinish
        micOn = AppSettings.shared.micByDefault
        systemAudioOn = AppSettings.shared.systemAudioByDefault
        state = .ready
        let f = screen.frame
        let global = NSRect(x: f.minX + rect.minX, y: f.maxY - rect.maxY, width: rect.width, height: rect.height)
        frameWindow = RecordingFrameWindow(around: global)
        frameWindow?.orderFrontRegardless()
        toolbar = RecordingToolbarWindow(screen: screen, recorder: self)
        toolbar?.orderFrontRegardless()
        // The outline follows the window if it is moved before or during the recording.
        followTimer?.invalidate()
        followTimer = nil
        if let window {
            followTimer = Timer.scheduledTimer(withTimeInterval: 0.2, repeats: true) { [weak self] _ in
                guard let self, let fw = self.frameWindow, let f = ScreenCaptureService.frame(ofWindow: window.id) else { return }
                let target = f.insetBy(dx: -3, dy: -3)
                if fw.frame != target { fw.setFrame(target, display: true) }
            }
        }
    }

    func toggleMic() {
        micOn.toggle()
        if micOn && AVCaptureDevice.authorizationStatus(for: .audio) == .notDetermined {
            AVCaptureDevice.requestAccess(for: .audio) { _ in }
        }
        toolbar?.refresh()
    }
    func toggleSystemAudio() { systemAudioOn.toggle(); toolbar?.refresh() }

    func start() {
        guard state == .ready, let screen else { return }
        toolbar?.refresh()
        // 3-second countdown before recording: estimated.
        CountdownWindow.run(seconds: 3) { [weak self] in self?.beginStream(screen: screen) }
    }

    private func beginStream(screen: NSScreen) {
        Task {
            do {
                let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
                let id = ScreenCaptureService.displayID(of: screen)
                guard let display = content.displays.first(where: { $0.displayID == id }) else { return }
                let own = content.applications.filter { $0.processID == ProcessInfo.processInfo.processIdentifier }
                let cfg = SCStreamConfiguration()
                let scale = screen.backingScaleFactor
                let filter: SCContentFilter
                var w = Int(rect.width * scale) / 2 * 2, h = Int(rect.height * scale) / 2 * 2
                if let tw = self.targetWindow, let scWindow = content.windows.first(where: { $0.windowID == tw.id }) {
                    // One window on its own: other windows in front of it are left out, and it is followed if it moves.
                    filter = SCContentFilter(desktopIndependentWindow: scWindow)
                    let s = CGFloat(filter.pointPixelScale)
                    w = max(2, Int(scWindow.frame.width * s) / 2 * 2)
                    h = max(2, Int(scWindow.frame.height * s) / 2 * 2)
                    cfg.ignoreShadowsSingleWindow = true
                } else {
                    // An area, or the whole screen.
                    filter = SCContentFilter(display: display, excludingApplications: own, exceptingWindows: [])
                    cfg.sourceRect = rect
                }
                cfg.width = w
                cfg.height = h
                cfg.minimumFrameInterval = CMTime(value: 1, timescale: 30)
                cfg.showsCursor = true
                cfg.queueDepth = 6
                cfg.pixelFormat = kCVPixelFormatType_32BGRA
                cfg.colorSpaceName = CGColorSpace.sRGB
                cfg.capturesAudio = systemAudioOn
                cfg.excludesCurrentProcessAudio = true
                if #available(macOS 15.0, *) { cfg.captureMicrophone = micOn }

                let tmp = FileManager.default.temporaryDirectory.appendingPathComponent(Self.tempName())
                let writer = try AVAssetWriter(outputURL: tmp, fileType: .mp4)
                let vIn = AVAssetWriterInput(mediaType: .video, outputSettings: [
                    AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: w, AVVideoHeightKey: h,
                    AVVideoCompressionPropertiesKey: [AVVideoAverageBitRateKey: max(4_000_000, w * h * 6)],
                ])
                vIn.expectsMediaDataInRealTime = true
                writer.add(vIn)
                let audioSettings: [String: Any] = [AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: 48000, AVNumberOfChannelsKey: 2, AVEncoderBitRateKey: 160_000]
                var aIn: AVAssetWriterInput?
                if systemAudioOn {
                    let a = AVAssetWriterInput(mediaType: .audio, outputSettings: audioSettings)
                    a.expectsMediaDataInRealTime = true
                    writer.add(a); aIn = a
                }
                var mIn: AVAssetWriterInput?
                if micOn, #available(macOS 15.0, *) {
                    let m = AVAssetWriterInput(mediaType: .audio, outputSettings: audioSettings)
                    m.expectsMediaDataInRealTime = true
                    writer.add(m); mIn = m
                }
                writer.startWriting()
                let stream = SCStream(filter: filter, configuration: cfg, delegate: self)
                try stream.addStreamOutput(self, type: .screen, sampleHandlerQueue: queue)
                if systemAudioOn { try stream.addStreamOutput(self, type: .audio, sampleHandlerQueue: queue) }
                if micOn, #available(macOS 15.0, *) { try stream.addStreamOutput(self, type: .microphone, sampleHandlerQueue: queue) }
                self.writer = writer; self.videoInput = vIn; self.audioInput = aIn; self.micInput = mIn
                self.outputURL = tmp
                self.sessionStarted = false
                self.pauseOffset = .zero
                self.pausedAt = nil
                try await stream.startCapture()
                self.stream = stream
                await MainActor.run {
                    self.startDate = Date()
                    self.pausedDuration = 0
                    self.pauseBegan = nil
                    self.state = .recording
                    self.frameWindow?.recording = true
                    self.toolbar?.refresh()
                }
            } catch {
                await MainActor.run { self.fail(error) }
            }
        }
    }

    /// "{:%Y%m%d-%H%M-%S}.mp4" temp name.
    static func tempName() -> String {
        let f = DateFormatter()
        f.dateFormat = "yyyyMMdd-HHmm-ss"
        return f.string(from: Date()) + ".mp4"
    }

    func togglePause() {
        if state == .recording {
            state = .paused
            pauseBegan = Date()
            queue.async { self.pausedAt = self.lastPTS }
        } else if state == .paused {
            state = .recording
            if let b = pauseBegan { pausedDuration += Date().timeIntervalSince(b) }
            pauseBegan = nil
        }
        toolbar?.refresh()
    }

    func stop() {
        guard state == .recording || state == .paused else { return }
        finishWriting(discard: false)
    }

    func discard() {
        if state == .ready { teardown(); return }
        finishWriting(discard: true)
    }

    private func finishWriting(discard: Bool, failure: Error? = nil) {
        let stream = self.stream
        Task {
            try? await stream?.stopCapture()
            queue.async {
                guard let writer = self.writer else { DispatchQueue.main.async { self.teardown() }; return }
                self.videoInput?.markAsFinished(); self.audioInput?.markAsFinished(); self.micInput?.markAsFinished()
                writer.finishWriting {
                    DispatchQueue.main.async {
                        let url = self.outputURL
                        self.teardown()
                        guard !discard, let url, writer.status == .completed else {
                            if let url { try? FileManager.default.removeItem(at: url) }
                            if let failure { self.reportFailure(failure, saved: false) }
                            return
                        }
                        self.deliver(url)
                        if let failure { self.reportFailure(failure, saved: true) }
                    }
                }
            }
        }
    }

    private func deliver(_ tmp: URL) {
        var final = tmp
        if AppSettings.shared.autoSaveRecordings {
            let folder = AppSettings.shared.recordingsFolder
            try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let dest = OutputService.uniqueURL(in: folder, name: OutputService.timestampedName(prefix: AppSettings.shared.recordingFilePrefix, ext: "mp4"))
            if (try? FileManager.default.moveItem(at: tmp, to: dest)) != nil { final = dest }
        }
        if AppSettings.shared.autoCopyRecordings { OutputService.copy(fileURL: final) }
        let c = MainWindowController.shared ?? MainWindowController.make()
        MainWindowController.shared = c
        c.showVideo(url: final)
    }

    private func fail(_ error: Error) {
        teardown()
        reportFailure(error, saved: false)
    }

    /// Error messages: one for when part of the recording was kept (progress saved), one for when
    /// nothing was (wait, then try again). Both are error-severity banners with a closable button and a feedback action.
    static func failureText(saved: Bool) -> (title: String, message: String) {
        saved ? ("Recording stopped", "Something happened, and we've stopped recording. Your progress was saved.")
              : ("Recording stopped", "Something happened, and we've stopped recording. Wait a bit, then try again.")
    }

    private func reportFailure(_ error: Error, saved: Bool) {
        NSLog("Recording failed (saved: \(saved)): \(error)")
        let text = ScreenRecorder.failureText(saved: saved)
        let a = NSAlert()
        a.alertStyle = .critical
        a.messageText = text.title
        a.informativeText = text.message
        a.runModal()
    }

    private func teardown() {
        followTimer?.invalidate(); followTimer = nil; targetWindow = nil
        stream = nil; writer = nil; videoInput = nil; audioInput = nil; micInput = nil
        frameWindow?.orderOut(nil); frameWindow = nil
        toolbar?.orderOut(nil); toolbar = nil
        state = .idle
        onFinish?(); onFinish = nil
    }

    // MARK: SCStreamOutput

    func stream(_ stream: SCStream, didOutputSampleBuffer sb: CMSampleBuffer, of type: SCStreamOutputType) {
        guard sb.isValid, let writer, writer.status == .writing else { return }
        if type == .screen {
            // Skip frames that carry no new picture.
            guard let att = CMSampleBufferGetSampleAttachmentsArray(sb, createIfNecessary: false) as? [[SCStreamFrameInfo: Any]],
                  let raw = att.first?[.status] as? Int, SCFrameStatus(rawValue: raw) == .complete else { return }
        }
        let pts = CMSampleBufferGetPresentationTimeStamp(sb)
        if state == .paused { return }
        if let p = pausedAt {
            // Resume: shift all following samples back by the paused gap.
            pauseOffset = CMTimeAdd(pauseOffset, CMTimeSubtract(pts, p))
            pausedAt = nil
        }
        if !sessionStarted {
            guard type == .screen else { return }
            writer.startSession(atSourceTime: pts)
            sessionStarted = true
        }
        lastPTS = pts
        let buffer = pauseOffset == .zero ? sb : retimed(sb, by: pauseOffset)
        guard let buffer else { return }
        switch type {
        case .screen: if videoInput?.isReadyForMoreMediaData == true { videoInput?.append(buffer) }
        case .audio: if audioInput?.isReadyForMoreMediaData == true { audioInput?.append(buffer) }
        default: if micInput?.isReadyForMoreMediaData == true { micInput?.append(buffer) }
        }
    }

    private func retimed(_ sb: CMSampleBuffer, by offset: CMTime) -> CMSampleBuffer? {
        var count: CMItemCount = 0
        CMSampleBufferGetSampleTimingInfoArray(sb, entryCount: 0, arrayToFill: nil, entriesNeededOut: &count)
        var info = [CMSampleTimingInfo](repeating: CMSampleTimingInfo(), count: count)
        CMSampleBufferGetSampleTimingInfoArray(sb, entryCount: count, arrayToFill: &info, entriesNeededOut: &count)
        for i in 0..<count {
            info[i].presentationTimeStamp = CMTimeSubtract(info[i].presentationTimeStamp, offset)
            if info[i].decodeTimeStamp.isValid { info[i].decodeTimeStamp = CMTimeSubtract(info[i].decodeTimeStamp, offset) }
        }
        var out: CMSampleBuffer?
        CMSampleBufferCreateCopyWithNewTiming(allocator: nil, sampleBuffer: sb, sampleTimingEntryCount: count, sampleTimingArray: &info, sampleBufferOut: &out)
        return out
    }

    func stream(_ stream: SCStream, didStopWithError error: Error) {
        // Keep what was recorded so far and report it.
        DispatchQueue.main.async { if self.state != .idle { self.finishWriting(discard: false, failure: error) } }
    }
}

/// Outline around the recording area (dashed while waiting, solid red while recording).
final class RecordingFrameWindow: NSPanel {
    var recording = false { didSet { contentView?.needsDisplay = true } }
    init(around r: NSRect) {
        super.init(contentRect: r.insetBy(dx: -3, dy: -3), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        isOpaque = false; backgroundColor = .clear; ignoresMouseEvents = true
        level = .screenSaver; sharingType = .none; hasShadow = false
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        contentView = FrameView(owner: self)
    }
    private final class FrameView: NSView {
        weak var owner: RecordingFrameWindow?
        init(owner: RecordingFrameWindow) { self.owner = owner; super.init(frame: .zero) }
        required init?(coder: NSCoder) { fatalError() }
        override func draw(_ dirtyRect: NSRect) {
            let p = NSBezierPath(rect: bounds.insetBy(dx: 1.5, dy: 1.5))
            p.lineWidth = 2
            if owner?.recording == true { NSColor(hex: 0xC42B1C).setStroke() }
            else { NSColor.white.setStroke(); p.setLineDash([6, 4], count: 2, phase: 0) }
            p.stroke()
        }
    }
}

/// Recording toolbar (RecordingOverlayToolbar): Start / timer, pause, stop, mic, system audio, discard.
final class RecordingToolbarWindow: NSPanel {
    private let view: RecordingToolbarView
    init(screen: NSScreen, recorder: ScreenRecorder) {
        view = RecordingToolbarView(recorder: recorder)
        let size = NSSize(width: 300, height: 48)
        let f = screen.frame
        super.init(contentRect: NSRect(x: round(f.midX - size.width / 2), y: f.maxY - 8 - size.height, width: size.width, height: size.height),
                   styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        isOpaque = false; backgroundColor = .clear; hasShadow = true
        level = NSWindow.Level(rawValue: NSWindow.Level.screenSaver.rawValue + 1)
        sharingType = .none
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        isMovableByWindowBackground = true
        contentView = view
        view.frame = NSRect(origin: .zero, size: size)
    }
    func refresh() { view.refresh() }
}

final class RecordingToolbarView: NSView {
    override var isFlipped: Bool { true }
    private unowned let recorder: ScreenRecorder
    private let start = FluentButton(style: .accent, title: "Start", tooltip: "Start recording")
    private let pause = FluentButton(style: .overlaySubtle, glyph: .pause, tooltip: "Pause recording")
    private let stop = FluentButton(style: .overlaySubtle, glyph: .stop, tooltip: "Stop recording")
    private let mic = FluentButton(style: .overlaySubtle, glyph: .mic, tooltip: "Mute microphone")
    private let sys = FluentButton(style: .overlaySubtle, glyph: .systemAudio, tooltip: "Mute system audio")
    private let discard = FluentButton(style: .overlaySubtle, glyph: .close, tooltip: "Cancel recording (Esc)")
    private var timer: Timer?

    init(recorder: ScreenRecorder) {
        self.recorder = recorder
        super.init(frame: .zero)
        [start, pause, stop, mic, sys, discard].forEach(addSubview)
        start.action = { [weak recorder] in recorder?.start() }
        pause.action = { [weak recorder] in recorder?.togglePause() }
        stop.action = { [weak recorder] in recorder?.stop() }
        mic.action = { [weak recorder] in recorder?.toggleMic() }
        sys.action = { [weak recorder] in recorder?.toggleSystemAudio() }
        discard.action = { [weak recorder] in recorder?.discard() }
        timer = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] _ in self?.needsDisplay = true }
        refresh()
    }
    required init?(coder: NSCoder) { fatalError() }

    func refresh() {
        let st = recorder.state
        let live = st == .recording || st == .paused
        start.isHidden = live
        pause.isHidden = !live
        stop.isHidden = !live
        pause.glyph = st == .paused ? .record : .pause
        pause.tooltipText = st == .paused ? "Resume recording" : "Pause recording"
        mic.isToggled = !recorder.micOn
        mic.tooltipText = recorder.micOn ? "Mute microphone" : "Unmute microphone"
        sys.isToggled = !recorder.systemAudioOn
        sys.tooltipText = recorder.systemAudioOn ? "Mute system audio" : "Unmute system audio"
        let micDenied = [.denied, .restricted].contains(AVCaptureDevice.authorizationStatus(for: .audio))
        mic.isEnabled = st == .ready && !micDenied
        if micDenied { mic.tooltipText = Permissions.needs(.microphone) }
        sys.isEnabled = st == .ready
        let y: CGFloat = 8
        if live {
            pause.frame = NSRect(x: 88, y: y, width: 36, height: 32)
            stop.frame = NSRect(x: 128, y: y, width: 36, height: 32)
        } else {
            start.frame = NSRect(x: 8, y: y, width: 100, height: 32)
        }
        mic.frame = NSRect(x: 176, y: y, width: 36, height: 32)
        sys.frame = NSRect(x: 216, y: y, width: 36, height: 32)
        discard.frame = NSRect(x: 256, y: y, width: 36, height: 32)
        subviews.forEach { $0.needsDisplay = true }
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        let p = NSBezierPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5), xRadius: 8, yRadius: 8)
        Fluent.overlayToolbarFill.setFill(); p.fill()
        NSColor(white: 0, alpha: 0.1).setStroke(); p.stroke()
        if recorder.state == .recording || recorder.state == .paused {
            let e = Int(recorder.elapsed)
            let t = String(format: "%02d:%02d:%02d", e / 3600, (e / 60) % 60, e % 60)
            NSColor(hex: 0xC42B1C).withAlphaComponent(recorder.state == .paused ? 0.4 : 1).setFill()
            NSBezierPath(ovalIn: NSRect(x: 14, y: 20, width: 8, height: 8)).fill()
            drawText(t, in: NSRect(x: 26, y: 0, width: 60, height: bounds.height), font: NSFont.monospacedDigitSystemFont(ofSize: 13, weight: .regular), color: Fluent.textPrimary)
        }
        Fluent.separator.setFill()
        NSRect(x: 170, y: 12, width: 1, height: 24).fill()
    }
}
