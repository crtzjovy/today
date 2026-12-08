import SwiftUI
import UIKit

extension UIColor {
    convenience init(hex: UInt32) {
        self.init(red: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255, blue: CGFloat(hex & 0xFF) / 255, alpha: 1)
    }
}

enum Theme {
    static let accent = Color(red: 229 / 255, green: 40 / 255, blue: 59 / 255)

    static func dyn(dark: UInt32, light: UInt32) -> Color {
        return Color(UIColor { $0.userInterfaceStyle == .dark ? UIColor(hex: dark) : UIColor(hex: light) })
    }

    static let bg = dyn(dark: 0x000000, light: 0xFFFFFF)
    static let panel = dyn(dark: 0x121212, light: 0xF4F4F6)
    static let raised = dyn(dark: 0x242424, light: 0xE8E8EC)
    static let muted = dyn(dark: 0xB3B3B3, light: 0x6B6B70)

    static func stableHash(_ s: String) -> Int {
        var h = 5381
        for u in s.unicodeScalars { h = (h &* 33 &+ Int(u.value)) & 0x7FFFFFFF }
        return h
    }

    static func seedColor(_ seed: String, saturation: Double = 0.55, brightness: Double = 0.62, shift: Double = 0) -> Color {
        let h = Double(stableHash(seed) % 360) / 360.0
        return Color(hue: (h + shift).truncatingRemainder(dividingBy: 1), saturation: saturation, brightness: brightness)
    }
}

struct CoverView: View {
    let seed: String
    var size: CGFloat = 48
    var radius: CGFloat = 6
    var symbol: String = "music.note"

    var body: some View {
        ZStack {
            LinearGradient(colors: [Theme.seedColor(seed), Theme.seedColor(seed, saturation: 0.7, brightness: 0.42, shift: 0.08)],
                           startPoint: .topLeading, endPoint: .bottomTrailing)
            Image(systemName: symbol)
                .font(.system(size: size * 0.38, weight: .semibold))
                .foregroundColor(.white.opacity(0.85))
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
    }
}

struct PillButtonStyle: ButtonStyle {
    var filled: Bool = true
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 16, weight: .bold))
            .foregroundColor(filled ? .white : Theme.accent)
            .padding(.vertical, 13)
            .padding(.horizontal, 22)
            .frame(maxWidth: .infinity)
            .background(Capsule().fill(filled ? Theme.accent : Theme.raised))
            .opacity(configuration.isPressed ? 0.75 : 1)
    }
}

struct BrandMark: View {
    var size: CGFloat = 44
    var body: some View {
        HStack(spacing: 8) {
            ZStack {
                Circle().fill(Theme.accent)
                Image(systemName: "waveform").font(.system(size: size * 0.5, weight: .bold)).foregroundColor(.white)
            }
            .frame(width: size, height: size)
            Text("Vyrel").font(.system(size: size * 0.8, weight: .heavy)).foregroundColor(.primary)
        }
    }
}
