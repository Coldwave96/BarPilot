//
//  WeatherBarItem.swift
//  BarPilot
//
//  Local weather widget backed by Open-Meteo (free, no API key) by default,
//  with optional OpenWeatherMap support when an API key is configured.
//

import Cocoa
import CoreLocation

/// Shared location helper for weather widgets: avoids continuous high-accuracy GPS polling and
/// notifies when location first resolves or moves by more than 1 km.
final class WeatherLocationTracker: NSObject, CLLocationManagerDelegate {
    private let manager = CLLocationManager()
    private(set) var location: CLLocation?
    private var lastReportedLocation: CLLocation?
    var onLocationUpdate: ((CLLocation) -> Void)?
    var onAuthorizationDenied: (() -> Void)?

    override init() {
        super.init()
        manager.delegate = self
        manager.desiredAccuracy = kCLLocationAccuracyKilometer
        manager.distanceFilter = 1000
    }

    var isAuthorizedOrPending: Bool {
        let status = manager.authorizationStatus
        return CLLocationManager.locationServicesEnabled() && status != .restricted && status != .denied
    }

    func start() {
        guard isAuthorizedOrPending else {
            onAuthorizationDenied?()
            return
        }
        manager.startUpdatingLocation()
    }

    func stop() {
        manager.stopUpdatingLocation()
    }

    deinit {
        stop()
    }

    func locationManager(_: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        guard let latest = locations.last else { return }
        location = latest
        if let last = lastReportedLocation, latest.distance(from: last) < 1000 {
            return
        }
        lastReportedLocation = latest
        onLocationUpdate?(latest)
    }

    func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        let status = manager.authorizationStatus
        if status == .restricted || status == .denied {
            onAuthorizationDenied?()
        } else if let location {
            onLocationUpdate?(location)
        }
    }

    func locationManager(_: CLLocationManager, didFailWithError error: Error) {
        #if DEBUG
        print("BarPilot Weather location error: \(error.localizedDescription)")
        #endif
    }
}

class WeatherBarItem: CustomButtonTouchBarItem {
    private static let emojiFallbacks: [String: String] = [
        "weather-clear-day": "☀️",
        "weather-clear-night": "🌙",
        "weather-partly-cloudy": "⛅️",
        "weather-cloudy": "☁️",
        "weather-drizzle": "🌦",
        "weather-rain": "🌧",
        "weather-thunder": "⛈",
        "weather-snow": "❄️",
        "weather-fog": "🌫",
    ]
    private static let textFallbacks: [String: String] = [
        "weather-clear-day": "☀",
        "weather-clear-night": "☾",
        "weather-partly-cloudy": "☁",
        "weather-cloudy": "☁",
        "weather-drizzle": "☂",
        "weather-rain": "☂",
        "weather-thunder": "☈",
        "weather-snow": "☃",
        "weather-fog": "♨",
    ]

    private struct OpenWeatherResponse: Decodable {
        struct Main: Decodable { let temp: Double }
        struct Condition: Decodable { let icon: String }
        let main: Main?
        let weather: [Condition]?
    }

    private struct OpenMeteoResponse: Decodable {
        struct Current: Decodable {
            let temperature_2m: Double
            let weather_code: Int
            let is_day: Int?
        }
        let current: Current?
    }

    private var request: URLSessionDataTask?
    private var timer: Timer?
    private let locationTracker = WeatherLocationTracker()
    private let units: String
    private let apiKey: String
    private let unitSuffix: String
    private let fallbackIcons: [String: String]

    init(identifier: NSTouchBarItem.Identifier, interval: TimeInterval, units: String, api_key: String, icon_type: String? = "text") {
        self.units = units
        self.apiKey = api_key.trimmingCharacters(in: .whitespacesAndNewlines)
        switch units {
        case "metric": unitSuffix = "°C"
        case "imperial": unitSuffix = "°F"
        default: unitSuffix = "K"
        }
        fallbackIcons = icon_type == "images" ? Self.emojiFallbacks : Self.textFallbacks

        super.init(identifier: identifier, title: "⏳")
        showLoadingPlaceholder()

        locationTracker.onLocationUpdate = { [weak self] _ in self?.updateWeather() }
        locationTracker.onAuthorizationDenied = { [weak self] in self?.title = "No loc" }
        guard locationTracker.isAuthorizedOrPending else {
            title = "No loc"
            return
        }

        timer = Timer.widgetTimer(every: max(60, interval)) { [weak self] in self?.updateWeather() }
        locationTracker.start()
    }

