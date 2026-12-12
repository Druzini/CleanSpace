import SwiftUI
import CoreLocation

// Weather from Open-Meteo (free, no API key).
//
// Where: a city the user typed, or "automatic", which is where the Mac is. The
// first automatic widget asks for Location Services; until that's allowed (or if
// it's declined) the city of the Mac's time zone stands in.

/// Where the weather is for. An empty city means automatic.
enum WeatherSource: Hashable {
    case automatic
    case city(String)

    init(city: String) {
        let trimmed = city.trimmingCharacters(in: .whitespaces)
        self = trimmed.isEmpty ? .automatic : .city(trimmed)
    }

    var key: String {
        switch self {
        case .automatic: "auto"
        case .city(let name): "city:" + name.lowercased()
        }
    }
}

enum WeatherUnits {
    /// The widget's setting, or the Mac's measurement system when it hasn't been set.
    static func fahrenheit(setting: String) -> Bool {
        switch setting {
        case "f": true
        case "c": false
        default: Locale.current.measurementSystem == .us
        }
    }
}

enum WeatherLocator {
    /// A city to look up from a time zone, e.g. "America/New_York" → "New York".
    /// Nil for zones that aren't places ("UTC", "Etc/GMT+2").
    static func city(fromTimeZone id: String) -> String? {
        let parts = id.split(separator: "/")
        guard parts.count >= 2, let first = parts.first, first != "Etc" else { return nil }
        let name = parts.last!.replacingOccurrences(of: "_", with: " ")
        return name.isEmpty ? nil : name
    }
}

struct WeatherReport: Equatable {
    struct Hour: Hashable { let date: Date; let temperature: Double; let code: Int; let isDay: Bool; let rain: Int }
    struct Day: Hashable { let date: Date; let code: Int; let high: Double; let low: Double; let rain: Int }

    var place: String
    var isCurrentLocation = false
    let temperature: Double
    let feelsLike: Double
    let code: Int
    let isDay: Bool
    let wind: Double
    let humidity: Int
    let hours: [Hour]
    let days: [Day]
    let fahrenheit: Bool
    var fetched = Date()

    var today: Day? { days.first }
}

/// Parses Open-Meteo's forecast JSON. Pure, so it's tested with a recorded response.
enum WeatherParser {
    private struct Response: Decodable {
        struct Current: Decodable {
            let temperature_2m: Double
            let apparent_temperature: Double
            let weather_code: Int
            let wind_speed_10m: Double
            let relative_humidity_2m: Double
            let is_day: Int
        }
        struct Hourly: Decodable {
            let time: [String]
            let temperature_2m: [Double]
            let weather_code: [Int]
            let precipitation_probability: [Int?]
            let is_day: [Int]
        }
        struct Daily: Decodable {
            let time: [String]
            let weather_code: [Int]
            let temperature_2m_max: [Double]
            let temperature_2m_min: [Double]
            let precipitation_probability_max: [Int?]
        }
        let utc_offset_seconds: Int
        let current: Current
        let hourly: Hourly
        let daily: Daily
    }

