import AVFoundation
import CoreImage
import SwiftUI
import UIKit
import Vision

/// The cameras of this app. First the system's own, which the profile
/// photo uses and Scan used until its redesign. Then the live camera of
/// Scan (docs/ui-v4-spec.md §12): a preview the app draws its own controls
/// over, with Vision finding a cat on the phone, so the corner brackets can
/// go to it. The simulator has no camera, so UI tests never reach the live
/// one (`state == .unavailable`); the Scan screen then hands out drawn
/// photos, as it does today under `world.drawn`.
///
/// While Scan asks for it (`startLive`), the frames a cat is found in are
/// also what live recognition looks at (Live.swift): the cat's square and
/// the whole frame, at most twice a second and one at a time. They are
/// handed on in memory; nothing here writes or sends one. The same frames
/// are what an automatic photo is chosen from (Auto.swift), so each says
/// how sharp it is.

/// The system's camera, for Scan a cat's photos and for the profile photo.
/// iOS asks for it the first time, with the one sentence in the project's
/// Info.plist keys; neither screen asks anything else.
struct CameraView: UIViewControllerRepresentable {
    /// The front camera first, when the phone has one (the profile photo);
    /// otherwise the system's own choice, the back one (a cat).
    var front = false
    let took: (UIImage) -> Void
    /// Closed with no photo ("Cancel"); `close` follows it, as it follows
    /// a photo taken.
    var cancelled: () -> Void = {}
    let close: () -> Void

    /// Whether this phone has a camera at all: the simulator has none.
    static var available: Bool {
        UIImagePickerController.isSourceTypeAvailable(.camera)
    }

    func makeUIViewController(context: Context) -> UIImagePickerController {
        let picker = UIImagePickerController()
        picker.sourceType = .camera
        if front && UIImagePickerController.isCameraDeviceAvailable(.front) {
            picker.cameraDevice = .front
        }
        picker.delegate = context.coordinator
        return picker
    }

    func updateUIViewController(_ picker: UIImagePickerController, context: Context) {}

    func makeCoordinator() -> Coordinator {
        Coordinator(self)
    }

    final class Coordinator: NSObject, UIImagePickerControllerDelegate, UINavigationControllerDelegate {
        private let parent: CameraView

        init(_ parent: CameraView) {
            self.parent = parent
        }

        func imagePickerController(_ picker: UIImagePickerController, didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey: Any]) {
            if let image = info[.originalImage] as? UIImage {
                parent.took(image)
            } else {
                parent.cancelled()
            }
            parent.close()
        }

        func imagePickerControllerDidCancel(_ picker: UIImagePickerController) {
            parent.cancelled()
            parent.close()
        }
    }
}

/// The live camera of Scan: the session, the next shot, and where a cat is.
/// Everything a screen reads is published on the main thread; the session
/// itself is only touched on the rig's own queue.
@MainActor
final class CameraModel: NSObject, ObservableObject {
    enum State: Equatable {
        case starting, running, denied, unavailable
    }

    @Published private(set) var state: State = .starting
    /// For the next shot. A camera with no flash ignores it.
    @Published var flashOn = false
    @Published private(set) var front = false
    /// Where a cat is, in metadata-output coordinates (0…1, origin at the
    /// top left of the camera's own landscape frame), or nil when none has
    /// been seen for a moment.
    @Published private(set) var catBox: CGRect?
    /// A hold on the shutter is recording: frames become photos.
    @Published private(set) var recording = false

    /// The longest a hold records, and how often it keeps a frame.
    static let longest: TimeInterval = 20
    static let every: Double = 1

    let session: AVCaptureSession
    private let rig: CameraRig

    override init() {
        let session = AVCaptureSession()
        self.session = session
        self.rig = CameraRig(session: session)
        super.init()
        rig.watcher.seen = { [weak self] box in
            Task { @MainActor [weak self] in
                self?.saw(box)
            }
        }
    }

