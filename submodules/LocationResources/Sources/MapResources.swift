import Foundation
import UIKit
import Display
import TelegramCore
import MapKit
import SwiftSignalKit

public struct MapSnapshotMediaResourceId {
    public let latitude: Double
    public let longitude: Double
    public let width: Int32
    public let height: Int32
    public let fromServer: Bool
    
    public var uniqueId: String {
        return "map-\(latitude)-\(longitude)-\(width)x\(height)\(self.fromServer ? "-server" : "")"
    }
    
    public var hashValue: Int {
        return self.uniqueId.hashValue
    }
}

public class MapSnapshotMediaResource {
    public let latitude: Double
    public let longitude: Double
    public let width: Int32
    public let height: Int32
    /// The geoPoint's access hash from the server: with it the preview is the server's map (upload.getWebFile),
    /// without it (a message not sent yet, a secret chat) a local MapKit snapshot.
    public let accessHash: Int64?
    
    public init(latitude: Double, longitude: Double, width: Int32, height: Int32, accessHash: Int64? = nil) {
        self.latitude = latitude
        self.longitude = longitude
        self.width = width
        self.height = height
        self.accessHash = accessHash
    }
    
    public var id: EngineMediaResource.Id {
        return EngineMediaResource.Id(MapSnapshotMediaResourceId(latitude: self.latitude, longitude: self.longitude, width: self.width, height: self.height, fromServer: self.accessHash != nil).uniqueId)
    }
}

let TGGoogleMapsOffset: Int = 268435456
let TGGoogleMapsRadius = Double(TGGoogleMapsOffset) / Double.pi
private let maximumWebMercatorLatitude = 85.05112878

private func yToLatitude(_ y: Int) -> Double {
    return ((Double.pi / 2.0) - 2 * atan(exp((Double(y - TGGoogleMapsOffset)) / TGGoogleMapsRadius))) * 180.0 / Double.pi;
}

private func latitudeToY(_ latitude: Double) -> Int {
    let clampedLatitude: Double
    if latitude.isNaN {
        clampedLatitude = 0.0
    } else {
        clampedLatitude = min(max(latitude, -maximumWebMercatorLatitude), maximumWebMercatorLatitude)
    }
    let y = Double(TGGoogleMapsOffset) - TGGoogleMapsRadius * log((1.0 + sin(clampedLatitude * Double.pi / 180.0)) / (1.0 - sin(clampedLatitude * Double.pi / 180.0))) / 2.0
    guard y.isFinite else {
        return TGGoogleMapsOffset
    }
    let clampedY = min(max(y, 0.0), Double(TGGoogleMapsOffset * 2))
    return Int(round(clampedY))
}

private func adjustGMapLatitude(_ latitude: Double, offset: Int, zoom: Int) -> Double {
    let t: Int = (offset << (21 - zoom))
    return yToLatitude(latitudeToY(latitude) + t)
}

/// Where the bubbles' pin marks the point: 17 pt below the picture's centre (the pin's pulse centre, see
/// ChatMessageMapBubbleContentNode). The server centres its picture on the point, so it is asked for that much more
/// height and the extra is cut off the bottom.
private let serverMapPinOffset: Int32 = 17
private let serverMapZoom: Int32 = 15
private let serverMapScale: Int32 = 2

private func fetchServerMapResource(engine: TelegramEngine, resource: MapSnapshotMediaResource, accessHash: Int64) -> Signal<EngineMediaResource.Fetch.Result, EngineMediaResource.Fetch.Error> {
    let width = max(16, min(1024, resource.width))
    let height = max(16, min(1024 - serverMapPinOffset * 2, resource.height))
    return engine.resources.fetchGeoPointMap(latitude: resource.latitude, longitude: resource.longitude, accessHash: accessHash, width: width, height: height + serverMapPinOffset * 2, zoom: serverMapZoom, scale: serverMapScale)
    |> mapToSignal { result -> Signal<EngineMediaResource.Fetch.Result, EngineMediaResource.Fetch.Error> in
        guard case let .moveTempFile(file) = result else {
            return .complete()
        }
        guard let data = try? Data(contentsOf: URL(fileURLWithPath: file.path)), let source = CGImageSourceCreateWithData(data as CFData, nil), let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else {
            return .fail(.generic)
        }
        let cutHeight = Int(serverMapPinOffset * 2 * serverMapScale)
        guard image.height > cutHeight, let cropped = image.cropping(to: CGRect(x: 0, y: 0, width: image.width, height: image.height - cutHeight)), let croppedData = UIImage(cgImage: cropped).pngData() else {
            return .fail(.generic)
        }
        let tempFile = EngineTempBox.shared.tempFile(fileName: "image.png")
        guard let _ = try? croppedData.write(to: URL(fileURLWithPath: tempFile.path), options: .atomic) else {
            return .fail(.generic)
        }
        return .single(.moveTempFile(file: tempFile))
    }
}

