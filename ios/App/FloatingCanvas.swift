import UIKit
import AVKit
import AVFoundation
import CoreMedia
import CoreVideo
import IOSurface

@MainActor
final class FloatingCanvas: NSObject, AVPictureInPictureControllerDelegate {
    static let shared = FloatingCanvas()

    var onStatusLog: ((String) -> Void)?

    private var hudWindow: UIWindow?
    private var pipController: AVPictureInPictureController?
    private var displayLayer: AVSampleBufferDisplayLayer?
    private var pipHostView: UIView?
    private var timebase: CMTimebase?
    private var frameTimer: Timer?
    private var silentAudioPlayer: AVAudioPlayer?
    private var possibleObservation: NSKeyValueObservation?
    private var pixelBufferPool: CVPixelBufferPool?
    private var poolSize: CGSize = .zero

    private var currentSurface: IOSurfaceRef?
    private var currentBannerText: String?
    private var pipCanvasSize = CGSize(width: 432, height: 768)
    private var pendingStartPiP = false
    private var surfaceObserver: NSObjectProtocol?

    override init() {
        super.init()
        surfaceObserver = NotificationCenter.default.addObserver(
            forName: NSNotification.Name("KernelOverlaySurfaceUpdated"),
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                self?.enqueueLatestFrame()
            }
        }
    }

    func showInAppOverlay(text: String) {
        hideInAppOverlay()
        guard let scene = UIApplication.shared.connectedScenes
            .compactMap({ $0 as? UIWindowScene })
            .first else { return }

        let win = UIWindow(windowScene: scene)
        win.windowLevel = .alert + 1
        win.backgroundColor = .clear
        win.isUserInteractionEnabled = false

        let label = UILabel()
        label.text = text
        label.font = .systemFont(ofSize: 38, weight: .black)
        label.textColor = UIColor(red: 0.0, green: 1.0, blue: 0.63, alpha: 1.0)
        label.textAlignment = .center
        label.layer.shadowColor = UIColor.green.cgColor
        label.layer.shadowRadius = 12
        label.layer.shadowOpacity = 0.9
        label.layer.shadowOffset = .zero
        label.translatesAutoresizingMaskIntoConstraints = false

        let vc = UIViewController()
        vc.view.backgroundColor = .clear
        vc.view.addSubview(label)
        NSLayoutConstraint.activate([
            label.centerXAnchor.constraint(equalTo: vc.view.centerXAnchor),
            label.topAnchor.constraint(equalTo: vc.view.safeAreaLayoutGuide.topAnchor, constant: 60)
        ])

        win.rootViewController = vc
        win.isHidden = false
        self.hudWindow = win
    }

    func hideInAppOverlay() {
        hudWindow?.isHidden = true
        hudWindow = nil
    }

    func startHomeScreenPiP(text: String) -> String {
        currentSurface = nil
        currentBannerText = text
        return startPiPWithCanvasSize(CGSize(width: 640, height: 360), summary: "PiP text '\(text)'")
    }

    func presentIOSurface(_ surface: IOSurfaceRef?, mode: String) -> String {
        currentBannerText = nil
        currentSurface = surface
        let targetSize: CGSize
        if let surf = surface {
            let w = IOSurfaceGetWidth(surf)
            let h = IOSurfaceGetHeight(surf)
            targetSize = (w > h) ? CGSize(width: 768, height: 432) : CGSize(width: 432, height: 768)
        } else {
            targetSize = CGSize(width: 432, height: 768)
        }

        if let pip = pipController, pip.isPictureInPictureActive, pipCanvasSize == targetSize {
            enqueueLatestFrame()
            return "Home-Screen PiP HUD updated (\(Int(targetSize.width))x\(Int(targetSize.height)))"
        }
        return startPiPWithCanvasSize(targetSize, summary: "Home-Screen PiP HUD (\(mode))")
    }

    private func startPiPWithCanvasSize(_ targetSize: CGSize, summary: String) -> String {
        guard AVPictureInPictureController.isPictureInPictureSupported() else {
            return "PiP not supported on this device."
        }

        do {
            try startSilentAudioSession()
        } catch {
            return "AudioSession error: \(error.localizedDescription)"
        }

        guard let scene = UIApplication.shared.connectedScenes
            .compactMap({ $0 as? UIWindowScene })
            .first,
              let mainWindow = scene.windows.first(where: { $0.isKeyWindow }) ?? scene.windows.first else {
            return "No active window found."
        }

        let needsRebuild = (pipController == nil || displayLayer == nil || pipHostView == nil || pipCanvasSize != targetSize)
        if needsRebuild {
            teardownPiPOnly()
            pipCanvasSize = targetSize

            let hostFrame = (targetSize.width > targetSize.height)
                ? CGRect(x: 16, y: 120, width: 224, height: 126)
                : CGRect(x: 16, y: 120, width: 135, height: 240)
            let host = UIView(frame: hostFrame)
            host.alpha = 0.02
            host.isUserInteractionEnabled = false
            host.backgroundColor = .black
            mainWindow.addSubview(host)
            self.pipHostView = host

            let layer = AVSampleBufferDisplayLayer()
            layer.frame = host.bounds
            layer.videoGravity = .resizeAspect
            layer.backgroundColor = UIColor.black.cgColor
            host.layer.addSublayer(layer)
            self.displayLayer = layer

            var tb: CMTimebase?
            if CMTimebaseCreateWithSourceClock(
                allocator: kCFAllocatorDefault,
                sourceClock: CMClockGetHostTimeClock(),
                timebaseOut: &tb
            ) == noErr, let tb {
                CMTimebaseSetTime(tb, time: .zero)
                CMTimebaseSetRate(tb, rate: 1.0)
                layer.controlTimebase = tb
                self.timebase = tb
            }

            host.layoutIfNeeded()
            enqueueLatestFrame()

            let contentSource = AVPictureInPictureController.ContentSource(
                sampleBufferDisplayLayer: layer,
                playbackDelegate: self
            )
            let pip = AVPictureInPictureController(contentSource: contentSource)
            pip.delegate = self
            pip.canStartPictureInPictureAutomaticallyFromInline = true
            self.pipController = pip

            pendingStartPiP = true
            possibleObservation = pip.observe(\.isPictureInPicturePossible, options: [.initial, .new]) { [weak self] controller, _ in
                Task { @MainActor in
                    guard let self else { return }
                    if controller.isPictureInPicturePossible, self.pendingStartPiP, !controller.isPictureInPictureActive {
                        self.attemptStartPiP(delay: 0.12)
                    }
                }
            }
        } else {
            enqueueLatestFrame()
            if let pip = pipController, !pip.isPictureInPictureActive {
                pendingStartPiP = true
                attemptStartPiP(delay: 0.12)
            }
        }

        startFrameTimer()
        attemptStartPiP(delay: 0.45)
        attemptStartPiP(delay: 1.0)

        return "\(summary) starting — swipe to Home Screen to float."
    }

    private func attemptStartPiP(delay: TimeInterval) {
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
            guard let self, let pip = self.pipController else { return }
            self.enqueueLatestFrame()
            guard self.pendingStartPiP, !pip.isPictureInPictureActive else { return }
            if pip.isPictureInPicturePossible {
                self.pendingStartPiP = false
                pip.startPictureInPicture()
            }
        }
    }

    private func startSilentAudioSession() throws {
        let session = AVAudioSession.sharedInstance()
        try session.setCategory(.playback, mode: .moviePlayback, options: [])
        try session.setActive(true)

        if silentAudioPlayer == nil {
            let wav = makeSilentWavData(durationSeconds: 1, sampleRate: 8000)
            let player = try AVAudioPlayer(data: wav)
            player.numberOfLoops = -1
            player.volume = 0.01
            player.prepareToPlay()
            silentAudioPlayer = player
        }
        if silentAudioPlayer?.isPlaying == false {
            silentAudioPlayer?.play()
        }
    }

    private func makeSilentWavData(durationSeconds: Int, sampleRate: Int) -> Data {
        let numSamples = durationSeconds * sampleRate
        let dataSize = numSamples * 2
        let riffSize = 36 + dataSize
        var data = Data()
        func appendLE32(_ v: UInt32) {
            var le = v.littleEndian
            data.append(Data(bytes: &le, count: 4))
        }
        func appendLE16(_ v: UInt16) {
            var le = v.littleEndian
            data.append(Data(bytes: &le, count: 2))
        }
        data.append(contentsOf: "RIFF".utf8)
        appendLE32(UInt32(riffSize))
        data.append(contentsOf: "WAVE".utf8)
        data.append(contentsOf: "fmt ".utf8)
        appendLE32(16)
        appendLE16(1) // PCM
        appendLE16(1) // Mono
        appendLE32(UInt32(sampleRate))
        appendLE32(UInt32(sampleRate * 2))
        appendLE16(2)
        appendLE16(16)
        data.append(contentsOf: "data".utf8)
        appendLE32(UInt32(dataSize))
        data.append(Data(count: dataSize))
        return data
    }

    private func startFrameTimer() {
        frameTimer?.invalidate()
        frameTimer = Timer.scheduledTimer(withTimeInterval: 1.0 / 10.0, repeats: true) { [weak self] _ in
            Task { @MainActor in
                self?.enqueueLatestFrame()
            }
        }
    }

    private func enqueueLatestFrame() {
        guard let layer = displayLayer else { return }
        if layer.status == .failed {
            layer.flush()
        }
        guard layer.isReadyForMoreMediaData else { return }

        if let sb = makeCurrentSampleBuffer() {
            layer.enqueue(sb)
        }
    }

    func stopAll() {
        hideInAppOverlay()
        pendingStartPiP = false
        currentSurface = nil
        currentBannerText = nil
        teardownPiPOnly()
        silentAudioPlayer?.stop()
        silentAudioPlayer = nil
    }

    private func teardownPiPOnly() {
        frameTimer?.invalidate()
        frameTimer = nil
        possibleObservation?.invalidate()
        possibleObservation = nil
        if let pip = pipController, pip.isPictureInPictureActive {
            pip.stopPictureInPicture()
        }
        pipController = nil
        displayLayer?.flushAndRemoveImage()
        displayLayer?.removeFromSuperlayer()
        displayLayer = nil
        pipHostView?.removeFromSuperview()
        pipHostView = nil
        timebase = nil
        pixelBufferPool = nil
        poolSize = .zero
    }

    private func ensurePixelBuffer(size: CGSize) -> CVPixelBuffer? {
        let w = Int(size.width)
        let h = Int(size.height)
        if pixelBufferPool == nil || poolSize != size {
            var pool: CVPixelBufferPool?
            let poolAttrs: [String: Any] = [
                kCVPixelBufferPoolMinimumBufferCountKey as String: 3
            ]
            let pbAttrs: [String: Any] = [
                kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
                kCVPixelBufferWidthKey as String: w,
                kCVPixelBufferHeightKey as String: h,
                kCVPixelBufferCGImageCompatibilityKey as String: true,
                kCVPixelBufferCGBitmapContextCompatibilityKey as String: true,
                kCVPixelBufferIOSurfacePropertiesKey as String: [:]
            ]
            if CVPixelBufferPoolCreate(kCFAllocatorDefault, poolAttrs as CFDictionary, pbAttrs as CFDictionary, &pool) == kCVReturnSuccess {
                pixelBufferPool = pool
                poolSize = size
            }
        }
        guard let pool = pixelBufferPool else { return nil }
        var pb: CVPixelBuffer?
        guard CVPixelBufferPoolCreatePixelBuffer(kCFAllocatorDefault, pool, &pb) == kCVReturnSuccess else {
            return nil
        }
        return pb
    }

    private func makeCurrentSampleBuffer() -> CMSampleBuffer? {
        guard let pixelBuffer = ensurePixelBuffer(size: pipCanvasSize) else {
            return nil
        }
        let w = Int(pipCanvasSize.width)
        let h = Int(pipCanvasSize.height)

        CVPixelBufferLockBaseAddress(pixelBuffer, [])
        if let ctx = CGContext(
            data: CVPixelBufferGetBaseAddress(pixelBuffer),
            width: w,
            height: h,
            bitsPerComponent: 8,
            bytesPerRow: CVPixelBufferGetBytesPerRow(pixelBuffer),
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
        ) {
            ctx.setFillColor(UIColor(red: 0.03, green: 0.05, blue: 0.08, alpha: 1.0).cgColor)
            ctx.fill(CGRect(origin: .zero, size: pipCanvasSize))

            // Subtle HUD frame border so floating bounds are visible on Home Screen
            ctx.setStrokeColor(UIColor(red: 0.0, green: 1.0, blue: 0.63, alpha: 0.45).cgColor)
            ctx.setLineWidth(3.0)
            ctx.stroke(CGRect(x: 2, y: 2, width: pipCanvasSize.width - 4, height: pipCanvasSize.height - 4))

            if let surf = currentSurface {
                drawIOSurface(surf, into: ctx, canvasSize: pipCanvasSize)
            } else if let text = currentBannerText {
                UIGraphicsPushContext(ctx)
                let pStyle = NSMutableParagraphStyle()
                pStyle.alignment = .center
                let attrsText: [NSAttributedString.Key: Any] = [
                    .font: UIFont.systemFont(ofSize: 64, weight: .black),
                    .foregroundColor: UIColor(red: 0.0, green: 1.0, blue: 0.63, alpha: 1.0),
                    .paragraphStyle: pStyle
                ]
                let ns = text as NSString
                let rect = CGRect(x: 16, y: (pipCanvasSize.height - 80) / 2, width: pipCanvasSize.width - 32, height: 84)
                ns.draw(in: rect, withAttributes: attrsText)
                UIGraphicsPopContext()
            }
        }
        CVPixelBufferUnlockBaseAddress(pixelBuffer, [])

        var formatDesc: CMVideoFormatDescription?
        guard CMVideoFormatDescriptionCreateForImageBuffer(allocator: kCFAllocatorDefault, imageBuffer: pixelBuffer, formatDescriptionOut: &formatDesc) == noErr,
              let fmt = formatDesc else {
            return nil
        }

        let pts = timebase.map { CMTimebaseGetTime($0) } ?? .zero
        var timing = CMSampleTimingInfo(
            duration: CMTime(value: 1, timescale: 10),
            presentationTimeStamp: pts,
            decodeTimeStamp: .invalid
        )
        var sampleBuffer: CMSampleBuffer?
        guard CMSampleBufferCreateReadyWithImageBuffer(
            allocator: kCFAllocatorDefault,
            imageBuffer: pixelBuffer,
            formatDescription: fmt,
            sampleTiming: &timing,
            sampleBufferOut: &sampleBuffer
        ) == noErr, let sb = sampleBuffer else {
            return nil
        }

        if let attachments = CMSampleBufferGetSampleAttachmentsArray(sb, createIfNecessary: true),
           CFArrayGetCount(attachments) > 0 {
            let dict = unsafeBitCast(CFArrayGetValueAtIndex(attachments, 0), to: CFMutableDictionary.self)
            CFDictionarySetValue(
                dict,
                Unmanaged.passUnretained(kCMSampleAttachmentKey_DisplayImmediately).toOpaque(),
                Unmanaged.passUnretained(kCFBooleanTrue).toOpaque()
            )
        }
        return sb
    }

    private func drawIOSurface(_ surface: IOSurfaceRef, into ctx: CGContext, canvasSize: CGSize) {
        IOSurfaceLock(surface, .readOnly, nil)
        defer { IOSurfaceUnlock(surface, .readOnly, nil) }

        let sw = IOSurfaceGetWidth(surface)
        let sh = IOSurfaceGetHeight(surface)
        let bpr = IOSurfaceGetBytesPerRow(surface)
        let base = IOSurfaceGetBaseAddress(surface)
        guard sw > 0, sh > 0 else { return }

        guard let srcCtx = CGContext(
            data: base,
            width: sw,
            height: sh,
            bitsPerComponent: 8,
            bytesPerRow: bpr,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
        ), let img = srcCtx.makeImage() else {
            return
        }

        let scale = min(canvasSize.width / CGFloat(sw), canvasSize.height / CGFloat(sh))
        let dw = CGFloat(sw) * scale
        let dh = CGFloat(sh) * scale
        let dx = (canvasSize.width - dw) * 0.5
        let dy = (canvasSize.height - dh) * 0.5
        ctx.draw(img, in: CGRect(x: dx, y: dy, width: dw, height: dh))
    }

    nonisolated func pictureInPictureControllerWillStartPictureInPicture(_ pictureInPictureController: AVPictureInPictureController) {
        Task { @MainActor in
            self.onStatusLog?("[+] Home-Screen PiP active — swipe out to see HUD float.")
        }
    }

    nonisolated func pictureInPictureController(_ pictureInPictureController: AVPictureInPictureController, failedToStartPictureInPictureWithError error: Error) {
        Task { @MainActor in
            self.pendingStartPiP = false
            self.onStatusLog?("[-] PiP failed: \(error.localizedDescription)")
        }
    }

    nonisolated func pictureInPictureControllerDidStopPictureInPicture(_ pictureInPictureController: AVPictureInPictureController) {
        Task { @MainActor in
            self.frameTimer?.invalidate()
            self.frameTimer = nil
            self.onStatusLog?("[*] Home-Screen PiP stopped.")
        }
    }
}

extension FloatingCanvas: AVPictureInPictureSampleBufferPlaybackDelegate {
    nonisolated func pictureInPictureController(_ pictureInPictureController: AVPictureInPictureController, setPlaying playing: Bool) {}
    nonisolated func pictureInPictureControllerTimeRangeForPlayback(_ pictureInPictureController: AVPictureInPictureController) -> CMTimeRange {
        CMTimeRange(start: .zero, duration: CMTime(seconds: 3600, preferredTimescale: 1))
    }
    nonisolated func pictureInPictureControllerIsPlaybackPaused(_ pictureInPictureController: AVPictureInPictureController) -> Bool { false }
    nonisolated func pictureInPictureController(_ pictureInPictureController: AVPictureInPictureController, didTransitionToRenderSize newRenderSize: CMVideoDimensions) {}
    nonisolated func pictureInPictureController(_ pictureInPictureController: AVPictureInPictureController, skipByInterval skipInterval: CMTime, completion completionHandler: @escaping () -> Void) {
        completionHandler()
    }
}
