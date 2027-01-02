import Foundation
import Observation
import SwiftUI

/// A city chosen in Settings.
struct WeatherPlace: Codable, Hashable, Sendable {
    var name: String
    var latitude: Double
    var longitude: Double
}

struct Weather: Equatable, Sendable {
    var temperature: Double
    /// A WMO weather code, as listed in Open-Meteo's documentation.
    var code: Int
    var isDay: Bool
    /// The highest chance of rain today in percent, or nil when unknown.
    var rain: Int?

    /// Adding zero turns "-0" into "0".
    var degrees: String { String(format: "%.0f°", temperature.rounded() + 0) }
    var text: String { description.text }
    var symbol: String { description.symbol }

    private var description: (text: String, symbol: String) {
        switch code {
        case 0: (isDay ? "Sunny" : "Clear", isDay ? "sun.max.fill" : "moon.stars.fill")
        case 1: (isDay ? "Mostly sunny" : "Mostly clear", isDay ? "sun.max.fill" : "moon.stars.fill")
        case 2: ("Partly cloudy", isDay ? "cloud.sun.fill" : "cloud.moon.fill")
        case 3: ("Cloudy", "cloud.fill")
        case 45, 48: ("Fog", "cloud.fog.fill")
        case 51, 53, 55: ("Drizzle", "cloud.drizzle.fill")
        case 56, 57, 66, 67: ("Freezing rain", "cloud.sleet.fill")
        case 61: ("Light rain", "cloud.rain.fill")
        case 63: ("Rain", "cloud.rain.fill")
        case 65: ("Heavy rain", "cloud.heavyrain.fill")
        case 71: ("Light snow", "cloud.snow.fill")
        case 73, 77: ("Snow", "cloud.snow.fill")
        case 75: ("Heavy snow", "cloud.snow.fill")
        case 80, 81, 82: ("Showers", "cloud.heavyrain.fill")
        case 85, 86: ("Snow showers", "cloud.snow.fill")
        case 95, 96, 99: ("Thunderstorm", "cloud.bolt.rain.fill")
        default: ("Weather", "cloud.fill")
        }
    }

    static func forecast(for place: WeatherPlace, fahrenheit: Bool) -> URL? {
        // Two decimals are about a kilometre: enough for a city.
        URL(string: String(format: "https://api.open-meteo.com/v1/forecast?latitude=%.2f&longitude=%.2f", locale: Locale(identifier: "en_US_POSIX"), place.latitude, place.longitude)
            + "&current=temperature_2m,weather_code,is_day&daily=precipitation_probability_max&forecast_days=1&timezone=auto"
            + (fahrenheit ? "&temperature_unit=fahrenheit" : ""))
    }

    static func search(for city: String) -> URL? {
        var url = URLComponents(string: "https://geocoding-api.open-meteo.com/v1/search")
        url?.queryItems = [URLQueryItem(name: "name", value: city), URLQueryItem(name: "count", value: "5"),
                           URLQueryItem(name: "language", value: "en"), URLQueryItem(name: "format", value: "json")]
        return url?.url
    }

    /// Reads a forecast. Nil when the answer isn't one.
    static func parse(_ data: Data) -> Weather? {
        struct Answer: Decodable {
            struct Current: Decodable { var temperature_2m: Double; var weather_code: Int?; var is_day: Int? }
            struct Daily: Decodable { var precipitation_probability_max: [Double?]? }
            var current: Current
            var daily: Daily?
        }
        guard let answer = try? JSONDecoder().decode(Answer.self, from: data) else { return nil }
        let rain = (answer.daily?.precipitation_probability_max?.first ?? nil).map { Int($0) }
        return Weather(temperature: answer.current.temperature_2m, code: answer.current.weather_code ?? -1,
                       isDay: answer.current.is_day != 0, rain: rain)
    }

    /// Reads the cities found, such as "Pune, Maharashtra, India".
    static func places(_ data: Data) -> [WeatherPlace]? {
        struct Answer: Decodable {
            struct Place: Decodable { var name: String; var latitude: Double; var longitude: Double; var admin1: String?; var country: String? }
            var results: [Place]?
        }
        guard let answer = try? JSONDecoder().decode(Answer.self, from: data) else { return nil }
        return (answer.results ?? []).map { place in
            var parts: [String] = []
            for part in [place.name, place.admin1, place.country] {
                if let part, !part.isEmpty, !parts.contains(part) { parts.append(part) }
            }
            return WeatherPlace(name: parts.joined(separator: ", "), latitude: place.latitude, longitude: place.longitude)
        }
    }
}

