import AppKit
import ImageIO

// 읽어 둔 그림. 파일은 뒤에서 읽고, 다 읽으면 changed 알림을 보낸다. 파일이 바뀌면 다시 읽는다. Windows의 ImageCache와 같다.
// 화면을 그리는 스레드에서만 쓴다. 디스크는 뒤에서만 건드리므로 느린 드라이브의 그림도 글쓰기를 멈추지 않는다.
enum ImageCache {
    // 읽은 그림과 원래 크기(점). 큰 그림은 줄여 읽으므로 image의 크기와 다를 수 있다. 사진의 방향은 이미 세워 두었다.
    final class Picture {
        let image: NSImage
        let width: Int
        let height: Int
        let bytes: Int

        init(_ cgImage: CGImage, width: Int, height: Int) {
            image = NSImage(cgImage: cgImage, size: NSSize(width: width, height: height))
            self.width = width
            self.height = height
            bytes = cgImage.width * cgImage.height * 4
        }
    }

    private final class Entry {
        var picture: Picture?
        var known = false
        var busy = false
        var stamp: Date?
        var length: Int64 = -1
        var checked: TimeInterval = 0
        var used: TimeInterval = 0
    }

    // 이보다 긴 변은 줄여 읽는다. 화면보다 큰 그림을 통째로 들고 있지 않는다.
    static let longestSide = 2400
    static let largestFile: Int64 = 64 * 1024 * 1024
    // 파일이 바뀌었는지 다시 보는 간격(초)과, 읽어 둔 그림이 차지해도 되는 메모리.
    static let recheckAfter: TimeInterval = 2
    static let budget = 256 * 1024 * 1024

    // 그림을 새로 읽었거나, 읽지 못한다는 것을 알았다.
    static let changed = Notification.Name("MdPadImageCacheChanged")

    private static var entries: [String: Entry] = [:]
    private static let queue = DispatchQueue(label: "MdPad.ImageCache", qos: .userInitiated, attributes: .concurrent)

    // 읽어 둔 그림. 아직 읽는 중이거나 읽지 못하는 파일이면 nil이다.
    static func get(_ path: String) -> Picture? { look(path).picture }

    // 아직 한 번도 다 읽지 못했는가. false인데 get이 nil이면 그릴 수 없는 파일이다.
    static func isLoading(_ path: String) -> Bool { !look(path).known }

    private static func look(_ path: String) -> Entry {
        let entry = entries[path] ?? Entry()
        entries[path] = entry
        let now = ProcessInfo.processInfo.systemUptime
        entry.used = now
        if !entry.busy && (!entry.known || now - entry.checked > recheckAfter) { refresh(path, entry) }
        return entry
    }

    private static func refresh(_ path: String, _ entry: Entry) {
        entry.busy = true
        let (known, stamp, length) = (entry.known, entry.stamp, entry.length)
        queue.async {
            var picture: Picture?
            var same = false
            var newStamp: Date?
            var newLength: Int64 = -1
            if let attributes = try? FileManager.default.attributesOfItem(atPath: path), attributes[.type] as? FileAttributeType == .typeRegular {
                newStamp = attributes[.modificationDate] as? Date
                newLength = (attributes[.size] as? NSNumber)?.int64Value ?? -1
                same = known && newStamp == stamp && newLength == length
                if !same && newLength <= largestFile { picture = decode(path) }
            } else {
                same = known && length < 0
            }

            DispatchQueue.main.async {
                entry.busy = false
                entry.checked = ProcessInfo.processInfo.systemUptime
                if same { return }

                let changed = !entry.known || entry.picture != nil || picture != nil
                (entry.known, entry.stamp, entry.length, entry.picture) = (true, newStamp, newLength, picture)
                trim()
                if changed { NotificationCenter.default.post(name: ImageCache.changed, object: nil) }
            }
        }
    }

    // 먼저 크기와 방향만 읽고, 큰 그림은 줄여서 읽는다. 휴대폰 사진은 적힌 방향대로 세운다. 그림 형식이 읽지 못하는 파일이면 nil이다.
    static func decode(_ path: String) -> Picture? {
        guard
            let source = CGImageSourceCreateWithURL(URL(fileURLWithPath: path) as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary),
            CGImageSourceGetCount(source) > 0,
            let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
            let width = properties[kCGImagePropertyPixelWidth] as? Int, let height = properties[kCGImagePropertyPixelHeight] as? Int,
            width > 0, height > 0
        else { return nil }

        // 5~8은 눕혀 저장한 사진이다. 세우면 가로와 세로가 바뀐다.
        let orientation = properties[kCGImagePropertyOrientation] as? Int ?? 1
        let turned = (5...8).contains(orientation)
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: min(max(width, height), longestSide),
            kCGImageSourceShouldCacheImmediately: true,
        ]
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return nil }
        return Picture(image, width: turned ? height : width, height: turned ? width : height)
    }

    // 오래 쓰지 않은 그림부터 버린다. 다시 보이면 다시 읽는다.
    private static func trim() {
        var total = entries.values.reduce(0) { $0 + ($1.picture?.bytes ?? 0) }
        for (path, entry) in entries.sorted(by: { $0.value.used < $1.value.used }) {
            if total <= budget && entries.count <= 500 { return }
            if entry.busy { continue }
            total -= entry.picture?.bytes ?? 0
            entries[path] = nil
        }
    }
}