    /// Asks for the camera if nobody was asked yet, then starts it. The
    /// camera is looked for before the question, so a simulator, which has
    /// none, is never asked anything.
    func start() {
        if AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .back) == nil {
            state = .unavailable
            return
        }
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized:
            run()
        case .notDetermined:
            AVCaptureDevice.requestAccess(for: .video) { [weak self] granted in
                Task { @MainActor [weak self] in
                    if granted {
                        self?.run()
                    } else {
                        self?.refused()
                    }
                }
            }
        default:
            state = .denied
        }
    }

    func stop() {
        rig.stop()
        catBox = nil
    }

    /// Starts keeping a frame about every second, each handed to `kept`
    /// upright, until `stopRecording`.
    func startRecording(_ kept: @escaping @MainActor (UIImage) -> Void) {
        guard state == .running, !recording else { return }
        recording = true
        rig.startBurst(front: front, every: CameraModel.every) { frame in
            let image = UIImage(cgImage: frame)
            Task { @MainActor in
                kept(image)
            }
        }
    }

    func stopRecording() {
        guard recording else { return }
        recording = false
        rig.stopBurst()
    }

    /// Live recognition and automatic photos: while a cat is in view, its
    /// square and the whole frame are handed to `saw`, at most twice a second
    /// (`CatWatcher.liveEvery`). The next one is not made until `saw` has
    /// returned, so the model never looks at two at once.
    func startLive(_ saw: @escaping @MainActor (LiveFrame) async -> Void) {
        guard state == .running else { return }
        let rig = self.rig
        rig.startLive(front: front) { frame in
            Task { @MainActor in
                await saw(frame)
                rig.liveDone()
            }
        }
    }

    func stopLive() {
        rig.stopLive()
    }

    /// The other camera, back or front.
    func flip() {
        catBox = nil
        rig.flip { [weak self] front in
            Task { @MainActor [weak self] in
                self?.flipped(front)
            }
        }
    }

    /// One photo, upright, or nil when the camera gave none.
    func shoot() async -> UIImage? {
        let flash = flashOn
        let rig = self.rig
        let data: Data? = await withCheckedContinuation { (waiting: CheckedContinuation<Data?, Never>) in
            rig.shoot(flash: flash) { data in
                waiting.resume(returning: data)
            }
        }
        guard let data else {
            return nil
        }
        return UIImage(data: data)
    }

    private func run() {
        rig.start { [weak self] running in
            Task { @MainActor [weak self] in
                self?.started(running)
            }
        }
    }

    private func refused() {
        state = .denied
    }

    private func started(_ running: Bool) {
        state = running ? .running : .unavailable
    }

    private func flipped(_ front: Bool) {
        self.front = front
        catBox = nil
        rig.liveFacing(front)
    }

    private func saw(_ box: CGRect?) {
        if catBox != box {
            catBox = box
        }
    }
}

/// The session's work, off the main thread: `startRunning` blocks, and so
/// can a change of camera. Everything here runs on one serial queue, so it
/// needs no lock but the one around the photos being taken.
final class CameraRig: NSObject, @unchecked Sendable {
    let watcher = CatWatcher()
    private let session: AVCaptureSession
    private let queue = DispatchQueue(label: "bgucats.camera.session")
    private let frames = DispatchQueue(label: "bgucats.camera.frames")
    private let photos = AVCapturePhotoOutput()
    private let video = AVCaptureVideoDataOutput()
    private var input: AVCaptureDeviceInput?
    private var configured = false
    /// A photo's delegate is kept until the photo is done: the output
    /// holds it weakly.
    private var takers: [Int64: PhotoTaker] = [:]
    private let lock = NSLock()

    init(session: AVCaptureSession) {
        self.session = session
        super.init()
    }

