import Foundation
import Contacts
import CoreLocation
import MapKit
import SwiftSignalKit

// Rudy: addresses come from Rudy's Photon geocoder (OpenStreetMap data), as on Android, instead of CLGeocoder, whose
// backend is Apple's. Search: https://rudy.chat/geo/api?q=&lat=&lon=&lang=&limit=, reverse:
// https://rudy.chat/geo/reverse?lat=&lon=&lang=; both answer a GeoJSON FeatureCollection with Photon's properties.
// A network error gives no result (the callers' "unknown address" path).

private let photonBaseUrl = "https://rudy.chat/geo/"
private let photonSearchLimit = 10
private let photonCache = NSCache<NSString, NSData>()

private let photonSession: URLSession = {
    let configuration = URLSessionConfiguration.default
    configuration.timeoutIntervalForRequest = 10.0
    configuration.httpAdditionalHeaders = ["Accept": "application/json"]
    return URLSession(configuration: configuration)
}()

/// The geocoder's languages: Persian, otherwise English.
private func photonLanguage(_ locale: Locale?) -> String {
    let identifier = (locale ?? Locale.current).identifier.lowercased()
    if identifier == "fa" || identifier.hasPrefix("fa-") || identifier.hasPrefix("fa_") {
        return "fa"
    }
    return "en"
}

private struct PhotonFeature {
    let latitude: Double
    let longitude: Double
    let name: String?
    let houseNumber: String?
    let street: String?
    let district: String?
    let city: String?
    let county: String?
    let state: String?
    let country: String?
    let countryCode: String?
    let postcode: String?
    let osmKey: String?
}

private func photonRequest(url: URL) -> Signal<[PhotonFeature]?, NoError> {
    return Signal { subscriber in
        if let cached = photonCache.object(forKey: url.absoluteString as NSString) {
            subscriber.putNext(parsePhotonFeatures(cached as Data))
            subscriber.putCompletion()
            return EmptyDisposable
        }
        // answered on the main queue, as CLGeocoder answers
        let task = photonSession.dataTask(with: url, completionHandler: { data, response, _ in
            var features: [PhotonFeature]?
            if let data, let response = response as? HTTPURLResponse, response.statusCode == 200 {
                features = parsePhotonFeatures(data)
                if features != nil {
                    photonCache.setObject(data as NSData, forKey: url.absoluteString as NSString)
                }
            }
            Queue.mainQueue().async {
                subscriber.putNext(features)
                subscriber.putCompletion()
            }
        })
        task.resume()
        return ActionDisposable {
            task.cancel()
        }
    }
}

private func parsePhotonFeatures(_ data: Data) -> [PhotonFeature]? {
    guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any], let features = json["features"] as? [[String: Any]] else {
        return nil
    }
    func string(_ properties: [String: Any], _ key: String) -> String? {
        guard let value = properties[key] as? String else {
            return nil
        }
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }
    var result: [PhotonFeature] = []
    for feature in features {
        guard let geometry = feature["geometry"] as? [String: Any], let coordinates = geometry["coordinates"] as? [Double], coordinates.count >= 2, let properties = feature["properties"] as? [String: Any] else {
            continue
        }
        let name = string(properties, "name")
        let type = string(properties, "type")
        let osmKey = string(properties, "osm_key")
        var street = string(properties, "street")
        var district = string(properties, "district") ?? string(properties, "locality")
        var city = string(properties, "city")
        var county = string(properties, "county")
        var state = string(properties, "state")
        var country = string(properties, "country")
        // a feature that is itself a street, a city and so on names that part of the address
        if let name, let type {
            switch type {
            case "street":
                street = street ?? name
            case "locality", "district":
                district = district ?? name
            case "city":
                city = city ?? name
            case "county":
                county = county ?? name
            case "state":
                state = state ?? name
            case "country":
                country = country ?? name
            default:
                break
            }
        }
        if street == nil, let name, osmKey == "highway" {
            street = name
        }
        result.append(PhotonFeature(
            latitude: coordinates[1],
            longitude: coordinates[0],
            name: name,
            houseNumber: string(properties, "housenumber"),
            street: street,
            district: district,
            city: city,
            county: county,
            state: state,
            country: country,
            countryCode: string(properties, "countrycode")?.uppercased(),
            postcode: string(properties, "postcode"),
            osmKey: osmKey
        ))
    }
    return result
}

/// A Photon answer as the placemark CLGeocoder would give: the address parts as Apple names them.
private final class PhotonPlacemark: MKPlacemark, @unchecked Sendable {
    private let feature: PhotonFeature
    
    init(feature: PhotonFeature) {
        self.feature = feature
        super.init(coordinate: CLLocationCoordinate2D(latitude: feature.latitude, longitude: feature.longitude), addressDictionary: nil)
    }
    
    required init?(coder: NSCoder) {
        return nil
    }
    
