import Foundation

// AppKit buttonNumber and the LevelUp protocol use different orders.
enum MouseButton: Int, Codable, CaseIterable {
  case left, right, middle, side4, side5
  var wireCode: Int32? {
    switch self {
    case .left: return 1
    case .middle: return 2
    case .right: return 3
    case .side4, .side5: return nil
    }
  }
  var name: String { ["鼠标左键", "鼠标右键", "鼠标中键", "鼠标侧键 4", "鼠标侧键 5"][rawValue] }
}

enum InputBinding: Codable, Hashable {
  case keyboard(Int32)
  case mouse(MouseButton)

  var name: String {
    switch self {
    case .mouse(let button): return button.name
    case .keyboard(let key): return InputKey.name(key)
    }
  }
  static let sources = MouseButton.allCases.map(Self.mouse) + InputKey.common.map(Self.keyboard)
  static let targets = Set(
    [Self.mouse(.left), .mouse(.right), .mouse(.middle)]
      + (InputKey.common + [16, 17, 18, 27, 122]).map(Self.keyboard))
  static let defaults = Dictionary(
    uniqueKeysWithValues: sources.filter(targets.contains).map { ($0, $0) })
  var modifier: Int32 {
    switch self {
    case .keyboard(16): return 1
    case .keyboard(17): return 2
    case .keyboard(18): return 4
    default: return 0
    }
  }
}

// Effective, cached configuration. Only one lookup, even if two physical keys are swapped.
struct InputPreferences: Equatable {
  var sensitivity = 100
  var invertY = false
  var invertScroll = false
  var gameEsc = false
  var gameF11 = false
  var bindings = InputBinding.defaults

  func target(_ source: InputBinding) -> InputBinding? {
    switch source {
    case .keyboard(27), .keyboard(122), .keyboard(16), .keyboard(17), .keyboard(18): return source
    default: return bindings[source]
    }
  }
  func sources(for target: InputBinding) -> [InputBinding] {
    InputBinding.sources.filter { bindings[$0] == target }
  }
  func fixed(_ target: InputBinding) -> Bool {
    target.modifier != 0 || (target == .keyboard(27) && gameEsc)
      || (target == .keyboard(122) && gameF11)
  }
}

// A missing entry inherits its parent. Explicitly unbound keys must survive relaunches.
struct InputPatch: Codable, Equatable {
  enum Change: Codable, Equatable {
    case send(InputBinding)
    case disabled
  }
  var sensitivity: Int?
  var invertY, invertScroll, gameEsc, gameF11: Bool?
  var changes = [InputBinding: Change]()

  init(_ value: InputPreferences, over base: InputPreferences) {
    if value.sensitivity != base.sensitivity { sensitivity = value.sensitivity }
    if value.invertY != base.invertY { invertY = value.invertY }
    if value.invertScroll != base.invertScroll { invertScroll = value.invertScroll }
    if value.gameEsc != base.gameEsc { gameEsc = value.gameEsc }
    if value.gameF11 != base.gameF11 { gameF11 = value.gameF11 }
    for source in InputBinding.sources where value.bindings[source] != base.bindings[source] {
      changes[source] = value.bindings[source].map(Change.send) ?? .disabled
    }
  }
  func applying(to base: InputPreferences) -> InputPreferences {
    var value = base
    if let sensitivity { value.sensitivity = min(300, max(25, sensitivity)) }
    if let invertY { value.invertY = invertY }
    if let invertScroll { value.invertScroll = invertScroll }
    if let gameEsc { value.gameEsc = gameEsc }
    if let gameF11 { value.gameF11 = gameF11 }
    for (source, change) in changes where InputBinding.sources.contains(source) {
      switch change {
      case .send(let target):
        if InputBinding.targets.contains(target) { value.bindings[source] = target }
      case .disabled: value.bindings[source] = nil
      }
    }
    return value
  }
}

struct InputConfiguration: Codable {
  static let storageKey = "mac.input.v2"
  static let legacyKey = "mac.input.v1"
  private(set) var version = 2
  private var global = InputPatch(InputPreferences(), over: InputPreferences())
  private(set) var games = [String: InputPatch]()

  func effective(_ id: String?) -> InputPreferences {
    let base = global.applying(to: InputPreferences())
    guard let id, let patch = games[id] else { return base }
    return patch.applying(to: base)
  }
  mutating func update(_ value: InputPreferences, for id: String?) {
    if let id {
      let base = effective(nil)
      games[id] = value == base ? nil : InputPatch(value, over: base)
    } else {
      global = InputPatch(value, over: InputPreferences())
      // Discard redundant overrides when a global setting catches up with a game's.
      for (key, patch) in games {
        update(patch.applying(to: value), for: key)
      }
    }
  }
  @discardableResult
  func save(_ defaults: UserDefaults) -> Bool {
    guard let data = try? JSONEncoder().encode(self) else { return false }
    defaults.set(data, forKey: Self.storageKey)
    return defaults.data(forKey: Self.storageKey) == data
  }

  static func load(_ defaults: UserDefaults) -> Self {
    var result = Self()
    let decoder = JSONDecoder()
    if let data = defaults.data(forKey: storageKey) {
      // A malformed per-game record must not discard other valid profiles.
      guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
        object["version"] as? Int == 2
      else { return result }
      func patch(_ object: Any?) -> InputPatch? {
        guard let object, JSONSerialization.isValidJSONObject(object),
          let raw = try? JSONSerialization.data(withJSONObject: object)
        else { return nil }
        return try? decoder.decode(InputPatch.self, from: raw)
      }
      if let global = patch(object["global"]) { result.global = global }
      if let games = object["games"] as? [String: Any] {
        for (id, value) in games where !id.isEmpty { result.games[id] = patch(value) }
      }
      return result
    }
    struct Legacy: Decodable {
      let sensitivity: Int
      let invertY, invertScroll, gameEsc, gameF11: Bool
      let mappings: [Int32: Int32]
    }
    if let raw = defaults.data(forKey: legacyKey),
      let old = try? decoder.decode(Legacy.self, from: raw)
    {
      var value = InputPreferences(
        sensitivity: min(300, max(25, old.sensitivity)), invertY: old.invertY,
        invertScroll: old.invertScroll, gameEsc: old.gameEsc, gameF11: old.gameF11)
      for (code, vk) in old.mappings {
        let source: InputBinding =
          code == 256 ? .mouse(.side4) : code == 257 ? .mouse(.side5) : .keyboard(code)
        if InputBinding.sources.contains(source), InputBinding.targets.contains(.keyboard(vk)) {
          value.bindings[source] = .keyboard(vk)
        }
      }
      result.update(value, for: nil)
      result.save(defaults)
    }
    return result
  }
}
