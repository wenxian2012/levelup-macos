import AVFoundation
import SwiftUI

// Keep the failing source line visible in optimized test binaries.
private func requireTest(_ condition: Bool, line: Int = #line) {
  guard condition else {
    print("FAIL: Workflow.swift line \(line)")
    fflush(stdout)
    exit(1)
  }
}

// This test target has no account data. All game operations use a local stand-in.
private final class MockCore: LUCore {
  var releases = 0
  override func releaseDesktopInput() { releases += 1 }
  var keys = [Int32]()
  var absolute = [Int32]()
  var relative = [Int32]()
  override func key(_ vk: Int32, down: Bool, flags: Int32) {
    keys.append(down ? vk : -vk)
  }
  override func pointer(_ x: Double, y: Double, button: Int32, down: Bool) {
    absolute.append(down ? button : -button)
  }
  override func relativeButton(_ button: Int32, down: Bool) {
    relative.append(down ? button : -button)
  }
  var deltas = [CGPoint]()
  override func move(byX dx: Int16, y dy: Int16) {
    deltas.append(CGPoint(x: Int(dx), y: Int(dy)))
  }
  var starts = 0
  var stops = 0
  var failRelease = false
  var authenticated = true
  var loginCount = 0
  var deferProfile = false
  var delayedProfile: (@MainActor (Data?) -> Void)?
  var offline = false
  override var signedIn: Bool { authenticated }
  override var account: String { authenticated ? "玩家" : "扫码登录" }
  var recentIDs = [String]()
  override var recent: [String] { authenticated ? recentIDs : [] }
  override func login(_ reply: @escaping @MainActor (Data?, String, Bool) -> Void) {
    loginCount += 1
  }
  override func loadProfile(_ reply: @escaping @MainActor (Data?) -> Void) {
    if deferProfile {
      delayedProfile = reply
      return
    }
    MainActor.assumeIsolated {
      reply(
        offline
          ? nil
          : Data(
            #"{"name":"玩家","expiry":"2027-08-30","hasPower":true,"idle":true,"hp":800,"mp":450,"hpMinutes":80,"mpMinutes":45}"#
              .utf8))
    }
  }
  override func playHistory(_ game: String, reply: @escaping @MainActor (Data?) -> Void) {
    MainActor.assumeIsolated {
      reply(offline ? nil : Data(#"{"seconds":3750,"last":"2026-12-01 10:20"}"#.utf8))
    }
  }
  override var pending: String { failRelease ? "unreleased" : "" }
  var latency = 38
  override var status: [String: String] {
    [
      "playing": "1", "width": "1920", "height": "1080", "fps": "60", "rttMs": String(latency),
      "lost": "2",
    ]
  }
  override func begin(_ game: String) -> Bool {
    starts += 1
    return true
  }
  override func finish(_ reply: @escaping @MainActor (String) -> Void) {
    stops += 1
    MainActor.assumeIsolated { reply(failRelease ? "模拟网络错误" : "") }
  }
  override func retryRelease(_ reply: @escaping @MainActor (String) -> Void) {
    failRelease = false
    MainActor.assumeIsolated { reply("") }
  }
}

@MainActor func offlineCore() -> LUCore {
  let home = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
  let dir = home.appendingPathComponent("Library/Application Support/LevelUp")
  try! FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
  setenv("HOME", home.path, 1)
  let source = URL(fileURLWithPath: "resources/levelup/games_library.json")
  try! FileManager.default.copyItem(
    at: source, to: dir.appendingPathComponent("games_library.json"))
  try! Data(#"{"videoProfile":4,"deviceId":"test","rumbleStrength":75}"#.utf8)
    .write(to: dir.appendingPathComponent("config.json"))
  return MockCore()
}

@MainActor private final class TestCursor: CursorCapture {
  var active = false
  var available = true
  var releases = 0
  func acquire(_ window: NSWindow) -> Bool {
    requireTest(!active)
    active = available
    return active
  }
  func release() {
    requireTest(active)
    active = false
    releases += 1
  }
}

@MainActor private func testDesktopInput(_ app: Application, _ core: MockCore) {
  let cursor = TestCursor()
  let input = DesktopInput(core, cursor: cursor)
  var prefs = InputPreferences()
  let rect = CGRect(x: 0, y: 20, width: 1280, height: 720)
  func point(_ x: CGFloat, _ y: CGFloat, up: Bool = false) -> CGPoint? {
    PointerMotion.point(CGPoint(x: x, y: y), in: rect, flipped: false, releasing: up)
  }
  requireTest(point(640, 380) == CGPoint(x: 0.5, y: 0.5))
  requireTest(point(0, 20) == CGPoint(x: 0, y: 1) && point(5, 10) == nil)
  requireTest(point(1500, 800, up: true) == CGPoint(x: 1, y: 0))
  var motion = PointerMotion()
  prefs.sensitivity = 25
  prefs.invertY = true
  var packets = [CGPoint]()
  for _ in 0..<4 {
    motion.move(-1, 1, preferences: prefs) { packets.append(CGPoint(x: Int($0), y: Int($1))) }
  }
  requireTest(packets == [CGPoint(x: -1, y: -1)])
  prefs.sensitivity = 300
  packets.removeAll()
  motion.move(16000, 14000, preferences: prefs) { packets.append(CGPoint(x: Int($0), y: Int($1))) }
  requireTest(
    packets.count == 2 && packets.reduce(0) { $0 + $1.x } == 48000
      && packets.reduce(0) { $0 + $1.y } == -42000)
  func wheel(
    _ delta: Double, precise: Bool = true, momentum: NSEvent.Phase = [], reverse: Bool = false
  ) -> Int32 {
    motion.wheel(delta, precise: precise, phase: [], momentum: momentum, inverted: reverse)
  }
  requireTest(wheel(10) == 0 && wheel(8) == 1 && wheel(-18, momentum: .changed) == 0)
  requireTest(wheel(17) == 0 && wheel(-17) == 0 && wheel(-1, reverse: true) == 1)
  for _ in 0..<10 {
    requireTest(wheel(1, precise: false) == 1 && wheel(-1, precise: false) == -1)
  }
  requireTest(
    MouseButton.middle.wireCode == 2 && MouseButton.side4.wireCode == nil
      && MouseButton.side5.wireCode == nil)
  requireTest(prefs.target(.mouse(.side4)) == nil && prefs.target(.mouse(.side5)) == nil)
  prefs.bindings[.keyboard(74)] = .keyboard(87)
  input.key(74, down: true, preferences: prefs)
  input.key(87, down: true, preferences: prefs)
  prefs.bindings[.keyboard(74)] = .keyboard(65)
  prefs.bindings[.mouse(.side4)] = .keyboard(65)
  input.key(87, down: false, preferences: prefs)
  requireTest(core.keys == [87])
  input.key(74, down: false, preferences: prefs)
  requireTest(core.keys == [87, -87])
  input.modifiers([.shift, .option, .control])
  input.modifiers([.command, .shift])
  input.modifiers([.shift])
  input.modifiers([])
  requireTest(core.keys.suffix(6) == [16, 17, 18, -16, -17, -18])
  input.sendEscape()
  requireTest(core.keys.suffix(2) == [27, -27])
  func mouse(_ type: NSEvent.EventType, _ location: CGPoint? = nil) -> Bool {
    if type == .rightMouseDown || type == .rightMouseUp {
      let event = CGEvent(
        mouseEventSource: nil, mouseType: type == .rightMouseDown ? .rightMouseDown : .rightMouseUp,
        mouseCursorPosition: .zero, mouseButton: .right)!
      return input.pointer(NSEvent(cgEvent: event)!, point: location, preferences: prefs)
    }
    let e = NSEvent.mouseEvent(
      with: type, location: .zero, modifierFlags: [], timestamp: 0,
      windowNumber: app.lobby.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 0
    )!
    return input.pointer(e, point: location, preferences: prefs)
  }
  requireTest(!mouse(.leftMouseDown) && mouse(.leftMouseDown, point(50, 50)))
  requireTest(mouse(.leftMouseUp, point(0, 0, up: true)) && core.absolute == [1, -1])
  for i in 0..<20 {
    requireTest(input.capture(in: app.lobby, recovering: true))
    requireTest(cursor.active && input.captured)
    requireTest(mouse(.leftMouseDragged))
    if i % 2 == 0 { requireTest(mouse(.leftMouseUp)) }
    requireTest(mouse(.leftMouseDown) && mouse(.leftMouseUp))
    input.key(87, down: true, preferences: prefs)
    input.modifiers(.shift)
    input.reset()
    input.reset()
    requireTest(!cursor.active && !input.captured && core.keys.suffix(2) == [87, 16])
  }
  requireTest(
    cursor.releases == 20 && core.relative == Array(repeating: [1, -1], count: 20).flatMap { $0 })
  requireTest(core.absolute == [1, -1])
  requireTest(input.capture(in: app.lobby, recovering: false))
  let move = CGEvent(
    mouseEventSource: nil, mouseType: .mouseMoved, mouseCursorPosition: .zero, mouseButton: .left)!
  move.setIntegerValueField(.mouseEventDeltaX, value: 4)
  move.setIntegerValueField(.mouseEventDeltaY, value: -2)
  requireTest(input.pointer(NSEvent(cgEvent: move)!, point: nil, preferences: prefs))
  requireTest(core.deltas == [CGPoint(x: 12, y: 6)])
  for type in [CGEventType.otherMouseDown, .otherMouseUp] {
    let side = CGEvent(
      mouseEventSource: nil, mouseType: type, mouseCursorPosition: .zero,
      mouseButton: CGMouseButton(rawValue: 3)!)!
    requireTest(input.pointer(NSEvent(cgEvent: side)!, point: nil, preferences: prefs))
  }
  requireTest(core.keys.suffix(2) == [65, -65] && core.relative.count == 40)
  input.reset()
  cursor.available = false
  requireTest(!input.capture(in: app.lobby, recovering: false) && !input.captured)
  requireTest(mouse(.leftMouseDown, point(40, 40)) && mouse(.leftMouseUp, point(40, 40)))
  requireTest(core.absolute == [1, -1, 1, -1])
  prefs.bindings[.keyboard(74)] = .mouse(.left)
  prefs.bindings[.mouse(.right)] = .keyboard(69)
  prefs.bindings[.mouse(.middle)] = .mouse(.right)
  let middle = point(640, 380)!
  core.absolute.removeAll()
  input.key(74, down: true, preferences: prefs)
  input.key(74, down: false, preferences: prefs)
  requireTest(core.absolute.isEmpty)
  input.key(74, down: true, preferences: prefs, point: middle)
  input.key(74, down: true, preferences: prefs, point: middle)
  requireTest(mouse(.leftMouseDown, middle) && mouse(.leftMouseUp, middle))
  requireTest(core.absolute == [1])
  input.key(74, down: false, preferences: prefs)
  requireTest(core.absolute == [1, -1])
  requireTest(mouse(.rightMouseDown, middle) && mouse(.rightMouseUp))
  requireTest(core.keys.suffix(2) == [69, -69])
  cursor.available = true
  requireTest(input.capture(in: app.lobby, recovering: false))
  core.relative.removeAll()
  requireTest(mouse(.leftMouseDown))
  input.key(74, down: true, preferences: prefs)
  input.key(74, down: false, preferences: prefs)
  requireTest(core.relative == [1])
  requireTest(mouse(.leftMouseUp) && core.relative == [1, -1])
  for type in [CGEventType.otherMouseDown, .otherMouseUp] {
    let event = CGEvent(
      mouseEventSource: nil, mouseType: type, mouseCursorPosition: .zero, mouseButton: .center)!
    requireTest(input.pointer(NSEvent(cgEvent: event)!, point: nil, preferences: prefs))
  }
  requireTest(core.relative == [1, -1, 3, -3] && core.absolute == [1, -1])
  prefs.bindings[.keyboard(74)] = .keyboard(16)
  input.modifiers(.shift)
  input.key(74, down: true, preferences: prefs)
  input.modifiers([])
  input.key(74, down: false, preferences: prefs)
  requireTest(core.keys.suffix(3) == [-69, 16, -16])
  input.reset()
}

@MainActor private func testInputSettings(_ model: Library) {
  let store = model.inputDefaults
  defer {
    store.removeObject(forKey: InputConfiguration.storageKey)
    store.removeObject(forKey: InputConfiguration.legacyKey)
  }
  requireTest(Set(BindingGroup.allCases.flatMap(\.targets)) == InputBinding.targets)
  store.set(Data([1, 2]), forKey: InputConfiguration.storageKey)
  requireTest(InputConfiguration.load(store).effective(nil) == InputPreferences())
  store.removeObject(forKey: InputConfiguration.storageKey)
  let old = Data(
    #"{"sensitivity":155,"invertY":true,"invertScroll":false,"gameEsc":true,"gameF11":false,"mappings":[257,65,74,87,999,3]}"#
      .utf8)
  store.set(old, forKey: InputConfiguration.legacyKey)
  var config = InputConfiguration.load(store)
  var base = config.effective(nil)
  requireTest(base.sensitivity == 155 && base.invertY && base.gameEsc)
  requireTest(
    base.bindings[.mouse(.side5)] == .keyboard(65) && base.bindings[.keyboard(74)] == .keyboard(87))
  requireTest(
    store.data(forKey: InputConfiguration.legacyKey) == old
      && InputConfiguration.load(store).effective(nil) == base)
  let a = model.games[0]
  let b = model.games[1]
  var custom = base
  custom.sensitivity = 65
  custom.bindings[.keyboard(74)] = .mouse(.left)
  custom.bindings[.mouse(.left)] = nil
  config.update(custom, for: a.id)
  base.invertScroll = true
  base.sensitivity = 100
  config.update(base, for: nil)
  requireTest(config.save(store))
  config = InputConfiguration.load(store)
  custom.invertScroll = true
  requireTest(config.effective(a.id) == custom && config.effective(b.id) == base)
  requireTest(config.games[a.id]?.changes.count == 2)
  config.update(base, for: a.id)
  requireTest(config.games.isEmpty)
  model.focus = SettingRow.controls.rawValue
  model.navigate(.confirm)
  let editor = model.controls
  requireTest(model.panel == .controls && editor.scope == nil)
  model.navigate(.previous)
  model.navigate(.right)
  requireTest(editor.draft.sensitivity == 105 && model.input.sensitivity == 100)
  for _ in 0..<20 { model.navigate(.left) }
  requireTest(editor.draft.sensitivity == 25)
  model.requestControls(.scope(a.id))
  model.answerControls(0)
  requireTest(editor.scope == nil && editor.dirty)
  model.requestControls(.scope(a.id))
  model.answerControls(1)
  requireTest(editor.scope == a.id && !editor.dirty)
  model.navigate(.right)
  model.navigate(.confirm)
  func type(_ code: UInt16) {
    let e = NSEvent.keyEvent(
      with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0,
      context: nil,
      characters: "", charactersIgnoringModifiers: "", isARepeat: false, keyCode: code)!
    requireTest(model.controlsEvent(e))
  }
  type(53)
  requireTest(editor.recording == nil && !editor.dirty)
  model.navigate(.confirm)
  type(38)
  requireTest(editor.prompt != nil && !editor.dirty)
  model.navigate(.right)
  model.navigate(.confirm)
  requireTest(editor.draft.sources(for: .mouse(.left)) == [.mouse(.left), .keyboard(74)])
  editor.changedOnly = true
  requireTest(Set(editor.targets) == [.mouse(.left), .keyboard(74)])
  editor.query = "鼠标左键"
  requireTest(editor.targets == [.mouse(.left)])
  model.requestControls(.scope(b.id))
  model.answerControls(2)
  requireTest(editor.scope == b.id && editor.draft == InputPreferences())
  requireTest(InputConfiguration.load(store).effective(a.id).target(.keyboard(74)) == .mouse(.left))
  model.requestControls(.scope(a.id))
  editor.restore(.mouse(.left))
  requireTest(editor.draft == InputPreferences())
  model.navigate(.cancel)
  model.answerControls(1)
  requireTest(model.panel == .settings)
  model.pick(a)
  model.navigate(.up)
  model.navigate(.left)
  model.navigate(.confirm)
  requireTest(model.panel == .controls && model.controls.scope == a.id)
  model.controls.prompt = .reset
  model.answerControls(1)
  model.navigate(.start)
  requireTest(model.panel == .detail && model.inputConfig.games.isEmpty)
  model.panel = .settings
  model.openControls(nil)
  for _ in BindingGroup.allCases {
    let current = model.controls
    let count = current.group == .options ? 5 : current.targets.count
    for _ in 0..<(count + 3) { model.navigate(.down) }
    requireTest(current.row == 0)
    model.navigate(.next)
  }
  model.navigate(.up)
  model.navigate(.right)
  requireTest(model.controls.row == -1 && model.controls.scope == a.id)
  model.navigate(.right)
  requireTest(model.controls.row == -1 && model.controls.scope == b.id)
  model.navigate(.cancel)
  requireTest(model.panel == .settings)
}

@MainActor private func testAvatarAndMetrics(_ model: Library, _ core: MockCore) {
  for link in [
    nil, "", "  ", "http://example.invalid/1", "file:///tmp/avatar",
    "https://user:pwd@example.invalid/pic",
  ] {
    requireTest(Avatar.remoteURL(link) == nil)
  }
  requireTest(Avatar.remoteURL(" https://example.invalid/pic ")?.host == "example.invalid")
  model.refreshAvatar()
  requireTest(model.avatarURL == nil)
  for size: CGFloat in [36, 44, 54] {
    let view = NSHostingView(rootView: Avatar(url: nil, size: size))
    requireTest(view.fittingSize == CGSize(width: size, height: size))
  }
  requireTest(NSImage(systemSymbolName: GameAction.hud.icon, accessibilityDescription: nil) != nil)
  for ms in [-1, 0, 99, 100, 165, 50] {
    core.latency = ms
    let metrics = StreamMetrics(core.status)
    requireTest(metrics.resolution == "1920 × 1080" && metrics.fps == 60 && metrics.lost == 2)
    requireTest(metrics.rtt == (ms < 0 ? nil : ms) && metrics.highLatency == (ms >= 100))
    let size = NSHostingView(rootView: PerformanceHUD(metrics: metrics)).fittingSize
    requireTest(size.width < 600 && size.height <= 34)
  }
  let unavailable = StreamMetrics(["fps": "-1", "rttMs": "unknown"])
  requireTest(unavailable.fps == nil && unavailable.rtt == nil && !unavailable.highLatency)
  core.latency = 38
}

@MainActor func runOfflineTests(_ app: Application) {
  let model = app.model!
  let core = model.core as! MockCore
  testDesktopInput(app, core)
  testAvatarAndMetrics(model, core)
  precondition(
    model.games.count > 10 && model.settings["quality"] == 2 && model.settings["strength"] == 75)
  // Both actions stay content-sized even when their parent offers an entire row.
  for immersive in [false, true] {
    for preview in [true, false] {
      let style = ActionStyle.game(immersive: immersive, overArtwork: preview)
      let button = Button(
        preview ? "游戏详情" : "启动游戏",
        systemImage: preview ? "arrow.up.right" : "play.fill"
      ) {}
      .buttonStyle(style)
      let size = NSHostingView(rootView: button).fittingSize
      let expected: CGFloat = preview ? (immersive ? 48 : 44) : (immersive ? 44 : 40)
      precondition(size.height == expected && (120...180).contains(size.width))
    }
  }
  let standardButton = Button("完成") {}.buttonStyle(ActionStyle())
  precondition(NSHostingView(rootView: standardButton).fittingSize.height == 36)
  for quality in Library.qualities.indices {
    model.settings["quality"] = quality
    precondition(model.qualityLabel == Library.qualities[quality])
  }
  model.settings["quality"] = 2
  let portrait = CGSize(width: 600, height: 900)
  for frame in [
    CGSize(width: 860, height: 190), CGSize(width: 1120, height: 280),
    CGSize(width: 1920, height: 500),
  ] {
    let limit = (1.5 * frame.width - frame.height) / 2
    precondition(BannerCrop.offset(image: portrait, frame: frame, focus: 0) == limit)
    precondition(BannerCrop.offset(image: portrait, frame: frame, focus: 1) == -limit)
    precondition(BannerCrop.offset(image: portrait, frame: frame, focus: 0.5) == 0)
    precondition(
      BannerCrop.offset(image: CGSize(width: 2000, height: 100), frame: frame, focus: 0.1) == 0)
  }
  precondition(BannerCrop.focus(for: "https://example.invalid/unknown.jpg") == 0.42)
  let a = model.games[0]
  let b = model.games[1]
  precondition(a.videoUrl == "")
  for url in [
    "", "file:///tmp/test.mp4", "http://example.org/test.mp4",
    "https://example.org/bad.WEBM?q=1", "https://user@example.org/video.mp4",
  ] {
    precondition(PreviewSource(id: a.id, link: url) == nil)
  }
  let link = "https://example.org/preview.mp4?version=2"
  precondition(PreviewSource(id: a.id, link: link)?.url.absoluteString == link)
  let files = HomeArtwork(game: a, portrait: core.coverPath(a.id))
  precondition(Set([files.portrait, files.title, files.scene]).count == 3)
  for size in [
    CGSize(width: 860, height: 490), CGSize(width: 1120, height: 686),
    CGSize(width: 1920, height: 945),
  ] {
    for rows in 1...2 {
      let layout = HomeLayout(size: size, console: size.width > 1200, rows: rows)
      let rowHeight = layout.width / HomeLayout.ratio + layout.heading + 18
      precondition(
        layout.heroHeight + CGFloat(rows) * rowHeight + layout.bottom <= size.height + 0.1)
    }
  }
  precondition(model.homeRows == [.latest] && model.latestGames == Array(model.games.prefix(10)))
  precondition(!model.connected && !model.tools.contains(.mode))
  model.navigate(.start)
  precondition(!model.immersive)
  model.updateController(true, name: "Test")
  precondition(model.tools.contains(.mode))
  precondition(model.targetMode == "主机模式")
  for name in ["Xbox Wireless Controller", "Nintendo Switch Pro", "DualSense"] {
    model.updateController(true, name: name)
    for layout in [0, 1, 2] {
      model.settings["layout"] = layout
      for key in [Pad.start, .previous, .next, .confirm, .cancel, .x, .y] {
        precondition(
          NSImage(systemSymbolName: model.glyph(key), accessibilityDescription: nil) != nil)
      }
    }
  }
  precondition(model.glyph(.confirm) == "xmark.circle")
  model.updateController(true, name: "Nintendo Switch Pro")
  model.settings["layout"] = 0
  precondition(model.glyph(.confirm) == "a.circle" && model.glyph(.start) == "plus.circle")
  model.lobbyFocus = .tool(.mode)
  model.updateController(false, name: "")
  precondition(model.lobbyFocus == .games && !model.tools.contains(.mode))
  model.updateController(true, name: "Test")
  core.authenticated = false
  model.openAccount()
  precondition(model.panel == .login && core.loginCount == 1)
  model.dismiss()
  core.authenticated = true
  core.recentIDs = [a.id, a.id]
  model.reload()
  precondition(model.homeRows == [.recent, .latest] && model.homeGames == [a])
  precondition(model.latestGames == Array(model.games.prefix(10)))
  core.deferProfile = true
  model.navigate(.back)
  precondition(model.panel == .profile && model.player.profileBusy)
  let closing = model.player
  model.navigate(.cancel)
  model.panelClosed()
  precondition(closing.profileBusy && closing.historyGames == [a])
  core.deferProfile = false
  model.openAccount()
  core.delayedProfile?(nil)
  precondition(closing !== model.player && closing.profileBusy)
  precondition(
    model.player.profile?.hpMinutes == 80 && model.player.history[a.id]?.duration == "1 小时 2 分钟")
  precondition(model.player.historyGames == [a] && core.loginCount == 1)
  let populated = model.player
  model.dismiss()
  model.panelClosed()
  precondition(populated.profile?.hp == 800 && populated.history[a.id]?.seconds == 3750)
  model.openAccount()
  precondition(populated !== model.player)
  core.offline = true
  model.navigate(.down)
  model.navigate(.confirm)
  precondition(
    model.player.profile == nil && model.player.history.isEmpty && !model.player.profileBusy)
  core.offline = false
  model.navigate(.confirm)
  precondition(model.player.profile?.mp == 450)
  model.navigate(.down)
  model.navigate(.confirm)
  precondition(model.panel == .detail && model.detail == a && core.starts == 0)
  model.dismiss()
  var keys = PadRepeat()
  precondition(keys.read(8, at: 1) == .right && keys.read(8, at: 1.1) == nil)
  precondition(keys.read(8, at: 1.4) == .right && keys.read(0, at: 2) == nil)
  model.navigate(.right)
  precondition(model.selected == a.id && model.homeGames == [a])
  model.navigate(.up)
  model.navigate(.right)
  model.navigate(.right)
  model.navigate(.confirm)
  precondition(model.panel == .settings && model.lobbyFocus == .tool(.settings))
  model.navigate(.cancel)
  model.navigate(.down)
  precondition(model.lobbyFocus == .games && model.selected == a.id)
  model.navigate(.down)
  precondition(model.homeRow == .latest && model.selected == a.id)
  model.navigate(.right)
  precondition(model.selected == b.id)
  model.choose(.recent)
  precondition(model.selected == a.id)
  precondition(model.selection(in: .latest) == b.id && model.selection(in: .recent) == a.id)
  model.moveCover(1, in: .latest)
  precondition(model.homeGame == model.games[2] && model.selection(in: .recent) == a.id)
  model.navigate(.left)
  model.choose(.latest)
  precondition(model.selected == b.id)
  model.immersive = true
  precondition(model.targetMode == "桌面模式")
  model.navigate(.next)
  precondition(model.page == .library && model.immersive)
  model.navigate(.left)
  precondition(model.lobbyFocus == .categories)
  model.navigate(.down)
  precondition(
    model.shelf == model.shelves[1] && model.filtered.allSatisfy { $0.tags.contains(model.shelf) })
  model.navigate(.right)
  precondition(model.lobbyFocus == .games)
  model.navigate(.next)
  precondition(model.page == .favorites && model.filtered.isEmpty && model.immersive)
  model.navigate(.next)
  precondition(model.page == .home && model.selected == b.id && model.immersive)
  model.immersive = false
  for _ in 0..<100 {
    for page in Page.allCases {
      model.selectPage(page)
      precondition(model.page == page && model.showingGrid == (page != .home))
    }
  }
  model.selectPage(.home)
  precondition(model.homeRow == .latest && model.selected == b.id)
  model.navigate(.confirm)
  precondition(model.panel == .detail && model.detail == b && model.focus == 0)
  model.navigate(.left)
  precondition(model.focus == 1)
  model.navigate(.confirm)
  precondition(model.favorites.contains(b.id) && core.starts == 0)
  model.navigate(.confirm)
  precondition(
    !model.favorites.contains(b.id) && !core.favorites.contains(b.id) && model.message.isEmpty)
  model.navigate(.right)
  precondition(model.focus == 0)
  model.navigate(.up)
  precondition(model.focus == 2)
  model.navigate(.down)
  precondition(model.focus == 0)
  model.navigate(.up)
  model.navigate(.confirm)
  precondition(model.panel == nil && core.starts == 0)
  model.navigate(.x)
  precondition(model.panel == .search)
  model.query = "尼尔"
  precondition(!model.filtered.isEmpty)
  model.query = "NIER"
  precondition(!model.filtered.isEmpty)
  let match = model.filtered[0]
  model.navigate(.next)
  precondition(model.focus == Library.keyboard.count)
  model.navigate(.confirm)
  precondition(model.detail == match && model.panel == .detail && core.starts == 0)
  model.navigate(.cancel)
  model.navigate(.cancel)
  precondition(model.query.isEmpty && model.selected == b.id && !model.showingGrid)
  model.selectPage(.favorites)
  model.query = "NIER"
  precondition(model.filtered.contains(match))
  model.navigate(.cancel)
  precondition(model.filtered.isEmpty)
  model.selectPage(.library)
  let previous = model.selected
  let category = model.shelf
  model.navigate(.x)
  model.query = "NIER"
  precondition(!model.showsCategories && model.searchPreview.contains(match))
  model.navigate(.cancel)
  precondition(model.showsCategories && model.shelf == category && model.selected == previous)
  model.selectPage(.home)
  model.selectPage(.favorites)
  precondition(model.emptyActionTitle == "查看全部游戏")
  model.navigate(.confirm)
  precondition(model.page == .library && model.shelf == model.shelves[0])
  model.query = "zzzzzzzzmissing-123"
  precondition(model.filtered.isEmpty && model.emptyActionTitle == "清除搜索")
  model.navigate(.confirm)
  precondition(model.query.isEmpty && !model.filtered.isEmpty)
  model.selectPage(.home)
  core.recentIDs = []
  model.reload()
  precondition(model.homeRows == [.latest] && model.homeGames.count == 10)
  model.navigate(.y)
  testInputSettings(model)
  model.focus = SettingRow.stats.rawValue
  model.navigate(.right)
  requireTest(model.showsHUD && core.settings["stats"]?.boolValue == true)
  model.navigate(.confirm)
  requireTest(!model.showsHUD && core.settings["stats"]?.boolValue == false)
  model.focus = SettingRow.done.rawValue
  model.navigate(.left)
  requireTest(model.panel == .settings)
  model.focus = SettingRow.gamepad.rawValue
  model.navigate(.confirm)
  requireTest(model.panel == .gamepad && model.focus == SettingRow.layout.rawValue)
  model.focus = SettingRow.strength.rawValue
  model.navigate(.left)
  requireTest(core.settings["strength"]?.intValue == 70)
  let slider = PercentControl(frame: NSRect(x: 0, y: 0, width: 220, height: 24))
  slider.maxValue = 100
  slider.changed = { model.change("strength", $0) }
  slider.track(NSPoint(x: 110, y: 12))
  requireTest(core.settings["strength"]?.intValue == 50)
  slider.track(NSPoint(x: 220, y: 12))
  requireTest(core.settings["strength"]?.intValue == 100)
  model.dismiss()
  model.launch(a)
  requireTest(app.game != nil && model.session == .connecting(a))
  model.launch(a)
  model.launch(b)
  requireTest(core.starts == 1)
  app.lastStatus = 0
  app.tick()
  requireTest(model.session == .playing(a) && !model.showsHUD && model.hud?.rtt == 38)
  model.panel = .settings
  model.focus = SettingRow.controls.rawValue
  model.navigate(.confirm)
  requireTest(model.controls.scope == a.id)
  model.controls.draft.sensitivity = 85
  model.controls.draft.bindings[.keyboard(74)] = .mouse(.left)
  model.finishControls(.scope(b.id), save: true)
  requireTest(model.input.sensitivity == 85 && model.controls.draft.sensitivity == 100)
  model.controls.draft.sensitivity = 130
  model.finishControls(.close, save: true)
  requireTest(model.input.sensitivity == 85)
  model.dismiss()
  let testInput = DesktopInput(core, cursor: TestCursor())
  app.desktop = testInput
  let notifications: [(Notification.Name, (Notification) -> Void)] = [
    (NSWindow.willEnterFullScreenNotification, app.windowWillEnterFullScreen),
    (NSWindow.willMiniaturizeNotification, app.windowWillMiniaturize),
    (NSWindow.didResignKeyNotification, app.windowDidResignKey),
  ]
  for (name, callback) in notifications {
    requireTest(testInput.capture(in: app.game!, recovering: false))
    testInput.key(74, down: true, preferences: model.input)
    let before = core.releases
    callback(Notification(name: name, object: app.game))
    requireTest(core.releases > before && !testInput.captured)
    let sent = core.relative.count
    testInput.key(74, down: false, preferences: model.input)
    requireTest(core.relative.count == sent)
    app.windowDidEnterFullScreen(
      Notification(name: NSWindow.didEnterFullScreenNotification, object: app.game))
  }
  requireTest(testInput.capture(in: app.game!, recovering: false))
  testInput.key(74, down: true, preferences: model.input)
  model.updateController(false, name: "")
  model.updateController(true, name: "Test")
  testInput.key(74, down: false, preferences: model.input)
  requireTest(core.relative.suffix(2) == [1, -1])
  testInput.key(74, down: true, preferences: model.input)
  requireTest(model.session.request(a.id).title == "返回游戏")
  requireTest(!model.session.request(b.id).enabled && !Session.ending(a).request(a.id).enabled)
  app.cancel()
  requireTest(model.paused && model.pauseIndex == 0 && !testInput.captured)
  app.gameMenuInput(.down)
  requireTest(model.pauseChoice == .pointer)
  app.gameMenuInput(.down)
  app.gameMenuInput(.down)
  requireTest(model.pauseChoice == .hud)
  app.gameMenuInput(.confirm)
  requireTest(model.paused && model.showsHUD && core.settings["stats"]?.boolValue == true)
  app.gameMenuInput(.left)
  requireTest(model.paused && !model.showsHUD && model.pauseChoice == .hud)
  app.gameMenuInput(.right)
  requireTest(model.showsHUD && core.settings["stats"]?.boolValue == true)
  core.latency = 140
  app.lastStatus = 0
  app.tick()
  requireTest(model.hud?.highLatency == true && app.hudItem.state == .on)
  core.latency = 38
  app.lastStatus = 0
  app.tick()
  requireTest(model.hud?.highLatency == false)
  app.gameMenuInput(.down)
  app.gameMenuInput(.down)
  requireTest(model.pauseChoice == .stop)
  app.gameMenuInput(.confirm)
  app.menuChoice(.stop)
  requireTest(model.confirming && core.stops == 0)
  app.gameMenuInput(.cancel)
  requireTest(!model.confirming && model.paused && core.stops == 0)
  app.gameMenuInput(.cancel)
  requireTest(!model.paused && model.session == .playing(a))
  model.pick(b)
  model.navigate(.confirm)
  requireTest(model.panel == .detail && core.starts == 1)
  model.dismiss()
  model.openAccount()
  requireTest(model.panel == .profile && !model.canReauthenticate)
  model.dismiss()
  model.launch(b)
  requireTest(core.starts == 1 && model.session == .playing(a))
  requireTest(app.windowShouldClose(app.game!) == false && model.confirming && !model.endFocused)
  app.gameMenuInput(.confirm)
  requireTest(!model.confirming && core.stops == 0)
  core.failRelease = true
  requireTest(testInput.capture(in: app.game!, recovering: false))
  testInput.key(74, down: true, preferences: model.input)
  app.askToEnd()
  requireTest(!testInput.captured)
  app.desktop = DesktopInput(core)
  app.gameMenuInput(.right)
  app.gameMenuInput(.confirm)
  requireTest(core.stops == 1 && app.game == nil)
  model.launch(b)
  requireTest(core.starts == 1 && model.panel == .recovery)
  model.retry()
  requireTest(model.session == .idle && Session.ending(a).request(b.id) == .wait)
  model.launch(b)
  requireTest(model.input.sensitivity == 130 && model.showsHUD && model.hud == nil)
  app.end()
  requireTest(model.input.sensitivity == 100)
  requireTest(core.starts == 2 && core.stops == 2 && model.session == .idle)
  Task { @MainActor in
    do {
      try await testHomePreview(app)
      if ProcessInfo.processInfo.environment["LEVELUP_INPUT_SNAPSHOTS"] == "1" {
        try await testInputViews(app)
      }
      requireTest(core.starts == 2)
      if ProcessInfo.processInfo.environment["LEVELUP_HUD_SNAPSHOTS"] == "1" {
        try await testHUDViews(app, game: a)
      }
      if ProcessInfo.processInfo.environment["LEVELUP_TEST_SYSTEM_CURSOR"] == "1" {
        try await testSystemCursor(app, game: a)
      }
      model.inputDefaults.removeObject(forKey: InputConfiguration.storageKey)
      print(
        "PASS: catalog \(model.games.count), avatar fallback, HUD and latency, account, history, navigation, controls, single session, bidirectional bindings, per-game settings, migration, desktop input, 20 capture cycles, muted preview"
      )
      fflush(stdout)
      NSApp.terminate(nil)
    } catch {
      print("FAIL: \(error)")
      fflush(stdout)
      exit(1)
    }
  }
}

// Two seconds of generated frames. No accounts, network requests or bundled media.
private func makePreviewClip(_ url: URL) async throws {
  let writer = try AVAssetWriter(outputURL: url, fileType: .mp4)
  let input = AVAssetWriterInput(
    mediaType: .video,
    outputSettings: [
      AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: 320, AVVideoHeightKey: 180,
    ])
  let buffers = AVAssetWriterInputPixelBufferAdaptor(
    assetWriterInput: input,
    sourcePixelBufferAttributes: [
      kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA
    ])
  writer.add(input)
  precondition(writer.startWriting())
  writer.startSession(atSourceTime: .zero)
  for i in 0..<48 {
    while !input.isReadyForMoreMediaData {
      if let error = writer.error { throw error }
      try await Task.sleep(for: .milliseconds(5))
    }
    var pixel: CVPixelBuffer?
    precondition(
      CVPixelBufferCreate(
        kCFAllocatorDefault, 320, 180, kCVPixelFormatType_32BGRA,
        nil, &pixel) == kCVReturnSuccess)
    let frame = pixel!
    CVPixelBufferLockBaseAddress(frame, [])
    memset(
      CVPixelBufferGetBaseAddress(frame), 60 + Int32(i * 3),
      CVPixelBufferGetBytesPerRow(frame) * 180)
    CVPixelBufferUnlockBaseAddress(frame, [])
    precondition(
      buffers.append(frame, withPresentationTime: CMTime(value: Int64(i), timescale: 24)))
  }
  input.markAsFinished()
  await writer.finishWriting()
  if let error = writer.error { throw error }
}

@MainActor private func testHomePreview(_ app: Application) async throws {
  let url = FileManager.default.temporaryDirectory.appendingPathComponent(
    UUID().uuidString + ".mp4")
  defer { try? FileManager.default.removeItem(at: url) }
  try await makePreviewClip(url)
  let source = PreviewSource(fixture: url)
  let model = app.model!
  let preview = model.preview
  func waitFor(_ phase: HomePreview.Phase) async throws {
    for _ in 0..<120 {
      if preview.phase == phase { return }
      try await Task.sleep(for: .milliseconds(50))
    }
    fatalError("Expected \(phase), got \(preview.phase), time \(preview.elapsed)")
  }
  preview.select(source, autoplay: true)
  try await Task.sleep(for: .milliseconds(120))
  precondition(preview.layer == nil && preview.phase == .ready)
  preview.select(nil, autoplay: false)
  try await Task.sleep(for: .milliseconds(800))
  precondition(preview.layer == nil && preview.source == nil)
  preview.select(source, autoplay: true)
  try await waitFor(.playing)
  precondition(preview.visible && preview.layer?.player?.isMuted == true)
  let audio = try await preview.layer?.player?.currentItem?.asset.loadTracks(withMediaType: .audio)
  precondition(audio?.isEmpty == true)
  precondition(model.tools.contains(.preview))
  model.lobbyFocus = .tool(.preview)
  model.navigate(.confirm)
  precondition(preview.expanded)
  model.navigate(.confirm)
  precondition(preview.phase == .paused && preview.layer?.player?.rate == 0)
  model.navigate(.cancel)
  precondition(!preview.expanded && model.panel == nil)
  preview.toggle()
  try await waitFor(.ended)
  precondition(preview.duration <= 2.1)
  preview.toggle()
  try await waitFor(.playing)
  let player = preview.layer?.player
  preview.select(nil, autoplay: false)
  precondition(
    player?.currentItem == nil && preview.layer == nil && !model.tools.contains(.preview))
  preview.select(PreviewSource(fixture: url.appendingPathExtension("missing")), autoplay: false)
  preview.toggleExpanded()
  try await waitFor(.failed)
  precondition(!preview.expanded && !preview.visible && preview.layer == nil)
  preview.select(nil, autoplay: false)
}

// Opt in only on an interactive desktop. Never post events to the system or open a cloud session.
@MainActor private func testSystemCursor(_ app: Application, game: Game) async throws {
  struct Failure: Error { let reason: String }
  let model = app.model!
  model.launch(game)
  NSApp.activate(ignoringOtherApps: true)
  app.showGame()
  defer { app.end() }
  for _ in 0..<40 {
    if app.sending { break }
    try await Task.sleep(for: .milliseconds(50))
  }
  guard app.sending, let window = app.game, let screen = NSScreen.screens.first else {
    throw Failure(reason: "Foreground game window required")
  }
  let original = NSEvent.mouseLocation
  defer {
    app.relinquish()
    CGWarpMouseCursorPosition(CGPoint(x: original.x, y: screen.frame.maxY - original.y))
  }
  func shortcut(_ character: String, _ code: UInt16, menu: Bool) -> Bool {
    let e = NSEvent.keyEvent(
      with: .keyDown, location: .zero, modifierFlags: [.shift, .command],
      timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
      context: nil,
      characters: character, charactersIgnoringModifiers: character, isARepeat: false, keyCode: code
    )!
    if !menu { return app.handle(e) == nil }
    return NSApp.mainMenu!.performKeyEquivalent(with: e)
  }
  for cycle in 0..<20 {
    let handled = shortcut("M", 46, menu: cycle >= 10)
    let captured = handled && app.desktop.captured
    let released = shortcut("M", 46, menu: cycle >= 10) && !app.desktop.captured
    app.desktop.reset()
    guard captured && released else {
      throw Failure(
        reason:
          "Cycle \(cycle), menu enabled \(app.inputMenu.item(at: 0)!.isEnabled), shortcut \(handled), capture \(captured), release \(released), hint \(model.inputHint)"
      )
    }
  }

  app.setCapture(true)
  let core = model.core as! MockCore
  let count = core.relative.count
  for kind in [NSEvent.EventType.keyDown, .keyUp] {
    let key = NSEvent.keyEvent(
      with: kind, location: .zero, modifierFlags: [],
      timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
      context: nil, characters: "j", charactersIgnoringModifiers: "j", isARepeat: false, keyCode: 38
    )!
    guard app.handle(key) == nil else {
      throw Failure(reason: "J was not consumed by the game window")
    }
  }
  guard core.relative.count == count + 2 && core.relative.suffix(2) == [1, -1] else {
    throw Failure(reason: "Saved J binding did not reach the relative mouse channel")
  }
  let paused = shortcut("P", 35, menu: false) && model.paused && !app.desktop.captured
  let resumed = shortcut("P", 35, menu: true) && !model.paused && app.desktop.captured
  app.showLibrary()
  let focusReleased = !app.desktop.captured && model.recoverPointer
  app.relinquish()
  guard paused && resumed && focusReleased else {
    throw Failure(reason: "Pause/resume/focus switch: \(paused) \(resumed) \(focusReleased)")
  }
  print(
    "PASS: 20 Core Graphics capture cycles, AppKit shortcuts, J to mouse, pause, resume, focus release"
  )
}

@MainActor private func testInputViews(_ app: Application) async throws {
  let model = app.model!
  let original = app.lobby.frame
  requireTest(app.lobby.minSize == NSSize(width: 860, height: 600))
  app.lobby.setFrame(
    NSRect(origin: original.origin, size: NSSize(width: 860, height: 600)), display: true)
  defer { app.lobby.setFrame(original, display: true) }
  model.openControls(model.games[0].id)
  let editor = model.controls
  editor.draft.bindings[.keyboard(74)] = .mouse(.left)
  editor.draft.bindings[.keyboard(75)] = .mouse(.right)
  try await Task.sleep(for: .milliseconds(500))
  guard let sheet = app.lobby.attachedSheet, let host = sheet.contentView else {
    throw CocoaError(.fileReadUnknown)
  }
  NSApp.activate(ignoringOtherApps: true)
  sheet.makeKey()
  for _ in 0..<30 {
    if sheet.isKeyWindow && model.visiblePanel == .controls { break }
    try await Task.sleep(for: .milliseconds(50))
  }
  print(
    "Lobby / controls", app.lobby.frame.size, host.bounds.size, sheet.isKeyWindow,
    model.visiblePanel as Any, model.panel as Any)
  requireTest(
    host.bounds.width <= app.lobby.frame.width && host.bounds.height <= app.lobby.frame.height)
  func press(_ code: UInt16) -> Bool {
    let event = NSEvent.keyEvent(
      with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0,
      windowNumber: sheet.windowNumber, context: nil, characters: "",
      charactersIgnoringModifiers: "", isARepeat: false, keyCode: code)!
    let consumed = app.handle(event) == nil
    if !consumed {
      print(
        "Unconsumed test event", code, event.window === sheet, NSApp.isActive, sheet.isKeyWindow)
    }
    return consumed
  }
  editor.recording = .init(target: .mouse(.left), previous: nil)
  requireTest(press(37) && editor.prompt != nil)
  requireTest(press(53) && editor.prompt == nil)
  requireTest(press(125) && editor.row == 1)
  editor.keyboardFocus = false
  for (label, scheme, group) in [
    ("light", NSAppearance.Name.aqua, BindingGroup.mouse), ("dark", .darkAqua, .mouse),
    ("options", .darkAqua, .options), ("letters", .aqua, .letters), ("dialog", .darkAqua, .mouse),
  ] {
    sheet.appearance = NSAppearance(named: scheme)
    editor.select(group)
    if label == "dialog" {
      editor.recording = .init(target: .mouse(.left), previous: nil)
      requireTest(press(37) && editor.prompt != nil)
    }
    try await Task.sleep(for: .milliseconds(250))
    host.layoutSubtreeIfNeeded()
    let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds)!
    host.cacheDisplay(in: host.bounds, to: rep)
    try rep.representation(using: .png, properties: [:])!.write(
      to: URL(fileURLWithPath: "build/b2-" + label + ".png"))
  }
  requireTest(press(53) && editor.prompt == nil)
  model.finishControls(.close, save: false)
  try await Task.sleep(for: .milliseconds(450))
  model.dismiss()
  try await Task.sleep(for: .milliseconds(450))
}

@MainActor private func testHUDViews(_ app: Application, game: Game) async throws {
  let model = app.model!
  let core = model.core as! MockCore
  func capture(_ host: NSView, _ label: String) throws {
    host.layoutSubtreeIfNeeded()
    let image = host.bitmapImageRepForCachingDisplay(in: host.bounds)!
    host.cacheDisplay(in: host.bounds, to: image)
    try image.representation(using: .png, properties: [:])!.write(
      to: URL(fileURLWithPath: "build/b3-" + label + ".png"))
  }
  let avatars = NSHostingView(
    rootView: HStack(spacing: 0) {
      HStack {
        Avatar(url: nil, size: 36)
        Avatar(url: nil, size: 54)
      }.padding().background(Color.white).environment(\.colorScheme, .light)
      HStack {
        Avatar(url: nil, size: 36)
        Avatar(url: nil, size: 54)
      }.padding().background(Color(white: 0.10)).environment(\.colorScheme, .dark)
    })
  avatars.setFrameSize(avatars.fittingSize)
  try capture(avatars, "avatars")
  model.panel = .settings
  try await Task.sleep(for: .milliseconds(600))
  guard let settings = app.lobby.attachedSheet?.contentView else {
    throw CocoaError(.fileReadUnknown)
  }
  try capture(settings, "settings")
  model.dismiss()
  try await Task.sleep(for: .milliseconds(450))
  model.launch(game)
  NSApp.activate(ignoringOtherApps: true)
  app.showGame()
  defer { app.end() }
  core.latency = 150
  try await Task.sleep(for: .milliseconds(600))
  guard let window = app.game, let host = window.contentView else {
    throw CocoaError(.fileReadUnknown)
  }
  app.cancel()
  model.pauseIndex = GameAction.allCases.firstIndex(of: .hud)!
  try await Task.sleep(for: .milliseconds(350))
  try capture(host, "paused")
  window.setContentSize(NSSize(width: 640, height: 360))
  try await Task.sleep(for: .milliseconds(300))
  try capture(host, "small")
  app.gameMenuInput(.confirm)
  requireTest(!model.showsHUD && model.paused)
  app.gameMenuInput(.confirm)
  core.latency = 37
  try await Task.sleep(for: .milliseconds(400))
  try capture(host, "normal")
  requireTest(app.hudItem.isEnabled && app.hudItem.state == .on)
  app.toggleHUD()
  app.tick()
  requireTest(!model.showsHUD && app.hudItem.state == .off && model.paused)
  app.toggleHUD()
  requireTest(model.showsHUD)
}