/// The weather in one city that the person typed. It comes from Open-Meteo,
/// only while it's turned on and only while the notch is open. The request
/// holds the city's position and nothing about the person; the Mac's own
/// location is never read.
@MainActor
@Observable
final class WeatherService {
    static let shared = WeatherService()

    /// Nil while it's off, unknown, or too old to be useful.
    private(set) var now: Weather?
    private(set) var place: WeatherPlace?
    @ObservationIgnored private var request: URL?
    @ObservationIgnored private var received = Date.distantPast
    @ObservationIgnored private var asked = Date.distantPast
    private static let session: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 15
        return URLSession(configuration: configuration)
    }()

    private init() {
        place = Storage.load(WeatherPlace.self, from: "weather.json")
    }

    static var isOn: Bool { UserDefaults.standard.bool(forKey: SettingsKey.weather) }
    static var usesFahrenheit: Bool {
        switch UserDefaults.standard.string(forKey: SettingsKey.weatherUnit) {
        case "c": false
        case "f": true
        default: Locale.current.measurementSystem == .us
        }
    }

    func choose(_ place: WeatherPlace) {
        self.place = place
        Storage.save(place, to: "weather.json")
        update()
    }

    /// Asks for the weather while the notch is open.
    func whileVisible() async {
        while !Task.isCancelled {
            update()
            try? await Task.sleep(for: .seconds(60), tolerance: .seconds(10))
        }
    }

    /// Asks for the weather if it's on and what is shown is out of date.
    func update() {
        let new = Self.isOn ? place.flatMap { Weather.forecast(for: $0, fahrenheit: Self.usesFahrenheit) } : nil
        if new != request {
            (request, received, asked, now) = (new, .distantPast, .distantPast, nil)
        }
        guard let new, -received.timeIntervalSinceNow > 15 * 60, -asked.timeIntervalSinceNow > 60 else { return }
        if -received.timeIntervalSinceNow > 3 * 3600 { now = nil }
        asked = Date()
        Task {
            guard let weather = await Self.get(new).flatMap(Weather.parse), request == new else { return }
            received = Date()
            now = weather
        }
    }

    /// Cities with this name. Nil when the site couldn't be reached.
    static func find(_ city: String) async -> [WeatherPlace]? {
        guard let url = Weather.search(for: city) else { return nil }
        return await get(url).flatMap(Weather.places)
    }

    private static func get(_ url: URL) async -> Data? {
        guard let (data, response) = try? await session.data(from: url), (response as? HTTPURLResponse)?.statusCode == 200 else { return nil }
        return data
    }

    #if DEBUG
    func withSample(_ body: () -> Void) {
        let before = (now, place)
        (now, place) = (Weather(temperature: 24, code: 2, isDay: true, rain: 20), WeatherPlace(name: "Pune, Maharashtra, India", latitude: 18.52, longitude: 73.86))
        body()
        (now, place) = before
    }
    #endif
}

/// The temperature and the sky, in the open notch's header.
struct WeatherLabel: View {
    let weather: Weather
    var size: CGFloat = 11
    var detailed = false

    var body: some View {
        HStack(spacing: 5) {
            Image(systemName: weather.symbol)
                .symbolRenderingMode(.multicolor)
            Text(detailed ? "\(weather.degrees)  \(weather.text)" : weather.degrees)
                .monospacedDigit()
        }
        .font(.system(size: size, weight: .semibold, design: .rounded))
        .foregroundStyle(Theme.secondaryInk)
        .lineLimit(1)
        .help(help)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Weather: \(help)")
    }

    private var help: String {
        var parts = ["\(weather.degrees), \(weather.text.lowercased())"]
        if let rain = weather.rain { parts.append("\(rain)% chance of rain today") }
        if let place = WeatherService.shared.place { parts.append(place.name) }
        return parts.joined(separator: " · ")
    }
}