    override var name: String? {
        return self.feature.name ?? self.feature.street ?? self.feature.district ?? self.feature.city ?? self.feature.state ?? self.feature.country
    }
    override var subThoroughfare: String? {
        return self.feature.houseNumber
    }
    override var thoroughfare: String? {
        return self.feature.street
    }
    override var subLocality: String? {
        return self.feature.district
    }
    override var locality: String? {
        return self.feature.city
    }
    override var subAdministrativeArea: String? {
        return self.feature.county
    }
    override var administrativeArea: String? {
        return self.feature.state
    }
    override var country: String? {
        return self.feature.country
    }
    override var isoCountryCode: String? {
        return self.feature.countryCode
    }
    override var postalCode: String? {
        return self.feature.postcode
    }
}

private func photonSearch(query: String, near: CLLocationCoordinate2D?, locale: Locale?) -> Signal<[CLPlacemark]?, NoError> {
    let query = query.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !query.isEmpty, var components = URLComponents(string: photonBaseUrl + "api") else {
        return .single(nil)
    }
    var queryItems: [URLQueryItem] = [URLQueryItem(name: "q", value: query)]
    if let near {
        // rounded to about 1 km: nearby searches share the cache
        queryItems.append(URLQueryItem(name: "lat", value: String(format: "%.2f", near.latitude)))
        queryItems.append(URLQueryItem(name: "lon", value: String(format: "%.2f", near.longitude)))
    }
    queryItems.append(URLQueryItem(name: "lang", value: photonLanguage(locale)))
    queryItems.append(URLQueryItem(name: "limit", value: "\(photonSearchLimit)"))
    components.queryItems = queryItems
    guard let url = components.url else {
        return .single(nil)
    }
    return photonRequest(url: url)
    |> map { features -> [CLPlacemark]? in
        guard let features, !features.isEmpty else {
            return nil
        }
        return features.map { PhotonPlacemark(feature: $0) as CLPlacemark }
    }
}

/// Places and addresses matching `address`, nearer ones first around `near` when given.
public func geocodeLocation(address: String, near: CLLocationCoordinate2D? = nil, locale: Locale? = nil) -> Signal<[CLPlacemark]?, NoError> {
    return photonSearch(query: address, near: near, locale: locale)
}

public func geocodeLocation(address: CNPostalAddress, locale: Locale? = nil) -> Signal<(Double, Double)?, NoError> {
    let query = CNPostalAddressFormatter.string(from: address, style: .mailingAddress)
        .components(separatedBy: .newlines)
        .map { $0.trimmingCharacters(in: .whitespaces) }
        .filter { !$0.isEmpty }
        .joined(separator: ", ")
    return photonSearch(query: query, near: nil, locale: locale)
    |> map { placemarks -> (Double, Double)? in
        if let location = placemarks?.first?.location {
            return (location.coordinate.latitude, location.coordinate.longitude)
        } else {
            return nil
        }
    }
}

public struct ReverseGeocodedPlacemark {
    public let name: String?
    public let street: String?
    public let city: String?
    public let state: String?
    public let country: String?
    public let countryCode: String?
    
    public var compactDisplayAddress: String? {
        if let street = self.street {
            return street
        }
        if let city = self.city {
            return city
        }
        if let country = self.country {
            return country
        }
        return nil
    }
    
    public var fullAddress: String {
        var components: [String] = []
        if let street = self.street {
            components.append(street)
        }
        if let city = self.city {
            components.append(city)
        }
        if let country = self.country {
            components.append(country)
        }
        
        return components.joined(separator: ", ")
    }
}

public func reverseGeocodeLocation(latitude: Double, longitude: Double, locale: Locale? = nil) -> Signal<ReverseGeocodedPlacemark?, NoError> {
    guard let url = URL(string: photonBaseUrl + String(format: "reverse?lat=%.6f&lon=%.6f&lang=%@", latitude, longitude, photonLanguage(locale))) else {
        return .single(nil)
    }
    return photonRequest(url: url)
    |> map { features -> ReverseGeocodedPlacemark? in
        guard let feature = features?.first else {
            return nil
        }
        if feature.street == nil && feature.city == nil && feature.country == nil {
            return ReverseGeocodedPlacemark(name: feature.name, street: feature.name, city: nil, state: nil, country: nil, countryCode: nil)
        }
        return ReverseGeocodedPlacemark(name: nil, street: feature.street, city: feature.city, state: feature.state, country: feature.country, countryCode: feature.countryCode)
    }
}

let customAbbreviations = ["AE": "UAE", "GB": "UK", "US": "USA"]
public func displayCountryName(_ countryCode: String, locale: Locale?) -> String {
    let locale = locale ?? Locale.current
    if locale.identifier.lowercased().contains("en"), let shortName = customAbbreviations[countryCode] {
        return shortName
    } else {
        return locale.localizedString(forRegionCode: countryCode) ?? countryCode
    }
}
