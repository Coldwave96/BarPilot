//
//  WeatherModel.swift
//  BarPilot
//
//  Pure model, preference, parsing, and geocoding types for the Open-Meteo weather widget.
//  Shared with BarPilotTests so parsing, unit precedence, and WMO icon mapping are unit-tested.
//

import Foundation

enum WeatherUnit: String, CaseIterable, Identifiable {
    case metric
    case imperial

    var id: String { rawValue }

    var temperatureUnitQuery: String {
        self == .imperial ? "fahrenheit" : "celsius"
    }

    var displaySymbol: String {
        self == .imperial ? "°F" : "°C"
    }
}

struct WeatherLocation: Equatable {
    let name: String
    let latitude: Double
    let longitude: Double
}

enum WeatherSky: Equatable {
    case sun, clouds, rain, snow, night
}

struct WeatherForecastReading: Equatable {
    let temperatureText: String
    let symbolName: String
    let sky: WeatherSky
}

struct WeatherSkyCache {
    @MainActor static var shared = WeatherSkyCache()
    private var latest: (sky: WeatherSky, fetchedAt: Date)?

    mutating func record(_ sky: WeatherSky, at date: Date = Date()) {
        latest = (sky, date)
    }

    func sky(at date: Date = Date()) -> WeatherSky {
        if let latest, (0 ..< 3600).contains(date.timeIntervalSince(latest.fetchedAt)) {
            return latest.sky
        }
        let hour = Calendar.current.component(.hour, from: date)
        return (6 ..< 19).contains(hour) ? .sun : .night
    }
}

enum WeatherParser {
    private struct GeocodingResponse: Decodable {
        struct ResultItem: Decodable {
            let name: String
            let latitude: Double
            let longitude: Double
        }
        let results: [ResultItem]?
    }

    private struct OpenMeteoResponse: Decodable {
        struct Current: Decodable {
            let temperature_2m: Double
            let weather_code: Int
            let is_day: Int?
        }
        let current: Current
    }

    private struct GeoJSResponse: Decodable {
        let city: String?
        let latitude: String
        let longitude: String
    }

    private struct IPWhoIsResponse: Decodable {
        let success: Bool?
        let city: String?
        let latitude: Double?
        let longitude: Double?
    }

    static func isValidCoordinate(lat: Double, lon: Double) -> Bool {
        lat.isFinite && lon.isFinite && (-90.0 ... 90.0).contains(lat) && (-180.0 ... 180.0).contains(lon)
    }

    static func parseUnit(_ raw: String?) -> WeatherUnit? {
        guard let trimmed = raw?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(),
              !trimmed.isEmpty else {
            return nil
        }
        return WeatherUnit(rawValue: trimmed)
    }

    /// Explicit item-level `units` overrides Preferences; omitted `units` follows `WeatherPreferences.unit`.
    static func effectiveUnit(override: WeatherUnit?, preference: WeatherUnit) -> WeatherUnit {
        override ?? preference
    }

    private static func conditions(forWMOCode code: Int, isDay: Bool) -> (symbol: String, sky: WeatherSky) {
        let cloudySky: WeatherSky = isDay ? .clouds : .night
        switch code {
        case 0: return isDay ? ("sun.max.fill", .sun) : ("moon.stars.fill", .night)
        case 1, 2: return (isDay ? "cloud.sun.fill" : "cloud.moon.fill", cloudySky)
        case 3: return ("cloud.fill", cloudySky)
        case 45, 48: return ("cloud.fog.fill", cloudySky)
        case 51, 53, 55, 56, 57: return ("cloud.drizzle.fill", .rain)
        case 61, 63, 65, 66, 67, 80, 81, 82: return ("cloud.rain.fill", .rain)
        case 71, 73, 75, 77, 85, 86: return ("cloud.snow.fill", .snow)
        case 95, 96, 99: return ("cloud.bolt.rain.fill", .rain)
        default: return ("cloud.sun.fill", cloudySky)
        }
    }

    static func parseGeocodingLocation(from data: Data) -> WeatherLocation? {
        guard let decoded = try? JSONDecoder().decode(GeocodingResponse.self, from: data),
              let first = decoded.results?.first,
              isValidCoordinate(lat: first.latitude, lon: first.longitude) else {
            return nil
        }
        return WeatherLocation(name: first.name, latitude: first.latitude, longitude: first.longitude)
    }

    static func parseGeoJSLocation(from data: Data) -> WeatherLocation? {
        guard let decoded = try? JSONDecoder().decode(GeoJSResponse.self, from: data),
              let lat = Double(decoded.latitude),
              let lon = Double(decoded.longitude),
              isValidCoordinate(lat: lat, lon: lon) else {
            return nil
        }
        return WeatherLocation(name: decoded.city ?? "", latitude: lat, longitude: lon)
    }

    static func parseIPWhoIsLocation(from data: Data) -> WeatherLocation? {
        guard let decoded = try? JSONDecoder().decode(IPWhoIsResponse.self, from: data),
              decoded.success != false,
              let lat = decoded.latitude,
              let lon = decoded.longitude,
              isValidCoordinate(lat: lat, lon: lon) else {
            return nil
        }
        return WeatherLocation(name: decoded.city ?? "", latitude: lat, longitude: lon)
    }

