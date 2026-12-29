import CoreGraphics
import Foundation

/// Recent window pictures, shared by Dock Previews and the window switcher.
/// A panel shows the last picture of a window at once, then swaps in a new
/// one when it arrives, so it never opens on a row of empty tiles.
@MainActor
final class WindowPictures {
    static let shared = WindowPictures()

    /// About 500 KB each, so at most about 50 MB.
    static let limit = 100

    private var images: [CGWindowID: CGImage] = [:]
    private var used: [CGWindowID: UInt64] = [:]
    private var clock: UInt64 = 0

    /// The pictures already taken of these windows.
    func cached(_ ids: Set<CGWindowID>) -> [CGWindowID: CGImage] {
        var found: [CGWindowID: CGImage] = [:]
        for id in ids {
            guard let image = images[id] else { continue }
            found[id] = image
            touch(id)
        }
        return found
    }

    /// Takes new pictures of the windows, and keeps them for next time.
    func fresh(_ ids: Set<CGWindowID>, tile: CGSize) async -> [CGWindowID: CGImage] {
        let taken = await WindowFinder.thumbnails(for: ids, tile: tile)
        for (id, image) in taken {
            images[id] = image
            touch(id)
        }
        for id in WindowPicturesLogic.evict(used: used, limit: Self.limit) {
            images[id] = nil
            used[id] = nil
        }
        return taken
    }

    private func touch(_ id: CGWindowID) {
        clock += 1
        used[id] = clock
    }
}

enum WindowPicturesLogic {
    /// The least recently used pictures past the limit.
    static func evict(used: [CGWindowID: UInt64], limit: Int) -> [CGWindowID] {
        guard used.count > limit else { return [] }
        return used.sorted { $0.value < $1.value }.prefix(used.count - limit).map(\.key)
    }
}
