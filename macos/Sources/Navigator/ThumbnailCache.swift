import AppKit
import ImageIO
import SwiftUI

/// Thread-safe, memory-bounded downsampling thumbnail cache for macOS.
/// Eliminates synchronous full-resolution `NSImage(contentsOf:)` decoding on the main thread during scrolling.
final class ThumbnailCache: @unchecked Sendable {
    static let shared = ThumbnailCache()

    private let cache: NSCache<NSString, NSImage> = {
        let c = NSCache<NSString, NSImage>()
        c.countLimit = 240
        c.totalCostLimit = 48 * 1024 * 1024 // 48 MB
        return c
    }()

    private let decodeQueue = DispatchQueue(
        label: "com.lele.todo.thumbnail-decode",
        qos: .userInitiated,
        attributes: .concurrent
    )

    func cachedImage(path: String, maxPixelSize: Int) -> NSImage? {
        cache.object(forKey: cacheKey(path: path, maxPixelSize: maxPixelSize))
    }

    func loadThumbnail(path: String, maxPixelSize: Int, completion: @escaping @MainActor @Sendable (NSImage?) -> Void) {
        let key = cacheKey(path: path, maxPixelSize: maxPixelSize)
        if let hit = cache.object(forKey: key) {
            Task { @MainActor in completion(hit) }
            return
        }
        decodeQueue.async { [weak self] in
            guard let self else { return }
            let image = Self.decodeDownsampled(path: path, maxPixelSize: maxPixelSize)
            if let image {
                let cost = maxPixelSize * maxPixelSize * 4
                self.cache.setObject(image, forKey: key, cost: cost)
            }
            Task { @MainActor in
                completion(image)
            }
        }
    }

    private func cacheKey(path: String, maxPixelSize: Int) -> NSString {
        "\(path)#\(maxPixelSize)" as NSString
    }

    private static func decodeDownsampled(path: String, maxPixelSize: Int) -> NSImage? {
        let url = URL(fileURLWithPath: path)
        let sourceOpts: [CFString: Any] = [kCGImageSourceShouldCache: false]
        guard let src = CGImageSourceCreateWithURL(url as CFURL, sourceOpts as CFDictionary) else {
            return nil
        }
        let thumbOpts: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixelSize
        ]
        guard let cgImg = CGImageSourceCreateThumbnailAtIndex(src, 0, thumbOpts as CFDictionary) else {
            return nil
        }
        return NSImage(cgImage: cgImg, size: NSSize(width: cgImg.width, height: cgImg.height))
    }
}

/// Async downsampled thumbnail view with smooth fade-in and placeholder.
struct CachedThumbnailView: View {
    let path: String
    var size: CGFloat = 44
    var cornerRadius: CGFloat = 6

    @State private var image: NSImage?

    private var pixelSize: Int {
        max(Int(size * 2.5), 96)
    }

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                .fill(Color.primary.opacity(0.06))
            if let image {
                Image(nsImage: image)
                    .resizable()
                    .scaledToFill()
                    .transition(.opacity.animation(.easeOut(duration: 0.14)))
            } else {
                Image(systemName: "photo")
                    .font(.system(size: 12))
                    .foregroundStyle(.quaternary)
            }
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.5)
        )
        .onAppear { load() }
        .onChange(of: path) { _, _ in load() }
    }

    private func load() {
        if let hit = ThumbnailCache.shared.cachedImage(path: path, maxPixelSize: pixelSize) {
            image = hit
            return
        }
        image = nil
        let targetPath = path
        ThumbnailCache.shared.loadThumbnail(path: targetPath, maxPixelSize: pixelSize) { loaded in
            if path == targetPath {
                image = loaded
            }
        }
    }
}

/// Subtle tactile feedback wrapper for macOS Force Touch trackpads.
enum MacHaptics {
    static func tap() {
        NSHapticFeedbackManager.defaultPerformer.perform(.generic, performanceTime: .now)
    }

    static func align() {
        NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)
    }

    static func levelChange() {
        NSHapticFeedbackManager.defaultPerformer.perform(.levelChange, performanceTime: .now)
    }
}