    static func parse(_ data: Data, place: String, fahrenheit: Bool, now: Date = Date(), hours: Int = 12) throws -> WeatherReport {
        let r = try JSONDecoder().decode(Response.self, from: data)
        let zone = TimeZone(secondsFromGMT: r.utc_offset_seconds) ?? .current
        let hourParser = DateFormatter()
        hourParser.locale = Locale(identifier: "en_US_POSIX")
        hourParser.timeZone = zone
        hourParser.dateFormat = "yyyy-MM-dd'T'HH:mm"
        let dayParser = DateFormatter()
        dayParser.locale = Locale(identifier: "en_US_POSIX")
        dayParser.timeZone = zone
        dayParser.dateFormat = "yyyy-MM-dd"

        let h = r.hourly
        let count = [h.time.count, h.temperature_2m.count, h.weather_code.count, h.precipitation_probability.count, h.is_day.count].min() ?? 0
        let upcoming = (0..<count).compactMap { i -> WeatherReport.Hour? in
            guard let date = hourParser.date(from: h.time[i]),
                  date > now.addingTimeInterval(-3600) else { return nil }   // the current hour onwards
            return .init(date: date, temperature: h.temperature_2m[i], code: h.weather_code[i],
                         isDay: h.is_day[i] == 1, rain: h.precipitation_probability[i] ?? 0)
        }

        let d = r.daily
        let dayCount = [d.time.count, d.weather_code.count, d.temperature_2m_max.count, d.temperature_2m_min.count].min() ?? 0
        let days = (0..<dayCount).compactMap { i -> WeatherReport.Day? in
            guard let date = dayParser.date(from: d.time[i]) else { return nil }
            let rain = i < d.precipitation_probability_max.count ? d.precipitation_probability_max[i] ?? 0 : 0
            return .init(date: date, code: d.weather_code[i], high: d.temperature_2m_max[i], low: d.temperature_2m_min[i], rain: rain)
        }

        let c = r.current
        return WeatherReport(place: place, temperature: c.temperature_2m, feelsLike: c.apparent_temperature,
                             code: c.weather_code, isDay: c.is_day == 1, wind: c.wind_speed_10m,
                             humidity: Int(c.relative_humidity_2m.rounded()),
                             hours: Array(upcoming.prefix(hours)), days: days, fahrenheit: fahrenheit, fetched: now)
    }
}

/// One-shot Location Services lookups, shared by all weather widgets.
@MainActor
final class LocationProvider: NSObject, ObservableObject, CLLocationManagerDelegate {
    static let shared = LocationProvider()

    @Published private(set) var status: CLAuthorizationStatus
    private let manager = CLLocationManager()
    private var waiting: [CheckedContinuation<CLLocation?, Never>] = []

    override init() {
        status = manager.authorizationStatus
        super.init()
        manager.delegate = self
        manager.desiredAccuracy = kCLLocationAccuracyHundredMeters
    }

    var isAuthorized: Bool { status == .authorizedAlways || status == .authorized }
    var canAsk: Bool { status == .notDetermined }

    /// Asks the first time a widget needs the location; macOS shows its prompt once.
    /// Only in the real app, never in tools, tests or snapshots.
    func askIfNeeded() {
        guard canAsk, !asked, Bundle.main.bundleURL.pathExtension == "app",
              AppEnvironment.supportDirectory == AppEnvironment.userSupportDirectory else { return }
        asked = true
        Task {
            // macOS puts its prompt on the Space in front once, and over a full-screen app
            // it gets lost there for good. Wait for the desktop.
            while FullScreenDetector.frontAppIsFullScreen() { try? await Task.sleep(for: .seconds(2)) }
            if canAsk { prompt() }
        }
    }

    private func prompt() {
        Log.app.notice("location access: asking")
        NSApp.activate(ignoringOtherApps: true)
        manager.requestWhenInUseAuthorization()
    }
    private var asked = false

    /// Shows macOS's location prompt (or Settings, when it was declined before).
    func requestAccess() {
        if status == .notDetermined {
            let again = asked
            asked = true
            prompt()
            // Asked before and still no answer: that prompt may be lost, so Settings is the sure way.
            if again { openSettings() }
        } else {
            openSettings()
        }
    }

    private func openSettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_LocationServices") {
            NSWorkspace.shared.open(url)
        }
    }

    /// The current location, or nil without permission or after 10 seconds.
    func current() async -> CLLocation? {
        guard isAuthorized else { return nil }
        if let recent = manager.location, recent.timestamp.timeIntervalSinceNow > -15 * 60 { return recent }
        return await withCheckedContinuation { continuation in
            waiting.append(continuation)
            if waiting.count == 1 { manager.requestLocation() }
            Task { [weak self] in
                try? await Task.sleep(for: .seconds(10))
                self?.finish(nil)
            }
        }
    }

    private func finish(_ location: CLLocation?) {
        let pending = waiting
        waiting = []
        pending.forEach { $0.resume(returning: location) }
    }

    nonisolated func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        let status = manager.authorizationStatus
        MainActor.assumeIsolated {
            if self.status != status { Log.app.notice("location access: \(status.rawValue)") }
            self.status = status
        }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        let last = locations.last
        MainActor.assumeIsolated { self.finish(last) }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        MainActor.assumeIsolated { self.finish(nil) }
    }
}