    func start(_ done: @escaping @Sendable (Bool) -> Void) {
        queue.async {
            if !self.configured {
                self.configured = self.configure()
            }
            if self.configured && !self.session.isRunning {
                self.session.startRunning()
            }
            done(self.configured && self.session.isRunning)
        }
    }

    func stop() {
        queue.async {
            if self.session.isRunning {
                self.session.stopRunning()
            }
        }
        stopBurst()
        stopLive()
    }

    /// Keeps a frame every `every` seconds until `stopBurst`, on the
    /// frames' queue, where the watcher reads them.
    func startBurst(front: Bool, every: Double, _ kept: @escaping @Sendable (CGImage) -> Void) {
        let watcher = self.watcher
        frames.async {
            watcher.burstFront = front
            watcher.burstEvery = every
            watcher.burst = kept
        }
    }

    func stopBurst() {
        let watcher = self.watcher
        frames.async {
            watcher.burst = nil
        }
    }

    /// Live recognition's frames, made on the frames' queue while a cat is
    /// found, until `stopLive`.
    func startLive(front: Bool, _ made: @escaping @Sendable (LiveFrame) -> Void) {
        let watcher = self.watcher
        frames.async {
            watcher.liveFront = front
            watcher.live = made
        }
    }

    func stopLive() {
        let watcher = self.watcher
        frames.async {
            watcher.live = nil
        }
    }

    /// The camera in use changed while live recognition is on.
    func liveFacing(_ front: Bool) {
        let watcher = self.watcher
        frames.async {
            watcher.liveFront = front
        }
    }

    /// The last live frame has been looked at: the next may be made.
    func liveDone() {
        let watcher = self.watcher
        frames.async {
            watcher.liveBusy = false
        }
    }

    /// Answers with whether the front camera is the one in use now.
    func flip(_ done: @escaping @Sendable (Bool) -> Void) {
        queue.async {
            guard self.configured, let old = self.input else {
                done(false)
                return
            }
            let wasFront = old.device.position == .front
            guard
                let device = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: wasFront ? .back : .front),
                let new = try? AVCaptureDeviceInput(device: device)
            else {
                done(wasFront)
                return
            }
            self.session.beginConfiguration()
            self.session.removeInput(old)
            if self.session.canAddInput(new) {
                self.session.addInput(new)
                self.input = new
            } else if self.session.canAddInput(old) {
                // The other camera was refused: the one there was stays.
                self.session.addInput(old)
            }
            self.session.commitConfiguration()
            done(self.input?.device.position == .front)
        }
    }

    func shoot(flash: Bool, _ done: @escaping @Sendable (Data?) -> Void) {
        queue.async {
            // Asking for a photo with no live connection raises an
            // exception Swift cannot catch, so it is checked first.
            guard
                self.configured, self.session.isRunning,
                let connection = self.photos.connection(with: .video),
                connection.isEnabled, connection.isActive
            else {
                done(nil)
                return
            }
            // The phone is held upright: the JPEG says so, and UIImage
            // reads it.
            if connection.isVideoRotationAngleSupported(90) {
                connection.videoRotationAngle = 90
            }
            let settings = AVCapturePhotoSettings()
            let mode: AVCaptureDevice.FlashMode = flash ? .on : .off
            if self.photos.supportedFlashModes.contains(mode) {
                settings.flashMode = mode
            }
            let id = settings.uniqueID
            let taker = PhotoTaker { [weak self] data in
                self?.forget(id)
                done(data)
            }
            self.lock.lock()
            self.takers[id] = taker
            self.lock.unlock()
            self.photos.capturePhoto(with: settings, delegate: taker)
        }
    }

    private func forget(_ id: Int64) {
        lock.lock()
        takers[id] = nil
        lock.unlock()
    }

    /// Once: the back camera in, photos and frames out. False when any of
    /// them is refused, and the next start tries again.
    private func configure() -> Bool {
        guard
            let device = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .back),
            let back = try? AVCaptureDeviceInput(device: device)
        else {
            return false
        }
        session.beginConfiguration()
        defer { session.commitConfiguration() }
        if session.canSetSessionPreset(.photo) {
            session.sessionPreset = .photo
        }
        if input == nil {
            guard session.canAddInput(back) else {
                return false
            }
            session.addInput(back)
            input = back
        }
        if !session.outputs.contains(photos) {
            guard session.canAddOutput(photos) else {
                return false
            }
            session.addOutput(photos)
        }
        // Without the frames there are still photos: the brackets only
        // stay where they are.
        if !session.outputs.contains(video) && session.canAddOutput(video) {
            video.alwaysDiscardsLateVideoFrames = true
            video.setSampleBufferDelegate(watcher, queue: frames)
            session.addOutput(video)
        }
        return true
    }
}

