import UIKit
import AVKit
import AVFoundation
import CoreMedia
import CoreVideo

@MainActor
final class FloatingCanvas: NSObject, AVPictureInPictureControllerDelegate {
    static let shared = FloatingCanvas()

    private var hudWindow: UIWindow?
    private var pipController: AVPictureInPictureController?
    private var displayLayer: AVSampleBufferDisplayLayer?
    private var pipHostView: UIView?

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
        guard AVPictureInPictureController.isPictureInPictureSupported() else {
            return "PiP not supported on this device."
        }

        do {
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.playback, mode: .moviePlayback, options: [.mixWithOthers])
            try session.setActive(true)
        } catch {
            return "AudioSession error: \(error.localizedDescription)"
        }

        guard let scene = UIApplication.shared.connectedScenes
            .compactMap({ $0 as? UIWindowScene })
            .first,
              let rootView = scene.windows.first?.rootViewController?.view else {
            return "No active window found."
        }

        pipHostView?.removeFromSuperview()
        let host = UIView(frame: CGRect(x: 0, y: 0, width: 320, height: 120))
        host.alpha = 0.01
        host.isUserInteractionEnabled = false
        rootView.addSubview(host)
        self.pipHostView = host

        let layer = AVSampleBufferDisplayLayer()
        layer.frame = host.bounds
        layer.videoGravity = .resizeAspect
        host.layer.addSublayer(layer)
        self.displayLayer = layer

        if let sb = makeTextSampleBuffer(text: text, size: CGSize(width: 640, height: 240)) {
            layer.enqueue(sb)
        }

        let contentSource = AVPictureInPictureController.ContentSource(
            sampleBufferDisplayLayer: layer,
            playbackDelegate: self
        )
        let pip = AVPictureInPictureController(contentSource: contentSource)
        pip.delegate = self
        pip.canStartPictureInPictureAutomaticallyFromInline = true
        self.pipController = pip

        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) {
            pip.startPictureInPicture()
        }
        return "PiP started for '\(text)' — swipe to Home Screen to see it float."
    }

    func stopAll() {
        hideInAppOverlay()
        pipController?.stopPictureInPicture()
        pipController = nil
        pipHostView?.removeFromSuperview()
        pipHostView = nil
    }

    private func makeTextSampleBuffer(text: String, size: CGSize) -> CMSampleBuffer? {
        let w = Int(size.width)
        let h = Int(size.height)
        var pb: CVPixelBuffer?
        let attrs: [String: Any] = [
            kCVPixelBufferCGImageCompatibilityKey as String: true,
            kCVPixelBufferCGBitmapContextCompatibilityKey as String: true,
            kCVPixelBufferIOSurfacePropertiesKey as String: [:]
        ]
        guard CVPixelBufferCreate(kCFAllocatorDefault, w, h, kCVPixelFormatType_32BGRA, attrs as CFDictionary, &pb) == kCVReturnSuccess,
              let pixelBuffer = pb else {
            return nil
        }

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
            ctx.setFillColor(UIColor(red: 0.04, green: 0.06, blue: 0.09, alpha: 1.0).cgColor)
            ctx.fill(CGRect(origin: .zero, size: size))

            UIGraphicsPushContext(ctx)
            let pStyle = NSMutableParagraphStyle()
            pStyle.alignment = .center
            let attrsText: [NSAttributedString.Key: Any] = [
                .font: UIFont.systemFont(ofSize: 72, weight: .black),
                .foregroundColor: UIColor(red: 0.0, green: 1.0, blue: 0.63, alpha: 1.0),
                .paragraphStyle: pStyle
            ]
            let ns = text as NSString
            let rect = CGRect(x: 0, y: (CGFloat(h) - 86) / 2, width: CGFloat(w), height: 90)
            ns.draw(in: rect, withAttributes: attrsText)
            UIGraphicsPopContext()
        }
        CVPixelBufferUnlockBaseAddress(pixelBuffer, [])

        var formatDesc: CMVideoFormatDescription?
        guard CMVideoFormatDescriptionCreateForImageBuffer(allocator: kCFAllocatorDefault, imageBuffer: pixelBuffer, formatDescriptionOut: &formatDesc) == noErr,
              let fmt = formatDesc else {
            return nil
        }

        var timing = CMSampleTimingInfo(
            duration: CMTime(value: 1, timescale: 1),
            presentationTimeStamp: .zero,
            decodeTimeStamp: .invalid
        )
        var sampleBuffer: CMSampleBuffer?
        CMSampleBufferCreateReadyWithImageBuffer(
            allocator: kCFAllocatorDefault,
            imageBuffer: pixelBuffer,
            formatDescription: fmt,
            sampleTiming: &timing,
            sampleBufferOut: &sampleBuffer
        )
        return sampleBuffer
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
