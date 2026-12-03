import SwiftUI

/// Cold blue at 16 °C, through a soft periwinkle in the comfort range, to orange at 30 °C.
/// Used by the dial bars, the popover backdrop and the widget's gradient bar.
enum TemperaturePalette {
    struct RGB: Equatable {
        var r: Double, g: Double, b: Double

        func mix(_ other: RGB, _ t: Double) -> RGB {
            let t = min(1, max(0, t))
            return RGB(r: r + (other.r - r) * t, g: g + (other.g - g) * t, b: b + (other.b - b) * t)
        }
        var color: Color { Color(red: r, green: g, blue: b) }
    }

    private static let stops: [(Double, RGB)] = [
        (16.0, RGB(r: 0.16, g: 0.42, b: 1.00)),
        (19.5, RGB(r: 0.14, g: 0.70, b: 1.00)),
        (23.5, RGB(r: 0.58, g: 0.66, b: 0.96)),
        (26.5, RGB(r: 1.00, g: 0.68, b: 0.30)),
        (30.0, RGB(r: 1.00, g: 0.40, b: 0.20)),
    ]

    static func rgb(for temperature: Double) -> RGB {
        guard let first = stops.first, let last = stops.last else { return RGB(r: 0.5, g: 0.5, b: 0.5) }
        if temperature <= first.0 { return first.1 }
        if temperature >= last.0 { return last.1 }
        for (a, b) in zip(stops, stops.dropFirst()) where temperature <= b.0 {
            return a.1.mix(b.1, (temperature - a.0) / (b.0 - a.0))
        }
        return last.1
    }

    static func color(for temperature: Double) -> Color { rgb(for: temperature).color }

    /// The full scale as a left-to-right gradient.
    static var gradient: Gradient {
        let span = AppConfig.maxTemp - AppConfig.minTemp
        return Gradient(stops: stops.map { .init(color: $0.1.color, location: ($0.0 - AppConfig.minTemp) / span) })
    }

    static let jet = RGB(r: 0.05, g: 0.62, b: 1.00)
    static let off = RGB(r: 0.60, g: 0.62, b: 0.66)
}