    static func parseForecast(from data: Data) -> WeatherForecastReading? {
        guard let decoded = try? JSONDecoder().decode(OpenMeteoResponse.self, from: data),
              decoded.current.temperature_2m.isFinite else {
            return nil
        }
        let isDay = (decoded.current.is_day ?? 1) != 0
        let conditions = conditions(forWMOCode: decoded.current.weather_code, isDay: isDay)
        let temperatureText = "\(Int(decoded.current.temperature_2m.rounded()))°"
        return WeatherForecastReading(temperatureText: temperatureText, symbolName: conditions.symbol, sky: conditions.sky)
    }
}

enum WeatherPreferences {
    static let cityKey = "com.coldwave96.BarPilot.weather.city"
    static let latitudeKey = "com.coldwave96.BarPilot.weather.latitude"
    static let longitudeKey = "com.coldwave96.BarPilot.weather.longitude"
    static let unitKey = "com.coldwave96.BarPilot.weather.unit"
    static let configDidChange = Notification.Name("com.coldwave96.BarPilot.weatherConfigDidChange")

    /// Read-only display name of the saved city. Always mutate via `saveLocation(_:)`
    /// so name, latitude, and longitude stay synchronized.
    static var cityName: String {
        UserDefaults.standard.string(forKey: cityKey) ?? ""
    }

    static var savedLocation: WeatherLocation? {
        let name = cityName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty,
              let lat = UserDefaults.standard.object(forKey: latitudeKey) as? Double,
              let lon = UserDefaults.standard.object(forKey: longitudeKey) as? Double,
              WeatherParser.isValidCoordinate(lat: lat, lon: lon) else {
            return nil
        }
        return WeatherLocation(name: name, latitude: lat, longitude: lon)
    }

    static func saveLocation(_ location: WeatherLocation?) {
        let defaults = UserDefaults.standard
        if let location, WeatherParser.isValidCoordinate(lat: location.latitude, lon: location.longitude) {
            defaults.set(location.name.trimmingCharacters(in: .whitespacesAndNewlines), forKey: cityKey)
            defaults.set(location.latitude, forKey: latitudeKey)
            defaults.set(location.longitude, forKey: longitudeKey)
        } else {
            defaults.set("", forKey: cityKey)
            defaults.removeObject(forKey: latitudeKey)
            defaults.removeObject(forKey: longitudeKey)
        }
        notifyChange()
    }

    static var unit: WeatherUnit {
        get {
            guard let raw = UserDefaults.standard.string(forKey: unitKey),
                  let parsed = WeatherUnit(rawValue: raw) else {
                return .metric
            }
            return parsed
        }
        set {
            UserDefaults.standard.set(newValue.rawValue, forKey: unitKey)
            notifyChange()
        }
    }

    private static func notifyChange() {
        let post = { NotificationCenter.default.post(name: configDidChange, object: nil) }
        if Thread.isMainThread {
            post()
        } else {
            DispatchQueue.main.async(execute: post)
        }
    }
}

enum WeatherGeocodingClient {
    @discardableResult
    static func search(
        city: String,
        session: URLSession = .shared,
        completion: @escaping (Result<WeatherLocation, Error>) -> Void
    ) -> URLSessionDataTask? {
        let trimmed = city.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              var components = URLComponents(string: "https://geocoding-api.open-meteo.com/v1/search") else {
            DispatchQueue.main.async {
                completion(.failure(NSError(
                    domain: "BarPilot.Weather",
                    code: 1,
                    userInfo: [NSLocalizedDescriptionKey: L10n.tr("Invalid city name.")]
                )))
            }
            return nil
        }

        components.queryItems = [
            URLQueryItem(name: "name", value: trimmed),
            URLQueryItem(name: "count", value: "1"),
            URLQueryItem(name: "format", value: "json"),
        ]
        guard let url = components.url else {
            DispatchQueue.main.async {
                completion(.failure(NSError(
                    domain: "BarPilot.Weather",
                    code: 2,
                    userInfo: [NSLocalizedDescriptionKey: L10n.tr("Invalid city name.")]
                )))
            }
            return nil
        }

        var request = URLRequest(url: url)
        request.timeoutInterval = 12
        let task = session.dataTask(with: request) { data, response, error in
            if let error {
                DispatchQueue.main.async { completion(.failure(error)) }
                return
            }
            guard let http = response as? HTTPURLResponse,
                  (200 ... 299).contains(http.statusCode),
                  let data,
                  let location = WeatherParser.parseGeocodingLocation(from: data) else {
                DispatchQueue.main.async {
                    completion(.failure(NSError(
                        domain: "BarPilot.Weather",
                        code: 3,
                        userInfo: [NSLocalizedDescriptionKey: L10n.tr("City not found.")]
                    )))
                }
                return
            }
            DispatchQueue.main.async { completion(.success(location)) }
        }
        task.resume()
        return task
    }
}