@MainActor
final class WeatherLoader: ObservableObject {
    enum Failure: Error, Equatable {
        case offline
        case notFound(String)
        case noLocation
    }

    enum Phase: Equatable {
        case loading
        case loaded(WeatherReport)
        case failed(Failure)
    }

    @Published private(set) var phase: Phase = .loading
    /// The last refresh failed; `phase` still shows the previous report.
    @Published private(set) var isStale = false

    /// Shared across widgets and styles, so switching styles shows weather instantly.
    private static var cache: [String: WeatherReport] = [:]
    nonisolated private static let freshFor: TimeInterval = 20 * 60

    /// Snapshots and previews: a fixed report, no network.
    static func seed(_ report: WeatherReport, source: WeatherSource) {
        cache[cacheKey(source, report.fahrenheit)] = report
    }

    private static func cacheKey(_ source: WeatherSource, _ fahrenheit: Bool) -> String {
        "\(source.key)|\(fahrenheit)"
    }

    /// A stand-in for the time zone's city isn't good enough once the real location is allowed.
    nonisolated static func isFresh(_ report: WeatherReport, for source: WeatherSource, locationAllowed: Bool, now: Date = Date()) -> Bool {
        if source == .automatic, locationAllowed, !report.isCurrentLocation { return false }
        return now.timeIntervalSince(report.fetched) < freshFor
    }

    func load(_ source: WeatherSource, fahrenheit: Bool) async {
        let key = Self.cacheKey(source, fahrenheit)
        if let hit = Self.cache[key] {
            phase = .loaded(hit)
            if Self.isFresh(hit, for: source, locationAllowed: LocationProvider.shared.isAuthorized) { isStale = false; return }
        } else {
            phase = .loading
        }
        do {
            let place = try await resolve(source)
            var report = try await forecast(place, fahrenheit: fahrenheit)
            report.isCurrentLocation = place.isCurrent
            Self.cache[key] = report
            phase = .loaded(report)
            isStale = false
        } catch let failure as Failure {
            show(failure, cached: Self.cache[key] != nil)
        } catch {
            show(.offline, cached: Self.cache[key] != nil)
        }
    }

    private func show(_ failure: Failure, cached: Bool) {
        if cached, failure == .offline { isStale = true } else { phase = .failed(failure) }
    }

    struct Place { let name: String; let latitude: Double; let longitude: Double; var isCurrent = false }

    private func resolve(_ source: WeatherSource) async throws -> Place {
        switch source {
        case .city(let name):
            return try await geocode(name)
        case .automatic:
            let location = LocationProvider.shared
            if location.isAuthorized, let here = await location.current() {
                let found = try? await CLGeocoder().reverseGeocodeLocation(here).first
                // About a kilometre: as fine as a forecast gets, and no more than the service needs.
                func rounded(_ v: Double) -> Double { (v * 100).rounded() / 100 }
                return Place(name: found?.locality ?? found?.name ?? "My Location", latitude: rounded(here.coordinate.latitude),
                             longitude: rounded(here.coordinate.longitude), isCurrent: true)
            }
            guard let city = WeatherLocator.city(fromTimeZone: TimeZone.current.identifier) else { throw Failure.noLocation }
            return try await geocode(city)
        }
    }

    private struct GeoResponse: Decodable {
        struct Result: Decodable { let name: String; let latitude: Double; let longitude: Double }
        let results: [Result]?
    }

    private func geocode(_ city: String) async throws -> Place {
        var c = URLComponents(string: "https://geocoding-api.open-meteo.com/v1/search")!
        c.queryItems = [.init(name: "name", value: city), .init(name: "count", value: "1")]
        let data: Data
        do { (data, _) = try await URLSession.shared.data(from: c.url!) } catch { throw Failure.offline }
        guard let first = try? JSONDecoder().decode(GeoResponse.self, from: data).results?.first else {
            throw Failure.notFound(city)
        }
        return Place(name: first.name, latitude: first.latitude, longitude: first.longitude)
    }

