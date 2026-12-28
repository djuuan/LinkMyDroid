import AppKit
import Foundation

@MainActor
@Observable
public final class PhotoManager {
    public var photos: [PhotoItem] = []
    public var thumbnails: [String: NSImage] = [:]
    public var selectedPhoto: PhotoItem?
    public var fullImages: [String: Data] = [:]
    public var isLoadingList: Bool = false
    public var loadingFullId: String?

    private var requestedThumbs = Set<String>()

    public var onRequestList: ((Int) -> Void)?
    public var onRequestThumb: ((String, Int) -> Void)?
    public var onRequestFull: ((String) -> Void)?

    public init() {}

    /// Newest day first; photos keep the phone's order inside each day.
    public nonisolated static func groupByDay(_ photos: [PhotoItem], calendar: Calendar = .current) -> [(day: Date, photos: [PhotoItem])] {
        Dictionary(grouping: photos) { photo in
            calendar.startOfDay(for: Date(timeIntervalSince1970: Double(photo.ts) / 1000.0))
        }
        .sorted { $0.key > $1.key }
        .map { (day: $0.key, photos: $0.value) }
    }

    public func refreshList() {
        isLoadingList = true
        onRequestList?(200)
    }

    public func requestThumbnailIfNeeded(for id: String) {
        guard thumbnails[id] == nil, !requestedThumbs.contains(id) else { return }
        requestedThumbs.insert(id)
        onRequestThumb?(id, 320)
    }

    public func openPhoto(_ item: PhotoItem) {
        selectedPhoto = item
        if fullImages[item.id] == nil {
            loadingFullId = item.id
            onRequestFull?(item.id)
        }
    }

    /// The photo `offset` places after `item` in the grid, or nil past either end.
    public func photo(_ offset: Int, from item: PhotoItem) -> PhotoItem? {
        guard let index = photos.firstIndex(where: { $0.id == item.id }),
              photos.indices.contains(index + offset) else { return nil }
        return photos[index + offset]
    }

    public func handleList(_ res: PhotosListResPayload) {
        isLoadingList = false
        photos = res.photos
    }

    public func handleThumb(meta: PhotoThumbMeta, data: Data) {
        if meta.ok, let img = NSImage(data: data) {
            thumbnails[meta.id] = img
        }
    }

    public func handleFull(meta: PhotoFullMeta, data: Data) {
        if loadingFullId == meta.id { loadingFullId = nil }
        if meta.ok {
            fullImages[meta.id] = data
        }
    }

    public func handleFullFileDownloaded(photoId: String, fileURL: URL) {
        if loadingFullId == photoId { loadingFullId = nil }
        if let data = try? Data(contentsOf: fileURL) {
            fullImages[photoId] = data
        }
    }

    public func saveSelectedToDownloads() -> URL? {
        guard let item = selectedPhoto, let data = fullImages[item.id] else { return nil }
        let downloads = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first!
            .appendingPathComponent("LinkMyDroid/Photos", isDirectory: true)
        try? FileManager.default.createDirectory(at: downloads, withIntermediateDirectories: true)
        let clean = LMDCodec.sanitizeRelativePath(item.name)
        let dest = downloads.appendingPathComponent(clean)
        try? data.write(to: dest, options: .atomic)
        return dest
    }
}