    required init?(coder _: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    deinit {
        request?.cancel()
        timer?.invalidate()
        locationTracker.stop()
    }

    private func updateWeather() {
        guard let location = locationTracker.location else { return }
        if apiKey.isEmpty {
            fetchOpenMeteo(for: location.coordinate)
        } else {
            fetchOpenWeather(for: location.coordinate)
        }
    }

    private func fetchOpenMeteo(for coordinate: CLLocationCoordinate2D) {
        var components = URLComponents(string: "https://api.open-meteo.com/v1/forecast")
        let tempUnit = units == "imperial" ? "fahrenheit" : "celsius"
        components?.queryItems = [
            URLQueryItem(name: "latitude", value: String(coordinate.latitude)),
            URLQueryItem(name: "longitude", value: String(coordinate.longitude)),
            URLQueryItem(name: "current", value: "temperature_2m,weather_code,is_day"),
            URLQueryItem(name: "temperature_unit", value: tempUnit),
        ]
        guard let url = components?.url else { return }

        request?.cancel()
        request = URLSession.shared.dataTask(with: URLRequest(url: url)) { [weak self] data, response, error in
            guard let self, error == nil,
                  let http = response as? HTTPURLResponse, (200 ..< 300).contains(http.statusCode),
                  let data,
                  let decoded = try? JSONDecoder().decode(OpenMeteoResponse.self, from: data),
                  let current = decoded.current else { return }

            let tempValue = self.unitSuffix == "K" ? current.temperature_2m + 273.15 : current.temperature_2m
            let iconName = IconLibrary.weatherIcon(wmoCode: current.weather_code, isDay: (current.is_day ?? 1) != 0)
            let formattedTemp = "\(Int(tempValue.rounded()))\(self.unitSuffix)"

            DispatchQueue.main.async {
                self.setWeather(iconName: iconName, temperature: formattedTemp)
            }
        }
        request?.resume()
    }

    private func fetchOpenWeather(for coordinate: CLLocationCoordinate2D) {
        var components = URLComponents(string: "https://api.openweathermap.org/data/2.5/weather")
        components?.queryItems = [
            URLQueryItem(name: "lat", value: String(coordinate.latitude)),
            URLQueryItem(name: "lon", value: String(coordinate.longitude)),
            URLQueryItem(name: "units", value: units),
            URLQueryItem(name: "appid", value: apiKey),
        ]
        guard let url = components?.url else { return }

        request?.cancel()
        request = URLSession.shared.dataTask(with: URLRequest(url: url)) { [weak self] data, response, error in
            guard let self, error == nil else { return }
            if let http = response as? HTTPURLResponse, http.statusCode == 401 {
                DispatchQueue.main.async { self.title = "Auth err" }
                return
            }
            guard let data,
                  let decoded = try? JSONDecoder().decode(OpenWeatherResponse.self, from: data),
                  let temp = decoded.main?.temp else { return }

            let iconName = decoded.weather?.first.flatMap { IconLibrary.weatherIcon(openWeatherCode: $0.icon) }
            let formattedTemp = "\(Int(temp.rounded()))\(self.unitSuffix)"

            DispatchQueue.main.async {
                self.setWeather(iconName: iconName, temperature: formattedTemp)
            }
        }
        request?.resume()
    }

    private func setWeather(iconName: String?, temperature: String) {
        let fallback = iconName.flatMap { fallbackIcons[$0] } ?? ""
        if let iconName {
            attributedTitle = IconLibrary.title(icon: iconName, fallbackText: fallback, text: " " + temperature)
        } else {
            title = fallback.isEmpty ? temperature : "\(fallback) \(temperature)"
        }
    }
}