    private func forecast(_ place: Place, fahrenheit: Bool) async throws -> WeatherReport {
        var c = URLComponents(string: "https://api.open-meteo.com/v1/forecast")!
        c.queryItems = [
            .init(name: "latitude", value: String(place.latitude)),
            .init(name: "longitude", value: String(place.longitude)),
            .init(name: "current", value: "temperature_2m,apparent_temperature,weather_code,wind_speed_10m,relative_humidity_2m,is_day"),
            .init(name: "hourly", value: "temperature_2m,weather_code,precipitation_probability,is_day"),
            .init(name: "daily", value: "weather_code,temperature_2m_max,temperature_2m_min,precipitation_probability_max"),
            .init(name: "timezone", value: "auto"),
            .init(name: "forecast_days", value: "7"),
            .init(name: "temperature_unit", value: fahrenheit ? "fahrenheit" : "celsius"),
        ]
        let data: Data
        do { (data, _) = try await URLSession.shared.data(from: c.url!) } catch { throw Failure.offline }
        do { return try WeatherParser.parse(data, place: place.name, fahrenheit: fahrenheit) } catch { throw Failure.offline }
    }
}

enum WeatherCode {
    /// WMO weather interpretation codes → SF Symbol (night versions where they exist) + description.
    static func describe(_ code: Int, isDay: Bool = true) -> (symbol: String, text: String) {
        switch code {
        case 0: (isDay ? "sun.max.fill" : "moon.stars.fill", "Clear")
        case 1: (isDay ? "sun.max.fill" : "moon.stars.fill", "Mostly clear")
        case 2: (isDay ? "cloud.sun.fill" : "cloud.moon.fill", "Partly cloudy")
        case 3: ("cloud.fill", "Cloudy")
        case 45, 48: ("cloud.fog.fill", "Fog")
        case 51...57: ("cloud.drizzle.fill", "Drizzle")
        case 61...67: (isDay ? "cloud.rain.fill" : "cloud.moon.rain.fill", "Rain")
        case 71...77, 85, 86: ("cloud.snow.fill", "Snow")
        case 80...82: ("cloud.heavyrain.fill", "Showers")
        case 95...99: ("cloud.bolt.rain.fill", "Thunderstorm")
        default: ("cloud.fill", "—")
        }
    }
}

/// The sky behind the Weather widget: what it looks like outside right now.
enum WeatherSky: String {
    case clearDay, clearNight, cloudyDay, cloudyNight, rain, storm, snow, fog

    init(code: Int, isDay: Bool) {
        switch code {
        case 0, 1, 2: self = isDay ? .clearDay : .clearNight
        case 3: self = isDay ? .cloudyDay : .cloudyNight
        case 45, 48: self = .fog
        case 51...67, 80...82: self = .rain
        case 71...77, 85, 86: self = .snow
        case 95...99: self = .storm
        default: self = isDay ? .cloudyDay : .cloudyNight
        }
    }

    var colors: [Color] {
        func c(_ hex: String) -> Color { Color(hex: hex)! }
        switch self {
        case .clearDay: return [c("#2D7FE0"), c("#5FB1F5")]
        case .clearNight: return [c("#0B1736"), c("#28376B")]
        case .cloudyDay: return [c("#5B7896"), c("#8EA6BE")]
        case .cloudyNight: return [c("#1C2533"), c("#3B4758")]
        case .rain: return [c("#3A4D63"), c("#5F7489")]
        case .storm: return [c("#231E3D"), c("#4A3F6B")]
        case .snow: return [c("#6F88A6"), c("#AEBFD3")]
        case .fog: return [c("#6B7480"), c("#9AA3AD")]
        }
    }
}

/// Colors for a temperature, cold blue to hot red (thresholds in °C).
enum TemperatureColor {
    static func color(_ value: Double, fahrenheit: Bool) -> Color {
        let c = fahrenheit ? (value - 32) * 5 / 9 : value
        switch c {
        case ..<0: return Color(red: 0.45, green: 0.65, blue: 1.0)
        case ..<10: return Color(red: 0.35, green: 0.80, blue: 0.95)
        case ..<18: return Color(red: 0.45, green: 0.85, blue: 0.55)
        case ..<25: return Color(red: 0.98, green: 0.82, blue: 0.30)
        case ..<32: return Color(red: 1.0, green: 0.60, blue: 0.25)
        default: return Color(red: 1.0, green: 0.38, blue: 0.30)
        }
    }

