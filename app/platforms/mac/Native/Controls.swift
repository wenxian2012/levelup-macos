import SwiftUI

extension Color {
  static let canvas = Color(nsColor: .windowBackgroundColor)
  static let cream = Color(.sRGB, red: 1, green: 240.0 / 255, blue: 214.0 / 255)
  static let actionFill = Color(
    nsColor: NSColor(name: nil) { appearance in
      appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        ? NSColor(.cream) : .controlAccentColor
    })
  static let actionText = Color(
    nsColor: NSColor(name: nil) { appearance in
      appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? .black : .white
    })
}

extension View {
  func ring(_ visible: Bool, radius: CGFloat = 10) -> some View {
    overlay {
      RoundedRectangle(cornerRadius: radius).stroke(
        visible ? Color.actionFill : .clear, lineWidth: 3
      ).padding(-3).allowsHitTesting(false)
    }
  }
}

struct RoundControl: ButtonStyle {
  var size: CGFloat = 36
  var icon: Color?
  @Environment(\.isEnabled) private var enabled
  func makeBody(configuration: Configuration) -> some View {
    let label = configuration.label
      .labelStyle(.iconOnly)
      .font(.system(size: size * 0.44, weight: .medium))
      .frame(width: size, height: size)
      .contentShape(Circle())
    return Group {
      if let icon { label.foregroundStyle(icon) } else { label }
    }
      .glassEffect(.regular.interactive(), in: Circle())
      .opacity(enabled ? (configuration.isPressed ? 0.7 : 1) : 0.38)
  }
}

struct ActionStyle: ButtonStyle {
  enum Kind { case primary, artwork, secondary, warning, destructive }
  var kind: Kind = .primary
  var height: CGFloat = 36
  var compact = false
  @Environment(\.isEnabled) private var enabled

  static func game(immersive: Bool, overArtwork: Bool = false, compact: Bool = false) -> Self {
    Self(kind: overArtwork ? .artwork : .primary,
         height: overArtwork ? (immersive ? 48 : 44) : (immersive ? 44 : 40), compact: compact)
  }

  private var colors: (fill: Color, text: Color) {
    switch kind {
    case .primary: return (.actionFill, .actionText)
    case .artwork: return (.cream, .black)
    case .secondary: return (.primary.opacity(0.075), .primary)
    case .warning: return (.red.opacity(0.12), .red)
    case .destructive: return (Color(red: 0.76, green: 0.12, blue: 0.15), .white)
    }
  }

  func makeBody(configuration: Configuration) -> some View {
    configuration.label
      .font(.system(size: fontSize, weight: .semibold))
      .lineLimit(1)
      .padding(.horizontal, inset)
      .frame(minWidth: height == 36 ? 72 : 120, minHeight: height, maxHeight: height)
      .fixedSize()
      .foregroundStyle(colors.text)
      .background(colors.fill, in: Capsule())
      .overlay { Capsule().strokeBorder(.primary.opacity(kind == .secondary ? 0.09 : 0)) }
      .contentShape(Capsule())
      .opacity(enabled ? (configuration.isPressed ? 0.75 : 1) : 0.46)
  }
  private var fontSize: CGFloat {
    if height == 48 { return compact ? 15 : 20 }
    return height == 36 ? 13 : height == 40 ? 14 : 16
  }
  private var inset: CGFloat {
    if height == 48 { return compact ? 12 : 20 }
    return height == 36 ? 16 : height == 40 ? 18 : 24
  }
}

struct SegmentStyle: ButtonStyle {
  let selected: Bool
  var home = false
  func makeBody(configuration: Configuration) -> some View {
    configuration.label
      .foregroundStyle(selected ? (home ? Color.black : .actionText) : .primary)
      .background(selected ? (home ? Color.cream : .actionFill) : .clear, in: Capsule())
      .contentShape(Rectangle())
      .opacity(configuration.isPressed ? 0.75 : 1)
      .accessibilityAddTraits(selected ? .isSelected : [])
  }
}

struct FavoriteButton: View {
  let model: Library
  let game: Game
  let size: CGFloat
  var overArtwork = false
  @Environment(\.colorScheme) private var scheme
  var body: some View {
    let saved = model.favorites.contains(game.id)
    let title = saved ? "取消收藏" : "添加收藏"
    Button(title, systemImage: saved ? "heart.fill" : "heart") { model.favorite(game) }
      .buttonStyle(RoundControl(size: size))
      .environment(\.colorScheme, overArtwork ? .dark : scheme)
      .foregroundStyle(saved ? Color.pink : overArtwork ? .white : .primary)
      .help(title)
  }
}
