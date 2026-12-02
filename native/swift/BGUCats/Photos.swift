import CryptoKit
import ImageIO
import SwiftUI
import UIKit
import UniformTypeIdentifiers

/// Where a picture comes from.
protocol Photos {
    func image(_ url: URL) async -> UIImage?
    /// The picture made for a place `size` pixels large that it fills
    /// (`scaledToFill`): never larger than it is drawn, nor than it is.
    func image(_ url: URL, filling size: CGSize) async -> UIImage?
    /// The picture for that place if it is in memory already, so a page
    /// scrolled back to draws it at once, with no spinner.
    func kept(_ url: URL, filling size: CGSize) -> UIImage?
    /// Fetches these to the phone ahead of being drawn: the next posts.
    func prefetch(_ urls: [URL])
    /// The file itself, kept nowhere: what the model reads a labeled photo
    /// from (`Recognizer`), hundreds of them, which a cache of pictures
    /// would hold in memory all at once.
    func data(_ url: URL) async -> Data?
}

extension Photos {
    func image(_ url: URL, filling size: CGSize) async -> UIImage? {
        await image(url)
    }

    func kept(_ url: URL, filling size: CGSize) -> UIImage? {
        nil
    }

    func prefetch(_ urls: [URL]) {}
}

/// The network, with what was read kept on the phone. A photo's address
/// is signed anew in every answer (a presigned S3 URL); the photo behind
/// it is the same, so it is kept under the address without its signature
/// (its host and path), as the web app keeps it (CLAUDE.md, "Caching
/// lives in web/lib/"): a key with the query would never be found again.
/// The file is kept in the Caches folder (`PhotoFiles`), so a launch reads
/// from the phone what an earlier one downloaded; one download at a time
/// per photo (`PhotoLoads`); and the picture is decoded away from the
/// screen's thread, made only as large as it is drawn (ImageIO's
/// thumbnail), and kept in memory at that size (`NSCache`, which empties
/// itself when the phone needs the memory).
final class NetPhotos: Photos {
    private let drawn = NSCache<NSString, UIImage>()
    private let files: PhotoFiles
    private let loads: PhotoLoads

    init(files: PhotoFiles = PhotoFiles()) {
        self.files = files
        loads = PhotoLoads(files: files)
        // Bytes of decoded pictures: about a dozen of the feed's at full
        // width on a 3x screen, or the whole gallery's tiles.
        drawn.totalCostLimit = 128 * 1024 * 1024
    }

    func image(_ url: URL) async -> UIImage? {
        await image(url, filling: .zero)
    }

    func image(_ url: URL, filling size: CGSize) async -> UIImage? {
        let key = NetPhotos.key(url, size)
        if let hit = drawn.object(forKey: key) {
            return hit
        }
        let name = PhotoFiles.name(url)
        guard let data = await loads.data(name, from: url) else { return nil }
        let made = await Task.detached(priority: .userInitiated) {
            NetPhotos.picture(data, filling: size)
        }.value
        guard let made else {
            // Not a picture: never kept, so the next look downloads it again.
            files.remove(name)
            return nil
        }
        drawn.setObject(made, forKey: key, cost: NetPhotos.cost(made))
        return made
    }

    func kept(_ url: URL, filling size: CGSize) -> UIImage? {
        drawn.object(forKey: NetPhotos.key(url, size))
    }

    func prefetch(_ urls: [URL]) {
        let loads = self.loads
        let files = self.files
        for url in urls {
            let name = PhotoFiles.name(url)
            Task.detached(priority: .utility) {
                // On the phone already: nothing to fetch.
                guard !files.has(name) else { return }
                _ = await loads.data(name, from: url)
            }
        }
    }

    func data(_ url: URL) async -> Data? {
        var request = URLRequest(url: url)
        request.timeoutInterval = 30
        guard let (data, response) = try? await URLSession.shared.data(for: request) else { return nil }
        return (response as? HTTPURLResponse)?.statusCode == 200 ? data : nil
    }