    /// Where a day's low and high sit on the week's range, as fractions 0...1.
    static func span(low: Double, high: Double, weekLow: Double, weekHigh: Double) -> ClosedRange<Double> {
        let width = max(weekHigh - weekLow, 1)
        let a = min(max((low - weekLow) / width, 0), 1)
        let b = min(max((high - weekLow) / width, 0), 1)
        return min(a, b)...max(a, b)
    }
}

// MARK: - Widget

struct WeatherWidget: View {
    let widget: WidgetInstance
    @StateObject private var loader = WeatherLoader()
    @ObservedObject private var location = LocationProvider.shared
    @Environment(\.nativeLook) private var native

    private var source: WeatherSource { WeatherSource(city: widget.string("city")) }
    private var fahrenheit: Bool { WeatherUnits.fahrenheit(setting: widget.string("units")) }

    var body: some View {
        Group {
            switch loader.phase {
            case .loading where native:
                WeatherNative(report: .sample(fahrenheit: fahrenheit), size: widget.size.design).redacted(reason: .placeholder)
            case .loading:
                WeatherContent(report: .sample(fahrenheit: fahrenheit), size: widget.size.design, stale: false)
                    .redacted(reason: .placeholder)
            case .failed(let failure):
                WeatherFailureView(failure: failure,
                                   retry: { Task { await loader.load(source, fahrenheit: fahrenheit) } },
                                   useLocation: { location.requestAccess() })
            case .loaded(let report) where native:
                WeatherNative(report: report, size: widget.size.design,
                              useLocation: source == .automatic && !location.isAuthorized ? { location.requestAccess() } : nil)
            case .loaded(let report):
                WeatherContent(report: report, size: widget.size.design, stale: loader.isStale,
                               locationHint: source == .automatic && !location.isAuthorized ? { location.requestAccess() } : nil)
            }
        }
        // Reload on a new place, units or a location grant; then every 30 minutes.
        .task(id: "\(source.key)|\(fahrenheit)|\(location.isAuthorized)") {
            if source == .automatic { location.askIfNeeded() }
            while !Task.isCancelled {
                await loader.load(source, fahrenheit: fahrenheit)
                // Allowed but not found yet (Wi-Fi still waking up): try again soon.
                var missing = false
                if case .loaded(let r) = loader.phase { missing = source == .automatic && location.isAuthorized && !r.isCurrentLocation }
                try? await Task.sleep(for: .seconds(missing ? 60 : 30 * 60))
            }
        }
    }

}

/// Edit Widget: what "automatic" follows right now, and the way to fix it.
struct WeatherLocationNote: View {
    @ObservedObject private var location = LocationProvider.shared

    var body: some View {
        Text(location.isAuthorized ? "Leave empty to follow your location."
             : "Leave empty to follow your location. Location access is off, so your time zone's city is shown.")
            .font(.caption).foregroundStyle(.secondary)
        if !location.isAuthorized { Button("Use My Location…") { location.requestAccess() } }
    }
}

/// What the widget shows when there's no weather to show.
struct WeatherFailureView: View {
    let failure: WeatherLoader.Failure
    let retry: () -> Void
    let useLocation: () -> Void

    var body: some View {
        switch failure {
        case .offline:
            M3EmptyState(symbol: "wifi.exclamationmark", title: "Can't reach the weather service.",
                         actionTitle: "Try again", action: retry)
        case .notFound(let city):
            M3EmptyState(symbol: "mappin.slash", title: "Couldn't find “\(city)”. Right-click ▸ Edit Widget to fix the city.")
        case .noLocation:
            M3EmptyState(symbol: "location.fill", title: "Use your location, or right-click ▸ Edit Widget to choose a city.",
                         actionTitle: "Use my location", action: useLocation)
        }
    }
}

