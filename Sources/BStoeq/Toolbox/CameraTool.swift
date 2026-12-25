import AppKit
@preconcurrency import AVFoundation
import SwiftUI
import Vision
import BStoeqCore

/// The camera for photos, videos and reading codes. It runs only while its page is open.
@MainActor final class CameraTool: NSObject, ObservableObject {
    struct Device: Identifiable, Hashable { let id: String; let name: String }
    @Published private(set) var devices: [Device] = []
    @Published var deviceID = "" { didSet { if deviceID != oldValue, running || failed, let page { Task { await start(for: page) } } } }
    @Published private(set) var running = false
    /// The camera did not start; the user has been told why.
    @Published private(set) var failed = false
    @Published private(set) var filming = false
    @Published private(set) var filmStart: Date?
    /// Every code seen, for the barcode reader.
    var onCode: (([ScannedCode]) -> Void)?
    let session = AVCaptureSession()

    private unowned let box: Toolbox
    private let queue = DispatchQueue(label: "local.barlet.camera")
    private let photo = AVCapturePhotoOutput()
    private let movie = AVCaptureMovieFileOutput()
    private let frames = AVCaptureVideoDataOutput()
    private nonisolated(unsafe) var lastRead = Date.distantPast
    private var generation = 0
    /// The page the camera runs for. The next one starts it before the last one is gone.
    private var page: ToolKind?
    private var filmWaiters: [CheckedContinuation<Void, Never>] = []

    init(box: Toolbox) { self.box = box; super.init() }

    /// false when the camera could not be started; true when it runs or a newer call has taken over.
    @discardableResult func start(for page: ToolKind) async -> Bool {
        // What was said about the last try no longer holds.
        if failed { box.notice = nil }
        generation += 1; self.page = page; failed = false
        let generation = generation, sound = page == .takeVideo, reading = page == .readBarcode
        // The page that was open before may still be completing its film with the same camera.
        if filming { await finishFilm() }
        let allowed = await box.capture.mayUse(.video), withSound = allowed && sound ? await box.capture.mayUse(.audio) : false
        guard generation == self.generation else { return true }
        guard allowed else { return fail("Kamera izni verilmedi.", settings: "Privacy_Camera") }
        if sound, !withSound { box.report("Mikrofon izni verilmedi.", settings: "Privacy_Microphone") }
        let found = AVCaptureDevice.DiscoverySession(deviceTypes: [.builtInWideAngleCamera, .external, .continuityCamera], mediaType: .video, position: .unspecified).devices
        devices = found.map { Device(id: $0.uniqueID, name: $0.localizedName) }
        guard let device = found.first(where: { $0.uniqueID == deviceID }) ?? found.first else { return fail("Kamera bulunamadı.") }
        let session = session, photo = photo, movie = movie, frames = frames
        if reading { frames.setSampleBufferDelegate(self, queue: queue); frames.alwaysDiscardsLateVideoFrames = true }
        let ready: Bool = await withCheckedContinuation { continuation in
            queue.async {
                session.beginConfiguration()
                session.inputs.forEach(session.removeInput); session.outputs.forEach(session.removeOutput)
                var ready = false
                if let input = try? AVCaptureDeviceInput(device: device), session.canAddInput(input) { session.addInput(input); ready = true }
                if withSound, let microphone = AVCaptureDevice.default(for: .audio), let input = try? AVCaptureDeviceInput(device: microphone), session.canAddInput(input) { session.addInput(input) }
                for output in reading ? [frames as AVCaptureOutput] : [photo, movie] where session.canAddOutput(output) { session.addOutput(output) }
                session.commitConfiguration()
                if ready, !session.isRunning { session.startRunning() }
                continuation.resume(returning: ready && session.isRunning)
            }
        }
        // The page may have been left while the camera was starting.
        guard generation == self.generation else { return true }
        running = ready
        if deviceID != device.uniqueID { running = false; deviceID = device.uniqueID; running = ready }
        return ready || fail("Kamera açılamadı. Başka bir uygulama kullanıyor olabilir.")
    }
    private func fail(_ key: String, settings pane: String? = nil) -> Bool { running = false; failed = true; box.report(key, settings: pane); return false }
    /// A page that goes away stops only its own camera, not the one that the next page has started already.
    func stop(for page: ToolKind? = nil) {
        if let page, page != self.page { return }
        generation += 1; self.page = nil; onCode = nil; failed = false
        let session = session, close = { [queue] in queue.async { if session.isRunning { session.stopRunning() }; session.inputs.forEach(session.removeInput) } }
        running = false
        let mine = generation
        // Another page may have started the camera again by the time the film is complete.
        if filming { Task { await finishFilm(); if mine == generation { close() } } } else { close() }
    }

