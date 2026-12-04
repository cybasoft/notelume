import AppKit
import SwiftUI

extension NSColor {
    /// `#RRGGBB` or `#RRGGBBAA` (sRGB).
    convenience init?(hex: String?) {
        guard var s = hex?.trimmingCharacters(in: .whitespaces), s.hasPrefix("#") else { return nil }
        s.removeFirst()
        guard s.count == 6 || s.count == 8, let v = UInt64(s, radix: 16) else { return nil }
        let hasAlpha = s.count == 8
        let r = CGFloat((v >> (hasAlpha ? 24 : 16)) & 0xFF) / 255
        let g = CGFloat((v >> (hasAlpha ? 16 : 8)) & 0xFF) / 255
        let b = CGFloat((v >> (hasAlpha ? 8 : 0)) & 0xFF) / 255
        let a = hasAlpha ? CGFloat(v & 0xFF) / 255 : 1
        self.init(srgbRed: r, green: g, blue: b, alpha: a)
    }

    var hexString: String {
        let c = usingColorSpace(.sRGB) ?? self
        return String(format: "#%02X%02X%02X", Int(round(c.redComponent * 255)), Int(round(c.greenComponent * 255)), Int(round(c.blueComponent * 255)))
    }

    /// Perceived brightness 0…1.
    var luminance: CGFloat {
        let c = usingColorSpace(.sRGB) ?? self
        return 0.299 * c.redComponent + 0.587 * c.greenComponent + 0.114 * c.blueComponent
    }

    /// Black or white, whichever reads better on this color.
    var readableForeground: NSColor {
        NSColor.black.contrast(with: self) >= NSColor.white.contrast(with: self) ? .black : .white
    }

    /// WCAG relative luminance.
    var relativeLuminance: CGFloat {
        let c = usingColorSpace(.sRGB) ?? self
        func linear(_ v: CGFloat) -> CGFloat { v <= 0.03928 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4) }
        return 0.2126 * linear(c.redComponent) + 0.7152 * linear(c.greenComponent) + 0.0722 * linear(c.blueComponent)
    }

    /// WCAG contrast ratio, 1…21.
    func contrast(with other: NSColor) -> CGFloat {
        let a = relativeLuminance, b = other.relativeLuminance
        return (max(a, b) + 0.05) / (min(a, b) + 0.05)
    }

    /// This dynamic color resolved for a light or dark appearance.
    func resolved(dark: Bool) -> NSColor {
        var result = self
        (NSAppearance(named: dark ? .darkAqua : .aqua) ?? NSAppearance.current).performAsCurrentDrawingAppearance {
            result = self.usingColorSpace(.sRGB) ?? self
        }
        return result
    }
}

enum NoteAppearance {
    static let presets: [(name: String, hex: String)] = [
        ("Orange", "#F8B878"), ("Red", "#F28B82"), ("Yellow", "#F5D76E"), ("Pink", "#F4A6C0"),
        ("Purple", "#C3A6F0"), ("Blue", "#9CC9F5"), ("Green", "#A8E0A0"), ("Gray", "#D5D8DC"),
    ]

    static let minimumAccentContrast: CGFloat = 4.5

    static func windowBackground(dark: Bool) -> NSColor {
        // Dark windows use the lightest point of the theme gradient, the hardest place to read on.
        dark ? AppTheme.glow : NSColor.windowBackgroundColor.resolved(dark: false)
    }

    /// The note color as an accent on a neutral window: nudged toward white (dark) or black (light)
    /// until it reaches AA contrast, so every swatch stays readable.
    static func accent(hex: String?, dark: Bool) -> NSColor? {
        guard let base = NSColor(hex: hex) else { return nil }
        let background = windowBackground(dark: dark)
        let target: NSColor = dark ? .white : .black
        var color = base
        var amount: CGFloat = 0
        while color.contrast(with: background) < minimumAccentContrast, amount < 1 {
            amount += 0.05
            color = base.blended(withFraction: amount, of: target) ?? base
        }
        return color
    }

    static func grade(forContrast ratio: CGFloat) -> String {
        ratio >= 7 ? "AAA" : ratio >= 4.5 ? "AA" : ratio >= 3 ? "AA large" : "Low"
    }

    static func background(hex: String?) -> NSColor? { NSColor(hex: hex) }

    /// Explicit text color if set; otherwise black/white chosen for contrast with a custom
    /// background, or the system color when the note uses the default background.
    static func text(textHex: String?, backgroundHex: String?) -> NSColor {
        if let c = NSColor(hex: textHex) { return c }
        if let bg = NSColor(hex: backgroundHex) { return bg.luminance > 0.55 ? NSColor(white: 0.1, alpha: 1) : .white }
        return .textColor
    }
}

/// The dark theme of the main UI: a radial glow of deep indigo fading into near-black. Light appearance keeps system colors.
enum AppTheme {
    static let glow = NSColor(hex: "#1D1B2E")!   // 0%
    static let base = NSColor(hex: "#0F1013")!   // 70%
}

/// Window background: the theme gradient in dark appearance, the system window color in light.
struct ThemeBackground: View {
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        if scheme == .dark {
            GeometryReader { proxy in
                RadialGradient(
                    stops: [
                        .init(color: Color(nsColor: AppTheme.glow), location: 0),
                        .init(color: Color(nsColor: AppTheme.base), location: 0.7),
                    ],
                    center: UnitPoint(x: 0.25, y: 0), startRadius: 0,
                    endRadius: hypot(proxy.size.width, proxy.size.height))
            }
        } else {
            Color(nsColor: .windowBackgroundColor)
        }
    }
}

/// A sidebar or list panel: a darker veil over the theme in dark appearance, the system panel color in light.
struct ThemePanelBackground: View {
    @Environment(\.colorScheme) private var scheme
    var depth: Double = 0.3

    var body: some View {
        if scheme == .dark { Color.black.opacity(depth) } else { Color(nsColor: .controlBackgroundColor) }
    }
}
