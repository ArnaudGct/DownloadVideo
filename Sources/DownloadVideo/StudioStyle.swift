import SwiftUI

enum Studio {
  static func color(_ light: Int, _ dark: Int) -> Color {
    Color(
      nsColor: NSColor(name: nil) { appearance in
        let hex = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? dark : light
        return NSColor(
          srgbRed: CGFloat((hex >> 16) & 255) / 255, green: CGFloat((hex >> 8) & 255) / 255,
          blue: CGFloat(hex & 255) / 255, alpha: 1)
      })
  }
  static let primary = color(0x3933CF, 0x4540BD), link = color(0x3933CF, 0xA3A2D8)
  static let panel = color(0xfcfcfc, 0x191919)
  static let settingsPanel = color(0xf4f4f4, 0x242424)
  static let line = color(0xe7e7e7, 0x333333), ink = color(0x18181b, 0xf5f5f5)
  static let controlHeight: CGFloat = 36, controlInset: CGFloat = 12, radius: CGFloat = 6
  static func font(_ size: CGFloat, _ weight: Font.Weight = .regular) -> Font {
    .custom("Outfit", size: size).weight(weight)
  }
}
struct StudioButton: ButtonStyle {
  let primary: Bool
  @Environment(\.isEnabled) private var enabled
  func makeBody(configuration: Configuration) -> some View {
    configuration.label.studioControl(primary: primary)
      .opacity(!enabled ? 0.46 : configuration.isPressed ? 0.75 : 1)
  }
}
extension View {
  func studioControl(primary: Bool = false) -> some View {
    self.font(Studio.font(14, .medium)).padding(.horizontal, Studio.controlInset)
      .frame(height: Studio.controlHeight).foregroundStyle(primary ? Color.white : Studio.ink)
      .background(
        primary ? Studio.primary : Studio.panel, in: RoundedRectangle(cornerRadius: Studio.radius)
      )
      .overlay(
        RoundedRectangle(cornerRadius: Studio.radius).strokeBorder(primary ? .clear : Studio.line)
      )
      .contentShape(Rectangle())
  }
}
struct StudioInput: TextFieldStyle {
  @Environment(\.isFocused) private var focused
  func _body(configuration: TextField<Self._Label>) -> some View {
    configuration.textFieldStyle(.plain).font(Studio.font(14))
      .padding(.horizontal, Studio.controlInset).frame(height: Studio.controlHeight)
      .background(Studio.panel, in: RoundedRectangle(cornerRadius: Studio.radius))
      .overlay(
        RoundedRectangle(cornerRadius: Studio.radius).strokeBorder(
          focused ? Studio.link : Studio.line))
  }
}
struct PageBar<Actions: View>: View {
  let title: String
  var icon: String? = nil
  @ViewBuilder var actions: Actions
  var body: some View {
    HStack(spacing: 10) {
      if let icon { Image(systemName: icon).font(.system(size: 18)).foregroundStyle(.secondary) }
      Text(title).font(Studio.font(21, .semibold)).tracking(-0.5).accessibilityAddTraits(.isHeader)
      actions
    }
    .padding(.horizontal, 24).frame(height: 72).frame(maxWidth: .infinity, alignment: .leading)
    Divider()
  }
}
struct FieldLabel: View {
  let title: String
  init(_ title: String) { self.title = title }
  var body: some View { Text(title).font(Studio.font(13, .medium)).foregroundStyle(.secondary) }
}