/// One photo being taken. The last callback always comes, with or without
/// a photo, so it is the one that answers, once.
final class PhotoTaker: NSObject, AVCapturePhotoCaptureDelegate {
    private let done: (Data?) -> Void
    private var data: Data?

    init(_ done: @escaping (Data?) -> Void) {
        self.done = done
        super.init()
    }

    func photoOutput(_ output: AVCapturePhotoOutput, didFinishProcessingPhoto photo: AVCapturePhoto, error: Error?) {
        if error == nil {
            data = photo.fileDataRepresentation()
        }
    }

    func photoOutput(_ output: AVCapturePhotoOutput, didFinishCaptureFor resolvedSettings: AVCaptureResolvedPhotoSettings, error: Error?) {
        done(error == nil ? data : nil)
    }
}

/// A frame live recognition looks at: the cat's square for the model, the
/// whole frame in case the member says which cat it is or it is kept as
/// an automatic photo, both upright, and where the cat was. Held in
/// memory only.
struct LiveFrame: @unchecked Sendable {
    /// The cat's box with a margin, as a square where the frame has room.
    let crop: CGImage
    /// The video's frame as it came, at its full size.
    let whole: CGImage
    /// How sharp the cat's square is (`Sharpness`): a number to compare
    /// with the frames before it, and with nothing else.
    let sharp: Double
    /// The cat's box in metadata-output coordinates, as `CameraModel.catBox`.
    let box: CGRect
    /// The frame's own time, in seconds.
    let at: Double
}

/// Looks for a cat in the camera's frames, on the phone, about six times a
/// second. Its state is only touched on the frames' queue.
final class CatWatcher: NSObject, AVCaptureVideoDataOutputSampleBufferDelegate, @unchecked Sendable {
    /// Called on the frames' queue with a cat's box in metadata-output
    /// coordinates, or nil once none has been seen for a moment. Set
    /// before the session starts.
    var seen: (@Sendable (CGRect?) -> Void)?
    /// While a hold on the shutter records: each kept frame, upright, on
    /// the frames' queue. Set and cleared on that queue only.
    var burst: (@Sendable (CGImage) -> Void)?
    var burstEvery: Double = 1
    var burstFront = false
    private var lastBurst: Double = -1
    /// While live recognition is on: a frame a cat was found in, on the
    /// frames' queue. Set and cleared on that queue only.
    var live: (@Sendable (LiveFrame) -> Void)?
    var liveFront = false
    /// One has been handed on and not looked at yet: none is made
    /// meanwhile. Cleared on the frames' queue (`CameraRig.liveDone`).
    var liveBusy = false
    private var lastLive: Double = -1
    private let context = CIContext()
    private var looked: Double = 0
    private var found: Double = 0
    private var showing = false

    static let every: TimeInterval = 1.0 / 6.0
    static let gone: TimeInterval = 0.8
    static let sure: Float = 0.5
    /// Live recognition looks at a cat at most this often: twice a second.
    /// The cap on what the model costs in battery and heat.
    static let liveEvery: TimeInterval = 0.5
    /// The air around the cat's box in what the model reads, as a part of
    /// the box's longer side, on each side.
    static let liveMargin: CGFloat = 0.15