    /// A picture's place in memory: the address without its signature,
    /// and the size it was made for (zero: whole).
    static func key(_ url: URL, _ size: CGSize) -> NSString {
        "\(url.host ?? "")\(url.path) \(Int(size.width))x\(Int(size.height))" as NSString
    }

    /// The picture in `data`, decoded now (not when it is first drawn, on
    /// the screen's thread), made just large enough to fill `size`
    /// pixels; whole when the size is zero.
    static func picture(_ data: Data, filling size: CGSize) -> UIImage? {
        guard let source = CGImageSourceCreateWithData(data as CFData, [kCGImageSourceShouldCache: false] as CFDictionary) else {
            return nil
        }
        var options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
        ]
        if let longest = longestSide(source, filling: size) {
            options[kCGImageSourceThumbnailMaxPixelSize] = longest
        }
        guard let made = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return nil }
        return UIImage(cgImage: made)
    }

    /// The longest side a picture needs to fill `size` pixels, never more
    /// than it has; nil for the whole picture.
    static func longestSide(_ source: CGImageSource, filling size: CGSize) -> Int? {
        guard size.width > 0, size.height > 0,
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              var width = (properties[kCGImagePropertyPixelWidth] as? NSNumber)?.doubleValue,
              var height = (properties[kCGImagePropertyPixelHeight] as? NSNumber)?.doubleValue,
              width > 0, height > 0
        else {
            return nil
        }
        // Turned a quarter by its orientation, its sides swap.
        if let turned = (properties[kCGImagePropertyOrientation] as? NSNumber)?.intValue, turned >= 5 {
            swap(&width, &height)
        }
        let scale = min(1, max(Double(size.width) / width, Double(size.height) / height))
        return max(Int((max(width, height) * scale).rounded(.up)), 1)
    }

    private static func cost(_ image: UIImage) -> Int {
        guard let made = image.cgImage else { return 1 }
        return made.bytesPerRow * made.height
    }
}

/// One download at a time per photo: two cards of one photo, or a card
/// and the read ahead of it, wait for the same one. The file is read from
/// the phone first; what the network sends is kept there.
actor PhotoLoads {
    private let files: PhotoFiles
    private var running: [String: Task<Data?, Never>] = [:]
    /// A session of its own with no URL cache: a cache keyed by the signed
    /// address would never be hit, and `PhotoFiles` keeps the bytes.
    private static let session: URLSession = {
        let settings = URLSessionConfiguration.default
        settings.urlCache = nil
        settings.requestCachePolicy = .reloadIgnoringLocalCacheData
        settings.timeoutIntervalForRequest = 30
        return URLSession(configuration: settings)
    }()

    init(files: PhotoFiles) {
        self.files = files
    }

    func data(_ name: String, from url: URL) async -> Data? {
        if let waiting = running[name] {
            return await waiting.value
        }
        let files = self.files
        let task = Task.detached(priority: .userInitiated) { () -> Data? in
            if let kept = files.read(name) {
                return kept
            }
            var request = URLRequest(url: url)
            request.timeoutInterval = 30
            guard let (data, response) = try? await PhotoLoads.session.data(for: request),
                  (response as? HTTPURLResponse)?.statusCode == 200,
                  !data.isEmpty
            else {
                return nil
            }
            files.write(data, name)
            return data
        }
        running[name] = task
        let data = await task.value
        running[name] = nil
        return data
    }
}

/// The photos' files, kept in the app's Caches folder (`photos/`), each
/// under a hash of its address without the signature, so no id or path is
/// a file's name. iOS may empty the folder when the phone needs the room;
/// past `limit` the files used least lately go first, by the app's own
/// count in `index.json`, never the file system's dates or sizes (the
/// privacy manifest gives Apple no reason for those). One queue does
/// everything, so the count and the files agree.
final class PhotoFiles: @unchecked Sendable {
    /// At most this many bytes on the phone; past it, the least used go
    /// until three quarters are left.
    static let limit = 200 * 1024 * 1024

