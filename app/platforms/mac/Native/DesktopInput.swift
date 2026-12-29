import AppKit

// Source identifiers use the physical US key position, independent of the active input method.
enum InputKey {
  static let labels: [Int32: String] = [
    8: "退格", 9: "Tab", 13: "回车", 27: "Esc", 32: "空格", 33: "Page Up", 34: "Page Down",
    35: "End", 36: "Home", 37: "←", 38: "↑", 39: "→", 40: "↓", 45: "Insert", 46: "Delete",
    186: "分号", 187: "=", 188: ",", 189: "-", 190: ".", 191: "/", 192: "反引号", 219: "[", 220: "反斜杠",
    221: "]", 222: "单引号",
    16: "Shift", 17: "Control", 18: "Option",
  ]
  static let common: [Int32] =
    Array(65...90) + Array(48...57) + [32, 13, 9, 8] + Array(33...40)
    + [45, 46] + Array(112...121) + [123] + Array(186...192) + Array(219...222)
  static func name(_ key: Int32) -> String {
    if let label = labels[key] { return label }
    if (112...123).contains(key) { return "F\(key-111)" }
    return UnicodeScalar(Int(key)).map(String.init) ?? "未知"
  }
}

struct PointerMotion {
  private var x = 0.0, y = 0.0, scroll = 0.0
  mutating func move(
    _ dx: Double, _ dy: Double, preferences: InputPreferences,
    send: (Int16, Int16) -> Void
  ) {
    guard dx.isFinite, dy.isFinite else { return }
    let factor = Double(preferences.sensitivity) / 100
    x += min(65535, max(-65535, dx)) * factor
    y += min(65535, max(-65535, dy)) * factor * (preferences.invertY ? -1 : 1)
    var ix = Int(x)
    var iy = Int(y)
    x -= Double(ix)
    y -= Double(iy)
    while ix != 0 || iy != 0 {
      let a = Int16(clamping: ix)
      let b = Int16(clamping: iy)
      send(a, b)
      ix -= Int(a)
      iy -= Int(b)
    }
  }
  mutating func wheel(
    _ delta: Double, precise: Bool, phase: NSEvent.Phase,
    momentum: NSEvent.Phase, inverted: Bool
  ) -> Int32 {
    if !momentum.isEmpty || phase.contains(.cancelled) || !delta.isFinite {
      scroll = 0
      return 0
    }
    if phase.contains(.began) || !precise || scroll * delta < 0 { scroll = 0 }
    if precise {
      scroll += delta / 18
    } else if delta != 0 {
      scroll = delta.sign == .minus ? min(-1, delta) : max(1, delta)
    }
    let whole = scroll.rounded(.towardZero)
    scroll = phase.contains(.ended) ? 0 : scroll - whole
    return Int32(max(-12, min(12, whole))) * (inverted ? -1 : 1)
  }
  static func point(_ point: CGPoint, in rect: CGRect, flipped: Bool, releasing: Bool) -> CGPoint? {
    guard rect.width > 0, rect.height > 0, releasing || rect.contains(point) else { return nil }
    let y = min(1, max(0, (point.y - rect.minY) / rect.height))
    return CGPoint(x: min(1, max(0, (point.x - rect.minX) / rect.width)), y: flipped ? y : 1 - y)
  }
}

@MainActor
protocol CursorCapture {
  func acquire(_ window: NSWindow) -> Bool
  func release()
}

struct SystemCursor: CursorCapture {
  func acquire(_ window: NSWindow) -> Bool {
    guard window.isKeyWindow, NSApp.isActive, let primary = NSScreen.screens.first,
      let view = window.contentView
    else { return false }
    let position = window.convertPoint(
      toScreen: view.convert(
        CGPoint(x: view.bounds.midX, y: view.bounds.midY), to: nil))
    // Keep the stationary pointer inside the game even when capture was selected from the menu bar.
    let target = CGPoint(x: position.x, y: primary.frame.maxY - position.y)
    let original = NSEvent.mouseLocation
    guard CGWarpMouseCursorPosition(target) == .success else { return false }
    guard CGAssociateMouseAndMouseCursorPosition(0) == .success else {
      CGWarpMouseCursorPosition(CGPoint(x: original.x, y: primary.frame.maxY - original.y))
      return false
    }
    NSCursor.hide()
    return true
  }
  func release() {
    CGAssociateMouseAndMouseCursorPosition(1)
    NSCursor.unhide()
  }
}