    func captureOutput(_ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer, from connection: AVCaptureConnection) {
        // The frame's own time: the phone's uptime is an API that Apple
        // wants a reason for.
        let now = CMTimeGetSeconds(CMSampleBufferGetPresentationTimeStamp(sampleBuffer))
        guard now.isFinite else {
            return
        }
        // A hold records: a frame about every second becomes a photo. The
        // server takes photos, not video; frames of one hold are one
        // encounter's photos, the video enrolment of CLAUDE.md.
        if let burst {
            if lastBurst < 0 || now - lastBurst >= burstEvery || now < lastBurst,
               let buffer = CMSampleBufferGetImageBuffer(sampleBuffer),
               let picture = upright(buffer) {
                lastBurst = now
                burst(picture)
            }
        } else {
            lastBurst = -1
        }
        guard now - looked >= CatWatcher.every || now < looked else {
            return
        }
        looked = now
        guard let buffer = CMSampleBufferGetImageBuffer(sampleBuffer) else {
            return
        }
        if let box = CatWatcher.cat(in: buffer) {
            found = now
            showing = true
            seen?(box)
            // Live recognition: only with a cat in the frame, only when
            // the last one has been looked at, and at most twice a second.
            if let live, !liveBusy, lastLive < 0 || now - lastLive >= CatWatcher.liveEvery || now < lastLive,
               let frame = liveFrame(buffer, box: box, at: now) {
                lastLive = now
                liveBusy = true
                live(frame)
            }
        } else if showing && now - found > CatWatcher.gone {
            showing = false
            seen?(nil)
        }
    }

    /// A frame as the phone is held: the camera's frames come on their side,
    /// and the front camera's are mirrored as its preview is.
    private func upright(_ buffer: CVPixelBuffer) -> CGImage? {
        let image = CIImage(cvPixelBuffer: buffer).oriented(burstFront ? .leftMirrored : .right)
        return context.createCGImage(image, from: image.extent)
    }

    /// The cat's square and the whole frame, upright as a recorded frame is.
    /// The square is the box's longer side with a margin, around the box's
    /// middle, cut where the frame ends: the model reads a centre square
    /// (`Pixels`), so the whole cat is in it whichever way it lies.
    private func liveFrame(_ buffer: CVPixelBuffer, box: CGRect, at now: Double) -> LiveFrame? {
        let image = CIImage(cvPixelBuffer: buffer)
        let frame = image.extent
        // The box in the frame's pixels. Core Image counts from the bottom.
        let cat = CGRect(
            x: frame.minX + box.minX * frame.width,
            y: frame.minY + (1 - box.maxY) * frame.height,
            width: box.width * frame.width,
            height: box.height * frame.height
        )
        let side = max(cat.width, cat.height) * (1 + 2 * CatWatcher.liveMargin)
        let square = CGRect(x: cat.midX - side / 2, y: cat.midY - side / 2, width: side, height: side)
            .integral
            .intersection(frame)
        guard !square.isNull, square.width >= 1, square.height >= 1 else {
            return nil
        }
        let cut = image.cropped(to: square).oriented(liveFront ? .leftMirrored : .right)
        let all = image.oriented(liveFront ? .leftMirrored : .right)
        guard
            let crop = context.createCGImage(cut, from: cut.extent),
            let whole = context.createCGImage(all, from: all.extent)
        else {
            return nil
        }
        return LiveFrame(crop: crop, whole: whole, sharp: Sharpness.of(crop), box: box, at: now)
    }

