import Foundation
import UIKit
import MapKit
import CoreImage

/// Rudy's OpenStreetMap raster tiles (https://rudy.chat/tiles, 256 px, zoom 0-19), drawn in place of Apple's map in
/// the location picker, the location viewer and live locations, as the Android app does. rudy.chat is served from
/// inside Iran, where Apple's map servers are not dependably reachable.
///
/// Deeper than the tiles go, a zoom-19 tile is cut and scaled up; in a dark theme the tiles' lightness is inverted
/// with their hues kept.
final class RudyMapTileOverlay: MKTileOverlay, @unchecked Sendable {
    static let attribution = "© OpenStreetMap contributors"

    private static let urlTemplateString = "https://rudy.chat/tiles/{z}/{x}/{y}.png"
    private static let tilesMaximumZ = 19
    private static let ciContext = CIContext(options: [.useSoftwareRenderer: false])

    let isDark: Bool

    init(isDark: Bool) {
        self.isDark = isDark

        super.init(urlTemplate: RudyMapTileOverlay.urlTemplateString)

        self.canReplaceMapContent = true
        self.tileSize = CGSize(width: 256.0, height: 256.0)
        self.minimumZ = 0
        self.maximumZ = 21
    }

    override func loadTile(at path: MKTileOverlayPath, result: @escaping (Data?, Error?) -> Void) {
        let isDark = self.isDark

        let depth = path.z - RudyMapTileOverlay.tilesMaximumZ
        if depth > 0 {
            var parentPath = path
            parentPath.z = RudyMapTileOverlay.tilesMaximumZ
            parentPath.x = path.x >> depth
            parentPath.y = path.y >> depth
            super.loadTile(at: parentPath, result: { data, error in
                guard let data, let image = CIImage(data: data) else {
                    result(nil, error)
                    return
                }
                let parts = CGFloat(1 << depth)
                let partSize = image.extent.width / parts
                let column = CGFloat(path.x - (parentPath.x << depth))
                let row = CGFloat(path.y - (parentPath.y << depth))
                // Core Image's origin is at the bottom left
                let part = image.cropped(to: CGRect(x: column * partSize, y: image.extent.height - (row + 1.0) * partSize, width: partSize, height: partSize))
                    .transformed(by: CGAffineTransform(translationX: -column * partSize, y: -(image.extent.height - (row + 1.0) * partSize)))
                    .transformed(by: CGAffineTransform(scaleX: parts, y: parts))
                result(RudyMapTileOverlay.render(image: part, size: image.extent.size, isDark: isDark) ?? data, nil)
            })
            return
        }

        if !isDark {
            super.loadTile(at: path, result: result)
            return
        }
        super.loadTile(at: path, result: { data, error in
            guard let data, let image = CIImage(data: data) else {
                result(data, error)
                return
            }
            result(RudyMapTileOverlay.render(image: image, size: image.extent.size, isDark: true) ?? data, nil)
        })
    }

    private static func render(image: CIImage, size: CGSize, isDark: Bool) -> Data? {
        var output = image
        if isDark {
            output = output.applyingFilter("CIColorInvert")
                .applyingFilter("CIHueAdjust", parameters: [kCIInputAngleKey: Double.pi])
        }
        output = output.cropped(to: CGRect(origin: CGPoint(), size: size))
        guard let cgImage = RudyMapTileOverlay.ciContext.createCGImage(output, from: CGRect(origin: CGPoint(), size: size)) else {
            return nil
        }
        return UIImage(cgImage: cgImage).pngData()
    }
}
