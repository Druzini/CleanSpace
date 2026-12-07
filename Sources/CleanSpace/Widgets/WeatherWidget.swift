import SwiftUI

/// Weather from Open-Meteo (free, no API key). The city is geocoded once per change.
@MainActor
final class WeatherLoader: ObservableObject {
    struct Day: Hashable { let date: Date; let code: Int; let high: Double; let low: Double }
    struct Report { let place: String; let temperature: Double; let code: Int; let wind: Double; let days: [Day] }

    enum Phase { case idle, loading, loaded(Report), failed(String) }

    @Published private(set) var phase: Phase = .idle

    /// Shared across widgets and styles, so switching styles shows weather instantly.
    private static var cache: [String: (report: Report, at: Date)] = [:]

    func load(city: String, fahrenheit: Bool) async {
        let city = city.trimmingCharacters(in: .whitespaces)
        guard !city.isEmpty else { phase = .idle; return }
        let key = "\(city.lowercased())|\(fahrenheit)"
        if let hit = Self.cache[key] {
            phase = .loaded(hit.report)
            if Date().timeIntervalSince(hit.at) < 20 * 60 { return }
        }
        if case .loaded = phase {} else { phase = .loading }
        do {
            let place = try await geocode(city)
            let report = try await forecast(place, fahrenheit: fahrenheit)
            Self.cache[key] = (report, Date())
            phase = .loaded(report)
        } catch {
            phase = .failed(error is URLError ? "Can't reach the weather service." : "Couldn't find “\(city)”.")
        }
    }

    private struct GeoResponse: Decodable {
        struct Result: Decodable { let name: String; let latitude: Double; let longitude: Double }
        let results: [Result]?
    }

    private struct ForecastResponse: Decodable {
        struct Current: Decodable { let temperature_2m: Double; let weather_code: Int; let wind_speed_10m: Double }
        struct Daily: Decodable {
            let time: [String]
            let weather_code: [Int]
            let temperature_2m_max: [Double]
            let temperature_2m_min: [Double]
        }
        let current: Current
        let daily: Daily
    }

    private func geocode(_ city: String) async throws -> GeoResponse.Result {
        var c = URLComponents(string: "https://geocoding-api.open-meteo.com/v1/search")!
        c.queryItems = [.init(name: "name", value: city), .init(name: "count", value: "1")]
        let (data, _) = try await URLSession.shared.data(from: c.url!)
        guard let first = try JSONDecoder().decode(GeoResponse.self, from: data).results?.first else {
            throw CocoaError(.fileNoSuchFile)
        }
        return first
    }

    private func forecast(_ place: GeoResponse.Result, fahrenheit: Bool) async throws -> Report {
        var c = URLComponents(string: "https://api.open-meteo.com/v1/forecast")!
        c.queryItems = [
            .init(name: "latitude", value: String(place.latitude)),
            .init(name: "longitude", value: String(place.longitude)),
            .init(name: "current", value: "temperature_2m,weather_code,wind_speed_10m"),
            .init(name: "daily", value: "weather_code,temperature_2m_max,temperature_2m_min"),
            .init(name: "timezone", value: "auto"),
            .init(name: "forecast_days", value: "6"),
            .init(name: "temperature_unit", value: fahrenheit ? "fahrenheit" : "celsius"),
        ]
        let (data, _) = try await URLSession.shared.data(from: c.url!)
        let r = try JSONDecoder().decode(ForecastResponse.self, from: data)
        let parser = DateFormatter()
        parser.dateFormat = "yyyy-MM-dd"
        let days = r.daily.time.indices.compactMap { i -> Day? in
            guard let date = parser.date(from: r.daily.time[i]) else { return nil }
            return Day(date: date, code: r.daily.weather_code[i],
                       high: r.daily.temperature_2m_max[i], low: r.daily.temperature_2m_min[i])
        }
        return Report(place: place.name, temperature: r.current.temperature_2m,
                      code: r.current.weather_code, wind: r.current.wind_speed_10m, days: days)
    }
}

enum WeatherCode {
    /// WMO weather interpretation codes → SF Symbol + description.
    static func describe(_ code: Int) -> (symbol: String, text: String) {
        switch code {
        case 0: ("sun.max.fill", "Clear")
        case 1, 2: ("cloud.sun.fill", "Partly cloudy")
        case 3: ("cloud.fill", "Cloudy")
        case 45, 48: ("cloud.fog.fill", "Fog")
        case 51...57: ("cloud.drizzle.fill", "Drizzle")
        case 61...67: ("cloud.rain.fill", "Rain")
        case 71...77, 85, 86: ("cloud.snow.fill", "Snow")
        case 80...82: ("cloud.heavyrain.fill", "Showers")
        case 95...99: ("cloud.bolt.rain.fill", "Thunderstorm")
        default: ("cloud.fill", "—")
        }
    }
}

struct WeatherWidget: View {
    let widget: WidgetInstance
    @StateObject private var loader = WeatherLoader()

    private var city: String { widget.string("city") }
    private var fahrenheit: Bool { widget.string("units", "c") == "f" }

    var body: some View {
        Group {
            switch loader.phase {
            case .idle:
                if city.isEmpty {
                    WidgetEmptyState(symbol: "location", title: "Right-click ▸ Edit Widget to choose a city")
                } else {
                    placeholder("Loading…")
                }
            case .loading:
                ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
            case .failed(let message):
                placeholder(message)
            case .loaded(let report):
                loaded(report)
            }
        }
        .task(id: "\(city)|\(fahrenheit)") {
            while !Task.isCancelled {
                await loader.load(city: city, fahrenheit: fahrenheit)
                try? await Task.sleep(for: .seconds(30 * 60))
            }
        }
    }

    private func placeholder(_ text: String) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            WidgetHeader(title: "Weather", systemImage: "cloud.sun")
            Text(text).font(.callout).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private func loaded(_ r: WeatherLoader.Report) -> some View {
        let now = WeatherCode.describe(r.code)
        return VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 0) {
                    Text(r.place).font(.headline).lineLimit(1)
                    Text("\(Int(r.temperature.rounded()))°")
                        .font(.system(size: 46, weight: .light, design: .rounded))
                }
                Spacer()
                Image(systemName: now.symbol).symbolRenderingMode(.multicolor).font(.system(size: 30))
            }
            Text(now.text).font(.subheadline)
            if let today = r.days.first {
                Text("H:\(Int(today.high.rounded()))°  L:\(Int(today.low.rounded()))°")
                    .font(.caption).foregroundStyle(.secondary)
            }
            if widget.size.w >= 4 || widget.size.h >= 4 {
                Spacer(minLength: 4)
                forecast(Array(r.days.dropFirst().prefix(5)))
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private func forecast(_ days: [WeatherLoader.Day]) -> some View {
        HStack {
            ForEach(days, id: \.self) { day in
                VStack(spacing: 4) {
                    Text(day.date, format: .dateTime.weekday(.abbreviated)).font(.caption).foregroundStyle(.secondary)
                    Image(systemName: WeatherCode.describe(day.code).symbol).symbolRenderingMode(.multicolor)
                    Text("\(Int(day.high.rounded()))°").font(.caption.weight(.semibold))
                    Text("\(Int(day.low.rounded()))°").font(.caption).foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity)
            }
        }
    }
}
