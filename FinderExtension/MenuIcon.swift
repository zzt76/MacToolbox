import AppKit

/// Icons for the menu, holding only the size it shows.
///
/// The menu is packed up and sent to Finder each time it opens. An app's own
/// icon carries every size up to 1024 pixels, which takes about 50 ms to pack.
enum MenuIcon {
    static let size = NSSize(width: 16, height: 16)

    /// Drawn again for each menu, which takes well under a millisecond, so it
    /// follows an updated app and the Mac's icon style.
    static func app(at url: URL) -> NSImage {
        let full = NSWorkspace.shared.icon(forFile: url.path)
        full.size = size
        let small = NSImage(size: size)
        for scale in [1, 2] {
            guard let bitmap = bitmap(of: full, scale: scale) else { return full }
            small.addRepresentation(bitmap)
        }
        return small
    }

    private static func bitmap(of image: NSImage, scale: Int) -> NSBitmapImageRep? {
        guard let bitmap = NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: Int(size.width) * scale, pixelsHigh: Int(size.height) * scale,
            bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
            colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0) else { return nil }
        // Before drawing, so the icon fills the bitmap at this scale.
        bitmap.size = size
        guard let context = NSGraphicsContext(bitmapImageRep: bitmap) else { return nil }
        NSGraphicsContext.saveGraphicsState()
        defer { NSGraphicsContext.restoreGraphicsState() }
        NSGraphicsContext.current = context
        image.draw(in: NSRect(origin: .zero, size: size))
        return bitmap
    }
}
