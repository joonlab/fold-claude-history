import SwiftUI
import UIKit

/// LG 팔레트 — 웹 뷰어 토큰(안드로이드 Palette.kt H). 라이트/다크는 화면 colorScheme 을 따른다.
private func dyn(_ light: UInt32, _ dark: UInt32) -> Color {
    Color(UIColor { $0.userInterfaceStyle == .dark ? UIColor(argb: dark) : UIColor(argb: light) })
}
extension UIColor {
    convenience init(argb: UInt32) {
        self.init(red: CGFloat((argb >> 16) & 0xFF) / 255, green: CGFloat((argb >> 8) & 0xFF) / 255,
                  blue: CGFloat(argb & 0xFF) / 255, alpha: CGFloat((argb >> 24) & 0xFF) / 255)
    }
}

enum H {
    static let bg = dyn(0xFFFFFFFF, 0xFF141414)
    static let panel = dyn(0xFFF6F6F7, 0xFF1A1A1B)
    static let panel2 = dyn(0xFFEEEEF0, 0xFF232325)
    static let border = dyn(0xFFE3E3E5, 0xFF38383A)
    static let text = dyn(0xFF1A1A1A, 0xFFECECEC)
    static let dim = dyn(0xFF6B6B6B, 0xFFA6A6A8)
    static let accent = dyn(0xFFA50034, 0xFFE14C74)
    static let accentTint = dyn(0xFFFBEAF0, 0xFF3A0E1F)
    static let onAccent = Color.white
    static let tertiary = dyn(0xFFE5E5E7, 0xFF2C2C2E)
    static let muted = Color(UIColor(argb: 0xFF8A8D8F))
    static let borderHover = dyn(0xFFC9CACC, 0xFF515153)
    static let gold = dyn(0xFF85714D, 0xFFC2A878)
    static let goldTint = dyn(0xFFF4EFE5, 0xFF2A2418)
    static let goldText = dyn(0xFF6E5C3B, 0xFFD9C49A)
    static let goldLine = dyn(0xFFD9CDB6, 0xFF4A3F2C)
    static let danger = dyn(0xFFC0392B, 0xFFE06C64)
    static let tagBg = dyn(0xFFE0F2FE, 0xFF0C2A3D)
    static let tagFg = dyn(0xFF0369A1, 0xFF7CC4F0)
    static let liveBg = dyn(0xFFE6F4EA, 0xFF12301C)
    static let liveFg = dyn(0xFF1E6B3A, 0xFF9BE3B3)
    static let markBg = Color(UIColor(argb: 0x5AE8B339))
    static let findBg = Color(UIColor(argb: 0x66F97316))
    static let findRing = Color(UIColor(argb: 0xFFF97316))
    static let snippetBar = Color(UIColor(argb: 0xFFE8B339))
}

/// 폴더 색 «#C0392B» — 못 읽으면 회색.
func hex(_ s: String?) -> Color {
    guard var h = s?.trimmingCharacters(in: .whitespaces), h.hasPrefix("#") else { return H.muted }
    h.removeFirst()
    guard h.count == 6, let v = UInt32(h, radix: 16) else { return H.muted }
    return Color(UIColor(argb: 0xFF000000 | v))
}

/// 글자 크기 배율(안드로이드 TextScale) — 대화 영역만.
struct ScaleKey: EnvironmentKey { static let defaultValue: Double = 1 }
extension EnvironmentValues { var textScale: Double { get { self[ScaleKey.self] } set { self[ScaleKey.self] = newValue } } }
