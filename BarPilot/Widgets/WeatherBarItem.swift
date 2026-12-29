//
//  WeatherBarItem.swift
//  BarPilot
//
//  Keyless Open-Meteo Touch Bar weather widget with optional city setting and automatic
//  coarse IP geolocation fallback (no CoreLocation permission required).
//

import AppKit
import Foundation

final class WeatherBarItem: CustomButtonTouchBarItem {
    /// Thread-safe handle allowing cancellation across chained network requests (e.g. GeoJS -> IPWhoIs).
    private final class RequestBox {
        private let lock = NSLock()
        private var currentTask: URLSessionDataTask?
        private var cancelled = false

        @discardableResult
        func install(_ task: URLSessionDataTask?) -> Bool {
            lock.lock()
            let wasCancelled = cancelled
            if !wasCancelled {
                currentTask = task
            }
            lock.unlock()
            if wasCancelled {
                task?.cancel()
                return false
            }
            return true
        }

        func cancel() {
            lock.lock()
            cancelled = true
            let task = currentTask
            currentTask = nil
            lock.unlock()
            task?.cancel()
        }
    }

    private static let ipCacheLifetime: TimeInterval = 6 * 3600
    private static let initialRetryDelay: TimeInterval = 25
    private static var cachedIPLocation: (location: WeatherLocation, fetchedAt: Date)?
    private static var cachedCityLocations: [String: WeatherLocation] = [:]

    private let interval: TimeInterval
    private let itemUnitsOverride: WeatherUnit?
    private let itemCityOverride: String?
    private var timer: Timer?
    private var configObserver: NSObjectProtocol?
    private var activeRequest: RequestBox?
    private var retryWorkItem: DispatchWorkItem?
    private var requestID: UInt64 = 0
    private var hasLoadedWeather = false

    init(identifier: NSTouchBarItem.Identifier, interval: Double, units: String?, city: String?) {
        self.interval = max(300, interval)
        self.itemUnitsOverride = WeatherParser.parseUnit(units)
        let trimmedCity = city?.trimmingCharacters(in: .whitespacesAndNewlines)
        self.itemCityOverride = (trimmedCity?.isEmpty == false) ? trimmedCity : nil

        super.init(identifier: identifier, title: "--°")
        image = IconLibrary.symbolImage(named: "cloud.sun.fill", pointSize: 14)

        actions.append(ItemAction(trigger: .singleTap) { [weak self] in
            self?.refreshWeather(forceResolveLocation: true)
        })

        configObserver = NotificationCenter.default.addObserver(
            forName: WeatherPreferences.configDidChange,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            self?.refreshWeather(forceResolveLocation: false)
        }

        timer = Timer.widgetTimer(every: self.interval) { [weak self] in
            self?.refreshWeather(forceResolveLocation: false)
        }
        refreshWeather(forceResolveLocation: false)
    }

    required init?(coder _: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    deinit {
        timer?.invalidate()
        retryWorkItem?.cancel()
        activeRequest?.cancel()
        if let configObserver {
            NotificationCenter.default.removeObserver(configObserver)
        }
    }

    private var effectiveUnit: WeatherUnit {
        WeatherParser.effectiveUnit(override: itemUnitsOverride, preference: WeatherPreferences.unit)
    }

    private func refreshWeather(forceResolveLocation: Bool) {
        retryWorkItem?.cancel()
        retryWorkItem = nil
        activeRequest?.cancel()

        requestID &+= 1
        let expectedID = requestID
        let box = RequestBox()
        activeRequest = box

        // 1. Item-level explicit city override.
        if let city = itemCityOverride {
            let cacheKey = city.lowercased()
            if !forceResolveLocation, let cached = Self.cachedCityLocations[cacheKey] {
                fetchForecast(for: cached, requestID: expectedID, box: box)
                return
            }
            let task = WeatherGeocodingClient.search(city: city) { [weak self] result in
                guard let self, self.requestID == expectedID else { return }
                if case let .success(loc) = result {
                    Self.cachedCityLocations[cacheKey] = loc
                    self.fetchForecast(for: loc, requestID: expectedID, box: box)
                } else {
                    self.scheduleRetryIfUnloaded()
                }
            }
            box.install(task)
            return
        }

        // 2. User-configured city saved in Preferences.
        if let saved = WeatherPreferences.savedLocation {
            fetchForecast(for: saved, requestID: expectedID, box: box)
            return
        }

        // 3. Automatic coarse IP geolocation fallback (cached for 6 hours across reloads).
        if !forceResolveLocation,
           let cached = Self.cachedIPLocation,
           Date().timeIntervalSince(cached.fetchedAt) < Self.ipCacheLifetime {
            fetchForecast(for: cached.location, requestID: expectedID, box: box)
            return
        }

        Self.resolveCoarseIPLocation(box: box) { [weak self] location in
            guard let self, self.requestID == expectedID else { return }
            guard let location else {
                self.scheduleRetryIfUnloaded()
                return
            }
            Self.cachedIPLocation = (location, Date())
            self.fetchForecast(for: location, requestID: expectedID, box: box)
        }
    }

    private func scheduleRetryIfUnloaded() {
        guard !hasLoadedWeather else { return }
        retryWorkItem?.cancel()
        let work = DispatchWorkItem { [weak self] in
            self?.retryWorkItem = nil
            self?.refreshWeather(forceResolveLocation: false)
        }
        retryWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.initialRetryDelay, execute: work)
    }