    private let folder: URL?
    private let queue = DispatchQueue(label: "org.arip.bgucats.photo-files")
    /// The files, least recently used first, and their sizes.
    private var order: [String] = []
    private var sizes: [String: Int] = [:]
    private var total = 0
    private var opened = false
    private var saving = false

    private struct Entry: Codable {
        let name: String
        let bytes: Int
    }

    init(folder: URL? = PhotoFiles.home) {
        self.folder = folder
    }

    static var home: URL? {
        FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first?
            .appendingPathComponent("photos", isDirectory: true)
    }

    /// A file's name: the SHA-256 of the address's host and path.
    static func name(_ url: URL) -> String {
        SHA256.hash(data: Data("\(url.host ?? "")\(url.path)".utf8)).map { String(format: "%02x", $0) }.joined()
    }

    func has(_ name: String) -> Bool {
        queue.sync { () -> Bool in
            prepare()
            return sizes[name] != nil
        }
    }

    func read(_ name: String) -> Data? {
        queue.sync { () -> Data? in
            prepare()
            guard let folder, sizes[name] != nil else { return nil }
            guard let data = try? Data(contentsOf: folder.appendingPathComponent(name)) else {
                forget(name)
                return nil
            }
            order.removeAll { $0 == name }
            order.append(name)
            later()
            return data
        }
    }

    func write(_ data: Data, _ name: String) {
        queue.sync { () -> Void in
            prepare()
            guard let folder else { return }
            guard (try? data.write(to: folder.appendingPathComponent(name), options: .atomic)) != nil else { return }
            forget(name)
            order.append(name)
            sizes[name] = data.count
            total += data.count
            if total > PhotoFiles.limit {
                while total > PhotoFiles.limit / 4 * 3, !order.isEmpty {
                    let oldest = order[0]
                    forget(oldest)
                    try? FileManager.default.removeItem(at: folder.appendingPathComponent(oldest))
                }
            }
            later()
        }
    }

    func remove(_ name: String) {
        queue.sync { () -> Void in
            prepare()
            guard let folder else { return }
            forget(name)
            try? FileManager.default.removeItem(at: folder.appendingPathComponent(name))
            later()
        }
    }

    // On the queue only.

    private func forget(_ name: String) {
        guard let bytes = sizes.removeValue(forKey: name) else { return }
        total -= bytes
        order.removeAll { $0 == name }
    }

    /// The first time: the folder, and the count kept with it. A file the
    /// count does not know (written as the app was closed) is removed, and
    /// a count whose file is gone is forgotten.
    private func prepare() {
        guard !opened, let folder else { return }
        opened = true
        let manager = FileManager.default
        try? manager.createDirectory(at: folder, withIntermediateDirectories: true)
        let index = folder.appendingPathComponent("index.json")
        let entries = (try? Data(contentsOf: index)).flatMap { try? JSONDecoder().decode([Entry].self, from: $0) } ?? []
        let present = Set((try? manager.contentsOfDirectory(atPath: folder.path)) ?? [])
        for entry in entries where present.contains(entry.name) && sizes[entry.name] == nil && entry.bytes > 0 {
            order.append(entry.name)
            sizes[entry.name] = entry.bytes
            total += entry.bytes
        }
        for stray in present where stray != "index.json" && sizes[stray] == nil {
            try? manager.removeItem(at: folder.appendingPathComponent(stray))
        }
    }

    /// The count written a moment later, once for many changes.
    private func later() {
        guard !saving else { return }
        saving = true
        queue.asyncAfter(deadline: .now() + 2) { [self] in
            saving = false
            save()
        }
    }

