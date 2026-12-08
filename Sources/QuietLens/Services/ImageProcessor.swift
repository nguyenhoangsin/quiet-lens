import CoreGraphics
import ImageIO
import UniformTypeIdentifiers
import Foundation

struct PreparedImage {
    let data: Data
    let mimeType: String
    let fingerprint: ImageFingerprint
}

struct ImageProcessor {
    private let maximumLongEdge = 1800
    private let maximumEncodedBytes = 100 * 1024
    private let jpegQuality: CGFloat = 0.62

    func fingerprint(_ image: CGImage) throws -> ImageFingerprint {
        let width = 128, height = 96
        var pixels = [UInt8](repeating: 0, count: width * height)
        let rendered = pixels.withUnsafeMutableBytes { bytes -> Bool in
            guard let context = CGContext(data: bytes.baseAddress, width: width, height: height,
                                          bitsPerComponent: 8, bytesPerRow: width,
                                          space: CGColorSpaceCreateDeviceGray(), bitmapInfo: 0)
            else { return false }
            context.interpolationQuality = .medium
            context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
            return true
        }
        guard rendered else { throw LensError.imageProcessing }
        return ImageFingerprint(pixels: pixels)
    }

    func prepare(_ image: CGImage) throws -> PreparedImage {
        let fingerprint = try fingerprint(image)
        var longEdge = min(maximumLongEdge, max(image.width, image.height))
        while true {
            let resized = try resized(image, longEdge: longEdge)
            let data = try jpegData(from: resized, quality: jpegQuality)
            if data.count <= maximumEncodedBytes {
                return PreparedImage(data: data, mimeType: UTType.jpeg.preferredMIMEType ?? "image/jpeg",
                                     fingerprint: fingerprint)
            }
            let smallerLongEdge = max(1, Int((Double(longEdge) * 0.82).rounded(.down)))
            guard smallerLongEdge < longEdge else { throw LensError.imageProcessing }
            longEdge = smallerLongEdge
        }
    }

    private func resized(_ image: CGImage, longEdge: Int) throws -> CGImage {
        let currentLongEdge = max(image.width, image.height)
        guard currentLongEdge > longEdge else { return image }
        let scale = CGFloat(longEdge) / CGFloat(currentLongEdge)
        let width = max(1, Int((CGFloat(image.width) * scale).rounded()))
        let height = max(1, Int((CGFloat(image.height) * scale).rounded()))
        guard let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
                                      bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else {
            throw LensError.imageProcessing
        }
        context.interpolationQuality = .high
        context.setFillColor(CGColor(gray: 1, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        guard let result = context.makeImage() else { throw LensError.imageProcessing }
        return result
    }

    private func jpegData(from image: CGImage, quality: CGFloat) throws -> Data {
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(data, UTType.jpeg.identifier as CFString, 1, nil)
        else { throw LensError.imageProcessing }
        let options = [kCGImageDestinationLossyCompressionQuality: quality] as CFDictionary
        CGImageDestinationAddImage(destination, image, options)
        guard CGImageDestinationFinalize(destination) else { throw LensError.imageProcessing }
        return data as Data
    }
}