    private static func resolveCoarseIPLocation(
        box: RequestBox,
        completion: @escaping (WeatherLocation?) -> Void
    ) {
        guard let url = URL(string: "https://get.geojs.io/v1/ip/geo.json") else {
            DispatchQueue.main.async { completion(nil) }
            return
        }
        var request = URLRequest(url: url)
        request.timeoutInterval = 10
        let task = URLSession.shared.dataTask(with: request) { data, response, error in
            if let error = error as NSError?, error.code == NSURLErrorCancelled {
                return
            }
            if let http = response as? HTTPURLResponse,
               (200 ... 299).contains(http.statusCode),
               let data,
               let loc = WeatherParser.parseGeoJSLocation(from: data) {
                DispatchQueue.main.async { completion(loc) }
                return
            }
            resolveFallbackIPLocation(box: box, completion: completion)
        }
        if box.install(task) {
            task.resume()
        }
    }

    private static func resolveFallbackIPLocation(
        box: RequestBox,
        completion: @escaping (WeatherLocation?) -> Void
    ) {
        guard let url = URL(string: "https://ipwho.is/") else {
            DispatchQueue.main.async { completion(nil) }
            return
        }
        var request = URLRequest(url: url)
        request.timeoutInterval = 10
        let task = URLSession.shared.dataTask(with: request) { data, response, error in
            if let error = error as NSError?, error.code == NSURLErrorCancelled {
                return
            }
            guard let http = response as? HTTPURLResponse,
                  (200 ... 299).contains(http.statusCode),
                  let data,
                  let loc = WeatherParser.parseIPWhoIsLocation(from: data) else {
                DispatchQueue.main.async { completion(nil) }
                return
            }
            DispatchQueue.main.async { completion(loc) }
        }
        if box.install(task) {
            task.resume()
        }
    }

    private func fetchForecast(for location: WeatherLocation, requestID expectedID: UInt64, box: RequestBox) {
        guard var components = URLComponents(string: "https://api.open-meteo.com/v1/forecast") else { return }
        components.queryItems = [
            URLQueryItem(name: "latitude", value: String(format: "%.4f", location.latitude)),
            URLQueryItem(name: "longitude", value: String(format: "%.4f", location.longitude)),
            URLQueryItem(name: "current", value: "temperature_2m,weather_code,is_day"),
            URLQueryItem(name: "temperature_unit", value: effectiveUnit.temperatureUnitQuery),
        ]
        guard let url = components.url else { return }

        var request = URLRequest(url: url)
        request.timeoutInterval = 12
        let task = URLSession.shared.dataTask(with: request) { [weak self] data, response, error in
            if let error = error as NSError?, error.code == NSURLErrorCancelled {
                return
            }
            guard error == nil,
                  let http = response as? HTTPURLResponse,
                  (200 ... 299).contains(http.statusCode),
                  let data,
                  let reading = WeatherParser.parseForecast(from: data) else {
                DispatchQueue.main.async {
                    guard let self, self.requestID == expectedID else { return }
                    self.scheduleRetryIfUnloaded()
                }
                return
            }
            DispatchQueue.main.async {
                guard let self, self.requestID == expectedID else { return }
                self.hasLoadedWeather = true
                self.title = reading.temperatureText
                self.image = IconLibrary.symbolImage(named: reading.symbolName, pointSize: 14)
                WeatherSkyCache.shared.record(reading.sky)
            }
        }
        if box.install(task) {
            task.resume()
        }
    }
}
