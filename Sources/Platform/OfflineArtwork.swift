import ImageIO
import SwiftUI

/// A file-only artwork surface. Remote URLs are rejected, so offline browsing cannot
/// trigger AsyncImage/provider requests when an image is absent.
struct OfflineArtwork: View {
    let url: URL?
    let systemImage: String
    @State private var image: Image?

    var body: some View {
        Rectangle().fill(.quaternary)
            .overlay {
                GeometryReader { geometry in
                    if let image {
                        image.resizable().scaledToFill()
                            .frame(width: geometry.size.width, height: geometry.size.height)
                            .clipped()
                    } else {
                        Image(systemName: systemImage).foregroundStyle(.secondary)
                            .frame(width: geometry.size.width, height: geometry.size.height)
                    }
                }
            }
            .clipped()
            .accessibilityHidden(true)
            .task(id: url) {
                image = nil
                guard let url, url.isFileURL, let data = try? Data(contentsOf: url) else { return }
                image = LocalArtworkImage.decode(data)
            }
    }
}

/// Decode still artwork with its source orientation and bounded pixel dimensions.
enum LocalArtworkImage {
    static func decode(_ data: Data) -> Image? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                  kCGImageSourceCreateThumbnailFromImageAlways: true,
                  kCGImageSourceCreateThumbnailWithTransform: true,
                  kCGImageSourceThumbnailMaxPixelSize: 512,
              ] as CFDictionary)
        else { return nil }
        return Image(decorative: image, scale: 1)
    }
}