    func takePhoto() {
        guard running, photo.connection(with: .video)?.isActive == true else { return }
        box.attempt {
            try box.capture.checkFolder()
            photo.capturePhoto(with: AVCapturePhotoSettings(format: [AVVideoCodecKey: AVVideoCodecType.jpeg]), delegate: self)
        }
    }
    func toggleFilm() {
        if filming { Task { await finishFilm() }; return }
        guard running, movie.connection(with: .video)?.isActive == true else { return }
        box.attempt {
            let url = try box.capture.freshURL(ToolKind.takeVideo.titleKey, "mov")
            movie.startRecording(to: url, recordingDelegate: self); filming = true; filmStart = Date()
        }
    }
    func finishFilm() async {
        guard filming else { return }
        await withCheckedContinuation { filmWaiters.append($0); if filmWaiters.count == 1 { movie.stopRecording() } }
    }
    private func filmFinished(_ url: URL, _ error: Error?) {
        filming = false; filmStart = nil
        // "Finished" can arrive as an error whose file is complete, such as when the disk is full.
        let complete = error == nil || (error as NSError?)?.userInfo[AVErrorRecordingSuccessfullyFinishedKey] as? Bool == true
        if complete { box.capture.finished(url) } else { box.report("Kayıt tamamlanamadı.") }
        let waiting = filmWaiters; filmWaiters = []; waiting.forEach { $0.resume() }
    }
}

extension CameraTool: AVCapturePhotoCaptureDelegate, AVCaptureFileOutputRecordingDelegate, AVCaptureVideoDataOutputSampleBufferDelegate {
    nonisolated func photoOutput(_ output: AVCapturePhotoOutput, didFinishProcessingPhoto photo: AVCapturePhoto, error: Error?) {
        let data = photo.fileDataRepresentation()
        Task { @MainActor in
            self.box.attempt {
                guard let data else { throw ToolError.message("Fotoğraf çekilemedi.") }
                let url = try self.box.capture.freshURL("Fotoğraf", "jpg")
                try data.write(to: url, options: .withoutOverwriting); self.box.capture.finished(url)
            }
        }
    }
    nonisolated func fileOutput(_ output: AVCaptureFileOutput, didFinishRecordingTo url: URL, from connections: [AVCaptureConnection], error: Error?) {
        Task { @MainActor in self.filmFinished(url, error) }
    }
    nonisolated func captureOutput(_ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer, from connection: AVCaptureConnection) {
        // Four looks a second are plenty for a code held in front of the camera.
        guard Date().timeIntervalSince(lastRead) > 0.25, let buffer = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }
        lastRead = Date()
        let codes = Barcodes.read(VNImageRequestHandler(cvPixelBuffer: buffer))
        if !codes.isEmpty { Task { @MainActor in self.onCode?(codes) } }
    }
}

struct CameraPreview: NSViewRepresentable {
    let session: AVCaptureSession
    final class View: NSView {
        let preview = AVCaptureVideoPreviewLayer()
        override init(frame: NSRect) {
            super.init(frame: frame); wantsLayer = true
            preview.videoGravity = .resizeAspect; preview.backgroundColor = NSColor.black.cgColor; layer = preview
        }
        required init?(coder: NSCoder) { nil }
    }
    func makeNSView(context: Context) -> View { let view = View(); view.preview.session = session; return view }
    func updateNSView(_ view: View, context: Context) {}
    static func dismantleNSView(_ view: View, coordinator: ()) { view.preview.session = nil }
}
