import SwiftUI

enum Appearance: String, CaseIterable {
    case automatic, dark, light

    var title: String {
        switch self {
        case .automatic: "自動"
        case .dark: "ダーク"
        case .light: "ライト"
        }
    }

    var icon: String {
        switch self {
        case .automatic: "display"
        case .dark: "moon"
        case .light: "sun.max"
        }
    }

    var scheme: ColorScheme? {
        switch self {
        case .automatic: nil
        case .dark: .dark
        case .light: .light
        }
    }
}

/// Rosé Pine と Rosé Pine Dawn。画面見本と同じ役割ごとの色を使う。
struct Palette {
    let scheme: ColorScheme
    private func color(_ dark: Int, _ light: Int) -> Color {
        let value = scheme == .dark ? dark : light
        return Color(.sRGB, red: Double(value >> 16) / 255,
                     green: Double(value >> 8 & 255) / 255, blue: Double(value & 255) / 255)
    }

    var base: Color { color(0x191724, 0xfaf4ed) }
    var surface: Color { color(0x1f1d2e, 0xfffaf3) }
    var raised: Color { color(0x26233a, 0xf2e9e1) }
    var text: Color { color(0xe0def4, 0x464261) }
    var secondary: Color { color(0x908caa, 0x797593) }
    var accent: Color { color(0xebbcba, 0xb4637a) }
    var warning: Color { color(0xeb6f92, 0xb4637a) }
    var blue: Color { color(0x9ccfd8, 0x286983) }
    var purple: Color { color(0xc4a7e7, 0x907aa9) }
    var border: Color { color(0x403d52, 0xdfdad9) }
}