    private func save() {
        guard let folder else { return }
        let entries = order.compactMap { name in sizes[name].map { Entry(name: name, bytes: $0) } }
        if let data = try? JSONEncoder().encode(entries) {
            try? data.write(to: folder.appendingPathComponent("index.json"), options: .atomic)
        }
    }
}

/// For UI tests: a picture drawn from the address's last word, the same
/// one every time, neither light nor dark. No network.
final class DrawnPhotos: Photos {
    func image(_ url: URL) async -> UIImage? {
        DrawnPhotos.draw(url.lastPathComponent)
    }

    func data(_ url: URL) async -> Data? {
        DrawnPhotos.draw(url.lastPathComponent).jpegData(compressionQuality: 0.9)
    }

    /// The picture for a word. The Scan screen's stand-in camera and
    /// gallery hand these out too.
    static func draw(_ word: String) -> UIImage {
        let seed = word.unicodeScalars.reduce(0) { $0 + Int($1.value) * 5 }
        let hue = CGFloat(seed % 12) / 12
        let size = CGSize(width: 400, height: 400)
        return UIGraphicsImageRenderer(size: size).image { context in
            UIColor(hue: hue, saturation: 0.45, brightness: 0.55, alpha: 1).setFill()
            context.fill(CGRect(origin: .zero, size: size))
            UIColor(hue: hue, saturation: 0.5, brightness: 0.42, alpha: 1).setFill()
            context.cgContext.fillEllipse(in: CGRect(x: 110, y: 130, width: 180, height: 160))
        }
    }

    /// A file as a camera writes it, for the profile photo under UI tests
    /// (the simulator has no picker to drive): a drawn picture, wider than
    /// it is tall and larger than a profile photo, in a JPEG that carries
    /// made-up EXIF, TIFF and GPS (a camera, a time, a place on campus),
    /// so that the walk shows what is sent has none of it.
    static func cameraFile(_ word: String) -> Data? {
        let seed = word.unicodeScalars.reduce(0) { $0 + Int($1.value) * 7 }
        let hue = CGFloat(seed % 12) / 12
        let size = CGSize(width: 1200, height: 900)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        let image = UIGraphicsImageRenderer(size: size, format: format).image { context in
            UIColor(hue: hue, saturation: 0.4, brightness: 0.6, alpha: 1).setFill()
            context.fill(CGRect(origin: .zero, size: size))
            UIColor(hue: hue, saturation: 0.55, brightness: 0.4, alpha: 1).setFill()
            context.cgContext.fillEllipse(in: CGRect(x: 380, y: 230, width: 440, height: 440))
        }
        guard let picture = image.cgImage else { return nil }
        let out = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(out, UTType.jpeg.identifier as CFString, 1, nil) else {
            return nil
        }
        let madeUp: [CFString: Any] = [
            kCGImageDestinationLossyCompressionQuality: 0.9,
            kCGImagePropertyTIFFDictionary: [
                kCGImagePropertyTIFFMake: "Made-up camera",
                kCGImagePropertyTIFFModel: "Stand-in 1",
            ] as [CFString: Any],
            kCGImagePropertyExifDictionary: [
                kCGImagePropertyExifDateTimeOriginal: "2026:11:28 09:30:00",
                kCGImagePropertyExifLensModel: "Made-up lens",
            ] as [CFString: Any],
            kCGImagePropertyGPSDictionary: [
                kCGImagePropertyGPSLatitude: 31.2622,
                kCGImagePropertyGPSLatitudeRef: "N",
                kCGImagePropertyGPSLongitude: 34.8013,
                kCGImagePropertyGPSLongitudeRef: "E",
            ] as [CFString: Any],
        ]
        CGImageDestinationAddImage(destination, picture, madeUp as CFDictionary)
        guard CGImageDestinationFinalize(destination) else { return nil }
        return out as Data
    }
}