    /// The surest cat in a frame. The frame is read as it comes from the
    /// camera, on its side: a cat is found either way, and the box is then
    /// in the frame's own space, which is the metadata-output space but
    /// for Vision counting from the bottom.
    private static func cat(in buffer: CVPixelBuffer) -> CGRect? {
        let request = VNRecognizeAnimalsRequest()
        let handler = VNImageRequestHandler(cvPixelBuffer: buffer, orientation: .up, options: [:])
        do {
            try handler.perform([request])
        } catch {
            return nil
        }
        var best: CGRect?
        var bestSure: Float = 0
        for animal in request.results ?? [] {
            for label in animal.labels where label.identifier == VNAnimalIdentifier.cat.rawValue {
                if label.confidence >= CatWatcher.sure && label.confidence > bestSure {
                    bestSure = label.confidence
                    best = animal.boundingBox
                }
            }
        }
        guard let box = best else {
            return nil
        }
        return CGRect(x: box.minX, y: 1 - box.maxY, width: box.width, height: box.height)
    }
}

/// The camera's picture, filling its view, and the cat's box turned into
/// the view's points for whatever is drawn over it.
struct CameraPreview: UIViewRepresentable {
    let session: AVCaptureSession
    let catBox: CGRect?
    @Binding var catFrame: CGRect?

    func makeUIView(context: Context) -> CameraPreviewView {
        let view = CameraPreviewView()
        view.previewLayer.session = session
        view.previewLayer.videoGravity = .resizeAspectFill
        view.upright()
        return view
    }

    func updateUIView(_ view: CameraPreviewView, context: Context) {
        // A change of camera makes a new connection, which starts on its
        // side again.
        view.upright()
        var frame: CGRect?
        if let box = catBox, view.bounds.width > 0, view.bounds.height > 0 {
            let converted = view.previewLayer.layerRectConverted(fromMetadataOutputRect: box)
            let whole = converted.origin.x.isFinite && converted.origin.y.isFinite
                && converted.width.isFinite && converted.height.isFinite
            if whole && converted.width > 0 && converted.height > 0 {
                frame = converted
            }
        }
        // Written after this update, and only when it differs: a state
        // changed during an update is refused, and one written every time
        // would never stop.
        let result = frame
        if result != catFrame {
            let binding = $catFrame
            DispatchQueue.main.async {
                if binding.wrappedValue != result {
                    binding.wrappedValue = result
                }
            }
        }
    }
}

/// A view whose layer is the camera's preview, so it is sized with it.
final class CameraPreviewView: UIView {
    override class var layerClass: AnyClass {
        AVCaptureVideoPreviewLayer.self
    }

    var previewLayer: AVCaptureVideoPreviewLayer {
        layer as! AVCaptureVideoPreviewLayer
    }

    /// The phone is held upright and the camera's frames come on their
    /// side.
    func upright() {
        if let connection = previewLayer.connection, connection.isVideoRotationAngleSupported(90) {
            if connection.videoRotationAngle != 90 {
                connection.videoRotationAngle = 90
            }
        }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        upright()
    }
}

/// Four corner brackets around the cat, or around the middle of the
/// screen while none is seen. Their colour says how settled live
/// recognition's guess is, where a number used to (the owner, 2026-12-03):
/// white while looking, orange with a cat in view and no settled guess,
/// green once the guess has held (`LiveWindow.settled`). Green is how
/// well the last looks agree, never the chance that the guess is right:
/// nothing here is compared with a score. Red is a case's alone. They say
/// what a hint would, so they are nothing to tap and nothing to read
/// aloud.
struct CatBrackets: View {
    /// A cat's frame in the camera view's space, or nil.
    let frame: CGRect?
    /// That space's size.
    let size: CGSize
    /// Photos for a case ("A cat needs help"): red, whatever is seen.
    var alarm = false
    /// Live recognition's guess has held: green.
    var settled = false
    /// How much the window's looks agree, 0 to 1 (`LiveWindow.agreement`):
    /// the stroke grows a little with it.
    var agreement: Double = 0
    /// Goes up when the camera took a photo by itself: a brief flash of
    /// the corners.
    var pulse = 0
    @State private var flash = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    static let resting = CGSize(width: 276, height: 306)
    static let margin: CGFloat = 12