private func fetchMapSnapshotResource(resource: MapSnapshotMediaResource) -> Signal<EngineMediaResource.Fetch.Result, EngineMediaResource.Fetch.Error> {
    return Signal { subscriber in
        let disposable = MetaDisposable()
        
        Queue.concurrentDefaultQueue().async {
            let options = MKMapSnapshotter.Options()
            let latitude = adjustGMapLatitude(resource.latitude, offset: -10, zoom: 15)
            options.region = MKCoordinateRegion(center: CLLocationCoordinate2DMake(latitude, resource.longitude), span: MKCoordinateSpan(latitudeDelta: 0.003, longitudeDelta: 0.003))
            options.mapType = .standard
            options.pointOfInterestFilter = .excludingAll
            options.showsBuildings = true
            options.size = CGSize(width: CGFloat(resource.width + 1), height: CGFloat(resource.height + 10))
            options.scale = 2.0
            let snapshotter = MKMapSnapshotter(options: options)
            snapshotter.start(with: DispatchQueue.global(), completionHandler: { result, error in
                if let image = result?.image {
                    if let data = image.jpegData(compressionQuality: 0.9) {
                        let tempFile = EngineTempBox.shared.tempFile(fileName: "image.jpg")
                        if let _ = try? data.write(to: URL(fileURLWithPath: tempFile.path), options: .atomic) {
                            subscriber.putNext(.moveTempFile(file: tempFile))
                            subscriber.putCompletion()
                        }
                    }
                }
            })
            disposable.set(ActionDisposable {
                snapshotter.cancel()
            })
        }
        
        return disposable
    }
}

public func chatMapSnapshotData(engine: TelegramEngine, resource: MapSnapshotMediaResource) -> Signal<Data?, NoError> {
    return Signal<Data?, NoError> { subscriber in
        let dataDisposable = engine.resources.custom(
            id: resource.id.stringRepresentation,
            fetch: EngineMediaResource.Fetch {
                if let accessHash = resource.accessHash {
                    return fetchServerMapResource(engine: engine, resource: resource, accessHash: accessHash)
                }
                return fetchMapSnapshotResource(resource: resource)
            },
            cacheTimeout: .shortLived
        ).start(next: { next in
            if next.availableSize != 0 {
                subscriber.putNext(next.availableSize == 0 ? nil : try? Data(contentsOf: URL(fileURLWithPath: next.path), options: []))
            }
        }, error: subscriber.putError, completed: subscriber.putCompletion)
        
        return ActionDisposable {
            dataDisposable.dispose()
        }
    }
}

public func chatMapSnapshotImage(engine: TelegramEngine, resource: MapSnapshotMediaResource) -> Signal<(TransformImageArguments) -> DrawingContext?, NoError> {
    // Emit an initial `nil` so a caller-supplied `emptyColor` placeholder draws during the (async
    // MKMapSnapshotter) load instead of leaving the map area blank; the real snapshot data follows.
    let signal = Signal<Data?, NoError>.single(nil)
    |> then(chatMapSnapshotData(engine: engine, resource: resource))

    return signal |> map { fullSizeData in
        return { arguments in
            guard let context = DrawingContext(size: arguments.drawingSize, clear: true) else {
                return nil
            }
            
            var fullSizeImage: CGImage?
            if let fullSizeData = fullSizeData {
                let options = NSMutableDictionary()
                options[kCGImageSourceShouldCache as NSString] = false as NSNumber
                if let imageSource = CGImageSourceCreateWithData(fullSizeData as CFData, nil), let image = CGImageSourceCreateImageAtIndex(imageSource, 0, options as CFDictionary) {
                    fullSizeImage = image
                }
                
                if let fullSizeImage = fullSizeImage {
                    let drawingRect = arguments.drawingRect
                    var fittedSize = CGSize(width: CGFloat(fullSizeImage.width), height: CGFloat(fullSizeImage.height)).aspectFilled(drawingRect.size)
                    if abs(fittedSize.width - arguments.boundingSize.width).isLessThanOrEqualTo(CGFloat(1.0)) {
                        fittedSize.width = arguments.boundingSize.width
                    }
                    if abs(fittedSize.height - arguments.boundingSize.height).isLessThanOrEqualTo(CGFloat(1.0)) {
                        fittedSize.height = arguments.boundingSize.height
                    }
                    
                    let fittedRect = CGRect(origin: CGPoint(x: drawingRect.origin.x + (drawingRect.size.width - fittedSize.width) / 2.0, y: drawingRect.origin.y + (drawingRect.size.height - fittedSize.height) / 2.0), size: fittedSize)
                    
                    context.withFlippedContext { c in
                        c.setBlendMode(.copy)
                        if arguments.imageSize.width < arguments.boundingSize.width || arguments.imageSize.height < arguments.boundingSize.height {
                            c.fill(arguments.drawingRect)
                        }
                        
                        c.setBlendMode(.copy)
                        
                        c.interpolationQuality = .medium
                        c.draw(fullSizeImage, in: fittedRect)
                        
                        c.setBlendMode(.normal)
                    }
                } else {
                    context.withFlippedContext { c in
                        c.setBlendMode(.copy)
                        c.setFillColor((arguments.emptyColor ?? UIColor.white).cgColor)
                        c.fill(arguments.drawingRect)
                        
                        c.setBlendMode(.normal)
                    }
                }
            } else if let emptyColor = arguments.emptyColor {
                // No image yet (still loading) → fill the caller's placeholder color so the map area isn't
                // blank during the async snapshot fetch. Gated on `emptyColor`, so callers that don't opt in
                // keep the prior transparent loading state.
                context.withFlippedContext { c in
                    c.setBlendMode(.copy)
                    c.setFillColor(emptyColor.cgColor)
                    c.fill(arguments.drawingRect)

                    c.setBlendMode(.normal)
                }
            }

            addCorners(context, arguments: arguments)
            
            return context
        }
    }
}