/// One picture, filling whatever space it is given. It is made only as
/// large as it is drawn (`Photos.image(_:filling:)`), and drawn at once
/// when it is in memory already. While it loads, `preview` (the same
/// photo's small thumbnail, often read already) if there is one, else a
/// spinner; if it cannot be read, a sign that says so.
struct PhotoView: View {
    let url: URL?
    let photos: Photos
    /// A smaller picture of the same photo, shown until `url` comes.
    var preview: URL? = nil
    @State private var image: UIImage?
    @State private var failed = false
    @Environment(\.displayScale) private var displayScale

    /// What is loaded: a photo, for a place of so many pixels.
    private struct Wanted: Equatable {
        let url: URL?
        let preview: URL?
        let size: CGSize
    }

    var body: some View {
        Color(.secondarySystemFill)
            .overlay {
                GeometryReader { space in
                    let size = pixels(space.size)
                    drawn(size)
                        .frame(width: space.size.width, height: space.size.height)
                        .task(id: Wanted(url: url, preview: preview, size: size)) {
                            await load(size)
                        }
                }
            }
            .clipped()
    }

    /// The picture as it stands: the right one if it is in memory, the one
    /// loaded, or the preview from memory.
    @ViewBuilder private func drawn(_ size: CGSize) -> some View {
        if let shown = url.flatMap({ photos.kept($0, filling: size) }) ?? image ?? preview.flatMap({ photos.kept($0, filling: size) }) {
            Image(uiImage: shown)
                .resizable()
                .scaledToFill()
        } else if failed {
            Image(systemName: "photo")
                .foregroundStyle(.secondary)
        } else {
            ProgressView()
        }
    }

    /// A place's size in pixels, rounded up to 32, so a point more or less
    /// in a layout reads the same picture.
    private func pixels(_ points: CGSize) -> CGSize {
        func side(_ length: CGFloat) -> CGFloat {
            let wanted = length * displayScale
            guard wanted.isFinite, wanted > 0 else { return 0 }
            return (min(wanted, 4096) / 32).rounded(.up) * 32
        }
        return CGSize(width: side(points.width), height: side(points.height))
    }

    /// The picture, and its preview beside it: whichever comes first is
    /// drawn, and the right one over the preview when it comes.
    private func load(_ size: CGSize) async {
        guard let url else {
            failed = true
            return
        }
        // No room yet: the size comes with the layout.
        guard size.width > 0, size.height > 0 else { return }
        if let hit = photos.kept(url, filling: size) {
            image = hit
            failed = false
            return
        }
        let photos = self.photos
        let small = preview == url ? nil : preview
        await withTaskGroup(of: (Bool, UIImage?).self, returning: Void.self) { group in
            group.addTask {
                let picture = await photos.image(url, filling: size)
                return (true, picture)
            }
            if let small {
                group.addTask {
                    let picture = await photos.image(small, filling: size)
                    return (false, picture)
                }
            }
            while let done = await group.next() {
                if Task.isCancelled {
                    group.cancelAll()
                    return
                }
                let whole = done.0
                let picture = done.1
                if whole {
                    if let picture {
                        image = picture
                        failed = false
                    } else if image == nil {
                        failed = true
                    }
                    group.cancelAll()
                    return
                }
                if let picture, image == nil {
                    image = picture
                }
            }
        }
    }
}

/// A person's round picture, or the first letter of their name.
struct AvatarView: View {
    let person: Person
    let photos: Photos
    var size: CGFloat = 36

    var body: some View {
        Group {
            if let url = person.avatar {
                PhotoView(url: url, photos: photos)
            } else {
                Color(.tertiarySystemFill)
                    .overlay {
                        Text(String(person.displayName.prefix(1)).uppercased())
                            .font(.system(size: size * 0.45, weight: .semibold))
                            .foregroundStyle(.secondary)
                    }
            }
        }
        .frame(width: size, height: size)
        .clipShape(Circle())
        .accessibilityHidden(true)
    }
}