    /// The colour for what is seen. A case is red whatever else is true.
    static func colour(alarm: Bool, cat: Bool, settled: Bool) -> Color {
        if alarm {
            return .red
        }
        if !cat {
            return .white
        }
        return settled ? .green : .orange
    }

    /// The stroke: a little wider the more the looks agree, around a cat.
    static func stroke(alarm: Bool, cat: Bool, agreement: Double) -> CGFloat {
        if alarm {
            return 4
        }
        if !cat {
            return 3
        }
        return 3 + CGFloat(min(max(agreement, 0), 1))
    }

    var body: some View {
        let rect = target
        let motion: Animation = reduceMotion ? .easeInOut(duration: 0.2) : .spring(response: 0.35, dampingFraction: 0.8)
        let colour = CatBrackets.colour(alarm: alarm, cat: frame != nil, settled: settled)
        let width = CatBrackets.stroke(alarm: alarm, cat: frame != nil, agreement: agreement)
        BracketShape(rect: rect)
            .stroke(colour, style: StrokeStyle(lineWidth: width, lineCap: .round, lineJoin: .round))
            .overlay {
                BracketShape(rect: rect)
                    .stroke(Color.white, style: StrokeStyle(lineWidth: 7, lineCap: .round, lineJoin: .round))
                    .opacity(flash ? 0.9 : 0)
            }
            .frame(width: size.width, height: size.height)
            .animation(motion, value: rect)
            .animation(.easeInOut(duration: 0.25), value: colour)
            .animation(.easeInOut(duration: 0.25), value: width)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
            .onChange(of: pulse) {
                // On at once, then fading: two changes in one update
                // would show as none.
                flash = true
                Task { @MainActor in
                    try? await Task.sleep(for: .milliseconds(120))
                    withAnimation(.easeOut(duration: 0.45)) {
                        flash = false
                    }
                }
            }
    }

    /// The cat's frame with a little air, kept on the screen; the middle
    /// of the screen when there is no cat or its frame is off it.
    private var target: CGRect {
        let resting = CGRect(
            x: (size.width - CatBrackets.resting.width) / 2,
            y: (size.height - CatBrackets.resting.height) / 2,
            width: CatBrackets.resting.width,
            height: CatBrackets.resting.height
        )
        guard let frame else {
            return resting
        }
        let screen = CGRect(x: 0, y: 0, width: size.width, height: size.height)
        let around = frame.insetBy(dx: -CatBrackets.margin, dy: -CatBrackets.margin).intersection(screen)
        if around.isNull || around.isEmpty {
            return resting
        }
        return around
    }
}

/// The four corners of a rectangle, each an L. The rectangle is what
/// moves, so the corners travel together.
struct BracketShape: Shape {
    var rect: CGRect
    static let arm: CGFloat = 28

    var animatableData: CGRect.AnimatableData {
        get { rect.animatableData }
        set { rect.animatableData = newValue }
    }

    func path(in bounds: CGRect) -> Path {
        // A small rectangle's arms stop short of each other.
        let arm = max(0, min(BracketShape.arm, min(rect.width, rect.height) / 2))
        var path = Path()
        path.move(to: CGPoint(x: rect.minX, y: rect.minY + arm))
        path.addLine(to: CGPoint(x: rect.minX, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.minX + arm, y: rect.minY))
        path.move(to: CGPoint(x: rect.maxX - arm, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.minY + arm))
        path.move(to: CGPoint(x: rect.maxX, y: rect.maxY - arm))
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY))
        path.addLine(to: CGPoint(x: rect.maxX - arm, y: rect.maxY))
        path.move(to: CGPoint(x: rect.minX + arm, y: rect.maxY))
        path.addLine(to: CGPoint(x: rect.minX, y: rect.maxY))
        path.addLine(to: CGPoint(x: rect.minX, y: rect.maxY - arm))
        return path
    }
}
