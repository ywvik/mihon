import CoreGraphics
import Foundation

enum PagePart: Hashable {
    case whole, left, right, clockwise, counterclockwise

    static func parts(size: CGSize, options: PageOptions, reversed: Bool) -> [PagePart] {
        guard size.width > size.height else { return [.whole] }
        switch options.wide {
        case .whole: return [.whole]
        case .split: return reversed != options.invertSplit ? [.right, .left] : [.left, .right]
        case .rotate: return [options.flipRotation ? .counterclockwise : .clockwise]
        }
    }

    func size(_ original: CGSize) -> CGSize {
        switch self {
        case .whole: original
        case .left, .right: CGSize(width: original.width / 2, height: original.height)
        case .clockwise, .counterclockwise: CGSize(width: original.height, height: original.width)
        }
    }

    func render(_ image: CGImage) -> CGImage? {
        switch self {
        case .whole: return image
        case .left, .right:
            let mid = image.width / 2
            let start = self == .left ? 0 : mid
            let width = self == .left ? mid : image.width - mid
            return image.cropping(to: CGRect(x: start, y: 0, width: width, height: image.height))
        case .clockwise, .counterclockwise:
            guard let context = CGContext(data: nil, width: image.height, height: image.width,
                                          bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
            context.translateBy(x: CGFloat(image.height) / 2, y: CGFloat(image.width) / 2)
            context.rotate(by: self == .clockwise ? -.pi / 2 : .pi / 2)
            let size = CGSize(width: image.width, height: image.height)
            context.draw(image, in: CGRect(x: -size.width / 2, y: -size.height / 2, width: size.width, height: size.height))
            return context.makeImage()
        }
    }
}

extension CGImage {
    func trimmingBorders() -> CGImage {
        let scale = min(1, 640 / CGFloat(max(width, height)))
        let w = Int(CGFloat(width) * scale)
        let h = Int(CGFloat(height) * scale)
        guard w >= 16, h >= 16,
              let sample = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w,
                                     space: CGColorSpaceCreateDeviceGray(), bitmapInfo: 0),
              let data = sample.data?.assumingMemoryBound(to: UInt8.self) else { return self }
        sample.draw(self, in: CGRect(x: 0, y: 0, width: w, height: h))
        let corners = [data[0], data[w - 1], data[w * (h - 1)], data[w * h - 1]]
        let white = corners.allSatisfy { $0 > 235 }
        guard white || corners.allSatisfy({ $0 < 20 }) else { return self }
        var left = w, right = 0, top = h, bottom = 0
        for y in 0..<h {
            for x in 0..<w {
                let value = data[y * w + x]
                if white ? value < 232 : value > 23 {
                    left = min(left, x)
                    right = max(right, x)
                    top = min(top, y)
                    bottom = max(bottom, y)
                }
            }
        }
        guard right - left > w / 2, bottom - top > h / 2 else { return self }
        let factorX = CGFloat(width) / CGFloat(w)
        let factorY = CGFloat(height) / CGFloat(h)
        let area = CGRect(x: CGFloat(left) * factorX, y: CGFloat(top) * factorY,
                          width: CGFloat(right - left + 1) * factorX, height: CGFloat(bottom - top + 1) * factorY)
        return cropping(to: area.integral) ?? self
    }
}

extension PageCache {
    func render(_ page: Page, limit: Int, part: PagePart, crop: Bool) -> CGImage? {
        guard !page.isMissing else { return nil }
        if let existing = exactCached(for: page, limit: limit, part: part, crop: crop) { return existing }
        guard let original = image(for: page, limit: limit), let parted = part.render(original) else { return nil }
        let finalImage = crop ? parted.trimmingBorders() : parted
        if part != .whole || crop {
            store(finalImage, for: page, limit: limit, part: part, crop: crop)
        }
        return finalImage
    }
}