@MainActor
final class DesktopInput {
  private let core: LUCore
  private var held = [InputBinding: InputBinding]()
  private var physicalMods: Int32 = 0
  private var lastPoint = CGPoint.zero
  private var motion = PointerMotion()
  private var mods: Int32 = 0
  private(set) var captured = false
  private var consumeRecoveryUp = false
  private let cursor: any CursorCapture
  private var suppressedMods: Int32 = 0
  init(_ core: LUCore, cursor: (any CursorCapture)? = nil) {
    self.core = core
    self.cursor = cursor ?? SystemCursor()
  }

  func key(_ vk: Int32, down: Bool, preferences: InputPreferences, point: CGPoint? = nil) {
    press(.keyboard(vk), down: down, target: preferences.target(.keyboard(vk)), point: point)
  }

  private func press(_ source: InputBinding, down: Bool, target: InputBinding?, point: CGPoint?) {
    let output: InputBinding
    if down {
      guard held[source] == nil, let target else { return }
      if case .mouse = target, !captured && point == nil { return }
      let shared = held.values.contains(target)
      held[source] = target
      if shared { return }
      output = target
    } else {
      guard let old = held.removeValue(forKey: source), !held.values.contains(old) else { return }
      output = old
    }
    switch output {
    case .keyboard(let vk):
      if down { mods |= output.modifier } else { mods &= ~output.modifier }
      core.key(vk, down: down, flags: mods)
    case .mouse(let button):
      guard let code = button.wireCode else { return }
      if captured {
        core.relativeButton(code, down: down)
      } else {
        if let point { lastPoint = point }
        core.pointer(lastPoint.x, y: lastPoint.y, button: code, down: down)
      }
    }
  }
  func modifiers(_ flags: NSEvent.ModifierFlags) {
    let next: Int32 =
      (flags.contains(.shift) ? 1 : 0) | (flags.contains(.control) ? 2 : 0)
      | (flags.contains(.option) ? 4 : 0)
    // Do not re-press Shift when Command is released first after a local shortcut.
    suppressedMods = flags.contains(.command) ? next : suppressedMods & next
    let mask = next & ~suppressedMods
    for (bit, vk): (Int32, Int32) in [(1, 16), (2, 17), (4, 18)]
    where (mask ^ physicalMods) & bit != 0 {
      press(.keyboard(vk), down: mask & bit != 0, target: .keyboard(vk), point: nil)
    }
    physicalMods = mask
  }
  func sendEscape() {
    guard !held.values.contains(.keyboard(27)) else { return }
    core.key(27, down: true, flags: 0)
    core.key(27, down: false, flags: 0)
  }

  // Re-associate before unhiding. Repeated resign/close notifications must balance a single hide.
  func reset() {
    if captured {
      cursor.release()
      captured = false
    }
    consumeRecoveryUp = false
    motion = PointerMotion()
    held.removeAll()
    physicalMods = 0
    lastPoint = .zero
    mods = 0
    core.releaseDesktopInput()
  }
  func capture(in window: NSWindow, recovering: Bool) -> Bool {
    reset()
    guard cursor.acquire(window) else { return false }
    captured = true
    consumeRecoveryUp = recovering
    return true
  }
  func pointer(_ e: NSEvent, point: CGPoint?, preferences: InputPreferences) -> Bool {
    let down = [.leftMouseDown, .rightMouseDown, .otherMouseDown].contains(e.type)
    let up = [.leftMouseUp, .rightMouseUp, .otherMouseUp].contains(e.type)
    if e.type == .leftMouseDown { consumeRecoveryUp = false }
    if consumeRecoveryUp && (e.type == .leftMouseUp || e.type == .leftMouseDragged) {
      if up { consumeRecoveryUp = false }
      return true
    }
    guard captured || point != nil || up else { return false }
    if e.type == .scrollWheel {
      let count = motion.wheel(
        e.scrollingDeltaY, precise: e.hasPreciseScrollingDeltas,
        phase: e.phase, momentum: e.momentumPhase, inverted: preferences.invertScroll)
      if count != 0 { core.scrollSteps(count) }
      return true
    }
    if down || up {
      guard let button = MouseButton(rawValue: e.buttonNumber) else { return false }
      let source = InputBinding.mouse(button)
      if up && held[source] == nil { return false }
      press(source, down: down, target: preferences.target(source), point: point)
      return true
    }
    if captured {
      motion.move(e.deltaX, e.deltaY, preferences: preferences) { x, y in core.move(byX: x, y: y) }
    } else if let point {
      lastPoint = point
      core.pointer(point.x, y: point.y, button: 0, down: false)
    }
    return true
  }
}
