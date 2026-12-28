@_exported import Foundation
import CoreLocation
@_spi(Resources) import SwiftUI

/// Tells the check that no weather came, and gives what the request fails with.
@MainActor private func unreachable() -> WeatherError {
    SideEffects.reached("WeatherService", "the request failed, because there is no weather service here")
    return .unknown
}

/// The service that gives the weather for a place.
public final class WeatherService: Sendable {
    /// The service apps share.
    public static let shared = WeatherService()

    public init() {}

    /// Every data set for a place: current conditions, forecasts, alerts and availability.
    public func weather(for location: CLLocation) async throws -> Weather {
        throw await unreachable()
    }

    /// One data set for a place, such as `.current` or `.hourly`.
    public func weather<T>(for location: CLLocation, including dataSet: WeatherQuery<T>) async throws -> T { throw await unreachable() }

    public func weather<T1, T2>(for location: CLLocation, including dataSet1: WeatherQuery<T1>,
                                _ dataSet2: WeatherQuery<T2>) async throws -> (T1, T2) { throw await unreachable() }

    public func weather<T1, T2, T3>(for location: CLLocation, including dataSet1: WeatherQuery<T1>,
                                    _ dataSet2: WeatherQuery<T2>, _ dataSet3: WeatherQuery<T3>) async throws -> (T1, T2, T3) { throw await unreachable() }

    public func weather<T1, T2, T3, T4>(for location: CLLocation, including dataSet1: WeatherQuery<T1>,
                                        _ dataSet2: WeatherQuery<T2>, _ dataSet3: WeatherQuery<T3>,
                                        _ dataSet4: WeatherQuery<T4>) async throws -> (T1, T2, T3, T4) { throw await unreachable() }

    public func weather<T1, T2, T3, T4, T5>(for location: CLLocation, including dataSet1: WeatherQuery<T1>,
                                            _ dataSet2: WeatherQuery<T2>, _ dataSet3: WeatherQuery<T3>,
                                            _ dataSet4: WeatherQuery<T4>, _ dataSet5: WeatherQuery<T5>) async throws -> (T1, T2, T3, T4, T5) { throw await unreachable() }

    public func weather<T1, T2, T3, T4, T5, T6>(for location: CLLocation, including dataSet1: WeatherQuery<T1>,
                                                _ dataSet2: WeatherQuery<T2>, _ dataSet3: WeatherQuery<T3>,
                                                _ dataSet4: WeatherQuery<T4>, _ dataSet5: WeatherQuery<T5>,
                                                _ dataSet6: WeatherQuery<T6>) async throws -> (T1, T2, T3, T4, T5, T6) { throw await unreachable() }

    /// The attribution apps must show beside the weather, from the same service.
    public var attribution: WeatherAttribution {
        get async throws { throw await unreachable() }
    }
}

/// What a weather request failed with.
public enum WeatherError: LocalizedError, Hashable, Sendable {
    /// The app isn't allowed to use the service.
    case permissionDenied
    /// The service couldn't be reached or answered with an error.
    case unknown

    public var errorDescription: String? {
        switch self {
        case .permissionDenied: return "The app isn't allowed to use the weather service."
        case .unknown: return "The weather service couldn't be reached."
        }
    }
    public var failureReason: String? { errorDescription }
}

/// A data set to ask the service for, typed by what it answers with.
public struct WeatherQuery<T>: Sendable {
    enum Kind: Hashable, Sendable {
        case current, minute, hourly, daily, alerts, availability
        case hourlyRange(Date, Date), dailyRange(Date, Date)
    }
    let kind: Kind
}

extension WeatherQuery where T == CurrentWeather {
    /// The weather now.
    public static var current: WeatherQuery<CurrentWeather> { WeatherQuery(kind: .current) }
}

extension WeatherQuery where T == Forecast<MinuteWeather>? {
    /// The next hour's precipitation, minute by minute, where the service has it.
    public static var minute: WeatherQuery<Forecast<MinuteWeather>?> { WeatherQuery(kind: .minute) }
}

extension WeatherQuery where T == Forecast<HourWeather> {
    /// The hourly forecast from now.
    public static var hourly: WeatherQuery<Forecast<HourWeather>> { WeatherQuery(kind: .hourly) }
    /// The hourly forecast between two dates.
    public static func hourly(startDate: Date, endDate: Date) -> WeatherQuery<Forecast<HourWeather>> {
        WeatherQuery(kind: .hourlyRange(startDate, endDate))
    }
}

extension WeatherQuery where T == Forecast<DayWeather> {
    /// The daily forecast from today.
    public static var daily: WeatherQuery<Forecast<DayWeather>> { WeatherQuery(kind: .daily) }
    /// The daily forecast between two dates.
    public static func daily(startDate: Date, endDate: Date) -> WeatherQuery<Forecast<DayWeather>> {
        WeatherQuery(kind: .dailyRange(startDate, endDate))
    }
}

extension WeatherQuery where T == [WeatherAlert]? {
    /// The severe-weather alerts for the place, where the service has them.
    public static var alerts: WeatherQuery<[WeatherAlert]?> { WeatherQuery(kind: .alerts) }
}

extension WeatherQuery where T == WeatherAvailability {
    /// Which data sets the service has for the place.
    public static var availability: WeatherQuery<WeatherAvailability> { WeatherQuery(kind: .availability) }
}
