import AVFoundation
import SwiftUI
import UIKit

/// The in-app camera for "Snap food": one AVCaptureSession on the back wide camera with a photo
/// output. Everything touching the session runs on its own serial queue (never the main thread);
/// callers use the async wrappers.
final class FoodCamera: NSObject, AVCapturePhotoCaptureDelegate, @unchecked Sendable {
    enum Setup: Equatable, Sendable {
        case ready(hasFlash: Bool)
        /// No camera (Simulator, or the camera is in use elsewhere).
        case unavailable
        case failed
    }

    let session = AVCaptureSession()
    private let queue = DispatchQueue(label: "forge.foodcamera.session")
    private let output = AVCapturePhotoOutput()
    private var configured = false
    private var hasFlash = false
    private var pending: ((Data?) -> Void)?

    /// Camera permission: true once allowed (asks the first time).
    static func requestAccess() async -> Bool {
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized: return true
        case .notDetermined: return await AVCaptureDevice.requestAccess(for: .video)
        default: return false
        }
    }

    /// Configures the session the first time, then starts it.
    func start() async -> Setup {
        await withCheckedContinuation { (c: CheckedContinuation<Setup, Never>) in
            queue.async { [self] in
                if !configured {
                    let r = configure()
                    guard case .ready = r else { c.resume(returning: r); return }
                }
                if !session.isRunning { session.startRunning() }
                c.resume(returning: .ready(hasFlash: hasFlash))
            }
        }
    }

    func stop() {
        queue.async { [self] in
            if session.isRunning { session.stopRunning() }
        }
    }

    private func configure() -> Setup {
        guard let device = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .back) else { return .unavailable }
        guard let input = try? AVCaptureDeviceInput(device: device) else { return .failed }
        session.beginConfiguration()
        session.sessionPreset = .photo
        guard session.canAddInput(input), session.canAddOutput(output) else {
            session.commitConfiguration()
            return .failed
        }
        session.addInput(input)
        session.addOutput(output)
        session.commitConfiguration()
        hasFlash = device.hasFlash
        configured = true
        return .ready(hasFlash: hasFlash)
    }

    /// Takes one photo; nil if the session isn't running or the capture failed.
    func capture(flash: Bool) async -> Data? {
        await withCheckedContinuation { (c: CheckedContinuation<Data?, Never>) in
            queue.async { [self] in
                guard configured, session.isRunning, pending == nil else { c.resume(returning: nil); return }
                let settings = AVCapturePhotoSettings()
                if output.supportedFlashModes.contains(.on), output.supportedFlashModes.contains(.off) {
                    settings.flashMode = flash ? .on : .off
                }
                pending = { c.resume(returning: $0) }
                output.capturePhoto(with: settings, delegate: self)
            }
        }
    }

    func photoOutput(_ output: AVCapturePhotoOutput, didFinishProcessingPhoto photo: AVCapturePhoto, error: Error?) {
        let data = error == nil ? photo.fileDataRepresentation() : nil
        queue.async { [self] in
            let done = pending
            pending = nil
            done?(data)
        }
    }
}

/// Full-screen live preview of the camera session.
struct FoodCameraPreview: UIViewRepresentable {
    let session: AVCaptureSession

    final class PreviewView: UIView {
        override class var layerClass: AnyClass { AVCaptureVideoPreviewLayer.self }
        var previewLayer: AVCaptureVideoPreviewLayer? { layer as? AVCaptureVideoPreviewLayer }
    }

    func makeUIView(context: Context) -> PreviewView {
        let v = PreviewView()
        v.backgroundColor = .black
        v.previewLayer?.session = session
        v.previewLayer?.videoGravity = .resizeAspectFill
        return v
    }

    func updateUIView(_ uiView: PreviewView, context: Context) {}
}