/// The loaded widget, laid out for its size. Also used for snapshots and the loading skeleton.
/// Material look: the condition in a cookie, a big bold temperature, hours and days
/// as connected pills. On the sky backdrop everything turns white on frosted tints.
struct WeatherContent: View {
    let report: WeatherReport
    let size: WidgetSize
    var stale = false
    var locationHint: (() -> Void)? = nil
    @Environment(\.widgetTheme) private var theme

    private var now: (symbol: String, text: String) { WeatherCode.describe(report.code, isDay: report.isDay) }
    private var onSky: Bool { theme.hasBackdrop }
    private var ink: Color { onSky ? .white : theme.m3.onSurface }
    private var soft: Color { onSky ? .white.opacity(0.78) : theme.m3.onSurfaceVariant }
    private func tile(_ strong: Bool = false) -> Color {
        onSky ? .white.opacity(strong ? 0.26 : 0.15) : (strong ? theme.m3.primaryContainer : theme.m3.surfaceContainerHighest)
    }

    var body: some View {
        Group {
            if size.w >= 4 && size.h >= 4 {
                large
            } else if size.w >= 4 {
                medium
            } else if size.h >= 4 {
                tall
            } else {
                small
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .widgetBackdrop(sky)
    }

    private var sky: WidgetBackdrop {
        let sky = WeatherSky(code: report.code, isDay: report.isDay)
        return .gradient("sky-" + sky.rawValue, sky.colors)
    }

    // 2×2: the condition in a cookie, the temperature, high and low.
    private var small: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .top) {
                temperature(48)
                Spacer(minLength: 0)
                condition(40)
            }
            Spacer(minLength: 0)
            placeLine
            highLow
        }
    }

    // 2×4: current on top, the next hours as a column.
    private var tall: some View {
        VStack(alignment: .leading, spacing: 8) {
            placeLine
            HStack(alignment: .top) {
                temperature(46)
                Spacer(minLength: 0)
                condition(36)
            }
            highLow
            Spacer(minLength: 0)
            VStack(spacing: 2) {
                let hours = Array(report.hours.prefix(4))
                ForEach(Array(hours.enumerated()), id: \.offset) { i, hour in
                    HStack {
                        Text(i == 0 ? "Now" : hour.date.formatted(.dateTime.hour(.twoDigits(amPM: .abbreviated))))
                            .font(theme.type.label(11, .semibold)).foregroundStyle(soft)
                        Spacer(minLength: 2)
                        Image(systemName: WeatherCode.describe(hour.code, isDay: hour.isDay).symbol)
                            .symbolRenderingMode(.multicolor).font(.system(size: 13))
                        Text("\(Int(hour.temperature.rounded()))°").font(theme.type.label(12, .bold)).foregroundStyle(ink)
                            .frame(width: 30, alignment: .trailing)
                    }
                    .padding(.horizontal, 10).padding(.vertical, 6)
                    .background(UnevenRoundedRectangle(cornerRadii: .connected(first: i == 0, last: i == hours.count - 1, big: 14), style: .continuous)
                        .fill(tile()))
                }
            }
        }
    }

    // 4×2: current on the left, the next hours as connected pills.
    private var medium: some View {
        HStack(alignment: .top, spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                placeLine
                Spacer(minLength: 0)
                HStack(alignment: .center, spacing: 8) {
                    temperature(48)
                    condition(34)
                }
                highLow
            }
            .frame(width: 128, alignment: .leading)
            hourly(count: 4)
                .frame(maxHeight: .infinity, alignment: .bottom)
        }
    }

    // 4×4: current, the next hours, and the week as a connected list.
    private var large: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 0) {
                    placeLine
                    temperature(52)
                    highLow
                }
                Spacer()
                VStack(alignment: .trailing, spacing: 4) {
                    condition(58)
                    Text(now.text).font(theme.type.label(13)).foregroundStyle(ink).lineLimit(1)
                }
            }
            hourly(count: 6)
            daily
        }
    }

    private func condition(_ size: CGFloat) -> some View {
        Image(systemName: now.symbol)
            .symbolRenderingMode(.multicolor)
            .font(.system(size: size * 0.5))
            .frame(width: size, height: size)
            .background(ExpressiveShape(kind: report.isDay ? .sunny : .cookie6).fill(tile(true)))
    }

    private var placeLine: some View {
        HStack(spacing: 4) {
            if report.isCurrentLocation {
                Image(systemName: "location.fill").font(.system(size: 9, weight: .bold)).foregroundStyle(soft)
            }
            Text(report.place).font(theme.type.label(13)).foregroundStyle(ink).lineLimit(1)
            if !report.isCurrentLocation, let locationHint {
                Button(action: locationHint) {
                    Image(systemName: "location").font(.system(size: 10, weight: .bold))
                }
                .buttonStyle(.plain)
                .foregroundStyle(soft)
                .help("Use my precise location")
            }
            if stale {
                Image(systemName: "wifi.slash").font(.system(size: 9)).foregroundStyle(soft)
                    .help("Offline. Updated \(report.fetched.formatted(.relative(presentation: .named)))")
            }
        }
    }

    private func temperature(_ size: CGFloat) -> some View {
        Text("\(Int(report.temperature.rounded()))°")
            .font(theme.type.display(size, .bold))
            .foregroundStyle(onSky ? .white : theme.m3.primary)
            .neonGlow(onSky ? .white : theme.m3.primary, radius: 4)
            .lineLimit(1)
            .minimumScaleFactor(0.6)
    }

    private var highLow: some View {
        Group {
            if let today = report.today {
                HStack(spacing: 6) {
                    Label("\(Int(today.high.rounded()))°", systemImage: "arrow.up")
                    Label("\(Int(today.low.rounded()))°", systemImage: "arrow.down")
                }
                .labelStyle(TightLabel())
            } else {
                Text("Feels like \(Int(report.feelsLike.rounded()))°")
            }
        }
        .font(theme.type.label(12, .semibold)).foregroundStyle(soft).lineLimit(1)
    }

    private func hourly(count: Int) -> some View {
        let hours = Array(report.hours.prefix(count))
        return HStack(spacing: 3) {
            ForEach(Array(hours.enumerated()), id: \.offset) { index, hour in
                VStack(spacing: 4) {
                    Text(index == 0 ? "Now" : hour.date.formatted(.dateTime.hour(.twoDigits(amPM: .abbreviated))))
                        .font(theme.type.label(10, .semibold)).foregroundStyle(soft).lineLimit(1)
                    Image(systemName: WeatherCode.describe(hour.code, isDay: hour.isDay).symbol)
                        .symbolRenderingMode(.multicolor).font(.system(size: 15)).frame(height: 18)
                    Text("\(Int(hour.temperature.rounded()))°").font(theme.type.label(13, .bold)).foregroundStyle(ink)
                    Text(hour.rain >= 30 ? "\(hour.rain)%" : " ")
                        .font(theme.type.label(9, .bold)).foregroundStyle(onSky ? Color(hex: "#BFE6FF")! : theme.m3.tertiary)
                }
                .padding(.vertical, 7)
                .frame(maxWidth: .infinity)
                .background(UnevenRoundedRectangle(cornerRadii: RectangleCornerRadii(
                    topLeading: index == 0 ? 16 : 5, bottomLeading: index == 0 ? 16 : 5,
                    bottomTrailing: index == hours.count - 1 ? 16 : 5, topTrailing: index == hours.count - 1 ? 16 : 5), style: .continuous)
                    .fill(index == 0 ? tile(true) : tile()))
            }
        }
    }

    private var daily: some View {
        let days = Array(report.days.prefix(5))
        let weekLow = days.map(\.low).min() ?? 0
        let weekHigh = days.map(\.high).max() ?? 1
        return VStack(spacing: 2) {
            ForEach(Array(days.enumerated()), id: \.offset) { index, day in
                HStack(spacing: 8) {
                    Text(index == 0 ? "Today" : day.date.formatted(.dateTime.weekday(.abbreviated)))
                        .font(theme.type.label(12, index == 0 ? .bold : .semibold)).foregroundStyle(ink)
                        .frame(width: 42, alignment: .leading)
                    Image(systemName: WeatherCode.describe(day.code).symbol).symbolRenderingMode(.multicolor)
                        .font(.system(size: 13)).frame(width: 22)
                    Text("\(Int(day.low.rounded()))°").font(theme.type.label(12, .medium)).foregroundStyle(soft)
                        .frame(width: 28, alignment: .trailing)
                    RangeBar(span: TemperatureColor.span(low: day.low, high: day.high, weekLow: weekLow, weekHigh: weekHigh),
                             colors: [TemperatureColor.color(day.low, fahrenheit: report.fahrenheit),
                                      TemperatureColor.color(day.high, fahrenheit: report.fahrenheit)],
                             track: onSky ? .white.opacity(0.18) : theme.m3.surfaceContainerHigh,
                             marker: index == 0 ? TemperatureColor.span(low: report.temperature, high: report.temperature,
                                                                        weekLow: weekLow, weekHigh: weekHigh).lowerBound : nil)
                    Text("\(Int(day.high.rounded()))°").font(theme.type.label(12, .bold)).foregroundStyle(ink)
                        .frame(width: 28, alignment: .trailing)
                }
                .padding(.horizontal, 10).padding(.vertical, 5)
                .background(UnevenRoundedRectangle(cornerRadii: .connected(first: index == 0, last: index == days.count - 1, big: 14), style: .continuous)
                    .fill(tile()))
            }
        }
    }
}

private struct TightLabel: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 1) { configuration.icon.font(.system(size: 9, weight: .heavy)); configuration.title }
    }
}

/// A day's low-to-high on the week's scale, as a thick Material pill.
private struct RangeBar: View {
    let span: ClosedRange<Double>
    let colors: [Color]
    var track: Color = .primary.opacity(0.12)
    var marker: Double? = nil

    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width
            ZStack(alignment: .leading) {
                Capsule().fill(track)
                Capsule()
                    .fill(LinearGradient(colors: colors, startPoint: .leading, endPoint: .trailing))
                    .frame(width: max(8, (span.upperBound - span.lowerBound) * w))
                    .offset(x: span.lowerBound * w)
                if let marker {
                    Circle().fill(.white).frame(width: 8, height: 8)
                        .overlay(Circle().stroke(.black.opacity(0.25), lineWidth: 0.5))
                        .offset(x: min(max(marker * w - 4, 0), w - 8))
                }
            }
        }
        .frame(height: 8)
    }
}

extension WeatherReport {
    /// Stand-in content for the loading skeleton and snapshots.
    static func sample(fahrenheit: Bool = false, place: String = "Tel Aviv", now: Date = Date()) -> WeatherReport {
        let f = { (c: Double) in fahrenheit ? c * 9 / 5 + 32 : c }
        let start = Calendar.current.dateInterval(of: .hour, for: now)?.start ?? now
        let temps: [Double] = [24, 25, 26, 26, 25, 23, 22, 21, 20, 19, 19, 18]
        let codes = [1, 1, 2, 2, 3, 61, 61, 3, 2, 0, 0, 0]
        let hours = temps.indices.map { i in
            let date = start.addingTimeInterval(Double(i) * 3600)
            let hour = Calendar.current.component(.hour, from: date)
            return Hour(date: date, temperature: f(temps[i]), code: codes[i], isDay: (6..<19).contains(hour),
                        rain: [0, 0, 10, 20, 40, 70, 60, 30, 10, 0, 0, 0][i])
        }
        let highs: [Double] = [27, 25, 22, 24, 28, 30, 29]
        let lows: [Double] = [18, 17, 15, 16, 19, 21, 20]
        let dayCodes = [2, 61, 80, 3, 1, 0, 0]
        let rains = [20, 70, 80, 30, 0, 0, 10]
        let today = Calendar.current.startOfDay(for: now)
        let days = highs.indices.map { i in
            Day(date: today.addingTimeInterval(Double(i) * 86_400), code: dayCodes[i], high: f(highs[i]), low: f(lows[i]), rain: rains[i])
        }
        return WeatherReport(place: place, temperature: f(24), feelsLike: f(25), code: 1, isDay: hours[0].isDay, wind: 12,
                             humidity: 58, hours: hours, days: days, fahrenheit: fahrenheit, fetched: now)
    }
}
