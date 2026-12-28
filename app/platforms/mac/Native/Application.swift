import AppKit
import SwiftUI

@main @MainActor
final class Application: NSObject, NSApplicationDelegate, NSWindowDelegate {
  static func main() {
    let app = NSApplication.shared
    let delegate = Application()
    app.delegate = delegate
    app.setActivationPolicy(.regular)
    withExtendedLifetime(delegate) { app.run() }
  }
  var model: Library!
  var lobby: NSWindow!
  var game: NSWindow?
  var surface: LUVideoSurface?
  var events: Any?
  var clock: Timer?
  var activity: NSObjectProtocol?
  var repeatState = PadRepeat()
  var lastStatus: TimeInterval = 0
  var shouldQuit = false
  var modeItem: NSMenuItem?
  var changingSpace = false
  var restoreWindow = false
  var lastFlags: NSEvent.ModifierFlags = []

  func applicationDidFinishLaunching(_ notification: Notification) {
    #if OFFLINE_TESTS
      let core = offlineCore()
    #else
      let core = LUCore()
    #endif
    guard core.ownsLock else {
      let alert = NSAlert()
      alert.messageText = "无法打开游戏库"
      alert.informativeText = "请检查 LevelUp 是否已经运行，以及应用数据目录是否可写。"
      alert.runModal()
      NSApp.terminate(nil)
      return
    }
    model = Library(core: core)
    model.openGame = { [weak self] in self?.start($0) }
    model.showGame = { [weak self] in self?.showGame() }
    model.closeGame = { [weak self] in self?.askToEnd() }
    model.toggleLobby = { [weak self] in self?.toggleMode() }
    menus()
    lobby = window("LevelUp", 1120, 750)
    lobby.styleMask.insert(.fullSizeContentView)
    lobby.titleVisibility = .hidden
    lobby.titlebarAppearsTransparent = true
    lobby.titlebarSeparatorStyle = .none
    lobby.backgroundColor = .windowBackgroundColor
    let host = NSHostingView(rootView: Lobby(model: model))
    host.safeAreaRegions = []
    lobby.contentView = host
    lobby.minSize = NSSize(width: 860, height: 600)
    lobby.setFrameAutosaveName("LevelUpNative")
    lobby.makeKeyAndOrderFront(nil)
    NSApp.activate(ignoringOtherApps: true)
    events = NSEvent.addLocalMonitorForEvents(matching: [
      .keyDown, .keyUp, .flagsChanged, .mouseMoved,
      .leftMouseDown, .rightMouseDown, .otherMouseDown, .leftMouseUp, .rightMouseUp, .otherMouseUp,
      .leftMouseDragged, .rightMouseDragged, .otherMouseDragged, .scrollWheel,
    ]) { [weak self] event in
      guard let self else { return event }
      return self.handle(event)
    }
    setClock(60)
    #if OFFLINE_TESTS
      runOfflineTests(self)
    #else
      model.refresh()
    #endif
  }
  func window(_ title: String, _ width: Int, _ height: Int) -> NSWindow {
    let win = NSWindow(
      contentRect: NSRect(x: 0, y: 0, width: width, height: height),
      styleMask: [.titled, .resizable, .closable, .miniaturizable], backing: .buffered, defer: false
    )
    win.title = title
    win.center()
    win.collectionBehavior = [.fullScreenPrimary]
    win.isReleasedWhenClosed = false
    win.delegate = self
    return win
  }
  func setClock(_ fps: Double) {
    clock?.invalidate()
    let timer = Timer(timeInterval: 1 / fps, repeats: true) { [weak self] _ in
      MainActor.assumeIsolated { self?.tick() }
    }
    RunLoop.main.add(timer, forMode: .common)
    clock = timer
  }
  func menus() {
    let menu = NSMenu()
    func section(_ title: String) -> NSMenu {
      let item = menu.addItem(withTitle: title, action: nil, keyEquivalent: "")
      let submenu = NSMenu(title: title)
      item.submenu = submenu
      return submenu
    }
    let app = section("LevelUp")
    app.addItem(
      withTitle: "关于 LevelUp", action: #selector(NSApplication.orderFrontStandardAboutPanel(_:)),
      keyEquivalent: "")
    app.addItem(withTitle: "设置…", action: #selector(settings), keyEquivalent: ",").target = self
    app.addItem(.separator())
    app.addItem(
      withTitle: "隐藏 LevelUp", action: #selector(NSApplication.hide(_:)), keyEquivalent: "h")
    app.addItem(
      withTitle: "退出 LevelUp", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
    let edit = section("编辑")
    for (name, action, key) in [
      ("撤销", "undo:", "z"), ("剪切", "cut:", "x"), ("拷贝", "copy:", "c"),
      ("粘贴", "paste:", "v"), ("全选", "selectAll:", "a"),
    ] {
      edit.addItem(withTitle: name, action: Selector(action), keyEquivalent: key)
    }
    edit.addItem(withTitle: "搜索游戏", action: #selector(find), keyEquivalent: "f").target = self
    let view = section("显示")
    modeItem = view.addItem(withTitle: "切换到主机模式", action: #selector(toggleMode), keyEquivalent: "g")
    modeItem?.target = self
    modeItem?.isHidden = true
    view.addItem(
      withTitle: "切换全屏", action: #selector(NSWindow.toggleFullScreen(_:)), keyEquivalent: "f"
    )
    .keyEquivalentModifierMask = [.command, .control]
    let windows = section("窗口")
    windows.addItem(
      withTitle: "关闭窗口", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
    windows.addItem(
      withTitle: "最小化", action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m")
    windows.addItem(withTitle: "游戏库", action: #selector(showLibrary), keyEquivalent: "1").target =
      self
    windows.addItem(withTitle: "当前游戏", action: #selector(showGame), keyEquivalent: "2").target =
      self
    NSApp.windowsMenu = windows
    NSApp.mainMenu = menu
  }
  @objc func settings() {
    showLibrary()
    guard model.panel == nil else { return }
    model.previewMessage = ""
    model.panel = .settings
  }
  @objc func find() {
    showLibrary()
    NotificationCenter.default.post(name: .init("LevelUpFind"), object: nil)
  }
  @objc func showLibrary() {
    if lobby.isMiniaturized { lobby.deminiaturize(nil) }
    lobby.makeKeyAndOrderFront(nil)
  }
  @objc func showGame() {
    guard let game else { return }
    if game.isMiniaturized { game.deminiaturize(nil) }
    game.makeKeyAndOrderFront(nil)
  }
  @objc func toggleMode() {
    guard !changingSpace, model.panel == nil, model.connected || model.immersive else { return }
    showLibrary()
    model.immersive.toggle()
    if model.immersive { restoreWindow = !lobby.styleMask.contains(.fullScreen) }
    if restoreWindow {
      changingSpace = true
      lobby.toggleFullScreen(nil)
    }
  }
  func windowDidEnterFullScreen(_ notification: Notification) {
    if notification.object as? NSWindow === lobby { changingSpace = false }
  }
  func windowDidExitFullScreen(_ notification: Notification) {
    if notification.object as? NSWindow === lobby {
      changingSpace = false
      model.immersive = false
    }
  }
  func windowDidFailToEnterFullScreen(_ window: NSWindow) {
    changingSpace = false
    if window === lobby { model.immersive = false }
  }
  func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool
  {
    showLibrary()
    return true
  }
  func start(_ title: Game) {
    let window = window(title.name, 1152, 648)
    window.minSize = NSSize(width: 640, height: 390)
    window.acceptsMouseMovedEvents = true
    let screen = LUVideoSurface()
    surface = screen
    game = window
    let overlay = Stream(
      model: model, screen: screen, action: { [weak self] choice in self?.menuChoice(choice) })
    window.contentView = NSHostingView(rootView: overlay)
    activity = ProcessInfo.processInfo.beginActivity(
      options: [.userInitiatedAllowingIdleSystemSleep],
      reason: "保持当前云游戏的音视频和网络连接")
    showGame()
    setClock(120)
    if model.immersive {
      DispatchQueue.main.async { [weak self] in self?.game?.toggleFullScreen(nil) }
    }
  }
  func askToEnd() {
    guard game != nil, !model.session.ending else { return }
    showGame()
    model.core.releaseControls()
    model.confirming = true
    model.endFocused = false
  }
  func cancel() {
    if model.confirming {
      model.confirming = false
      shouldQuit = false
      model.endFocused = false
    } else if model.paused {
      model.paused = false
    } else if model.session.live {
      model.core.releaseControls()
      model.pauseIndex = 0
      model.paused = true
    } else {
      askToEnd()
    }
  }
  func menuChoice(_ index: Int) {
    if model.confirming {
      if index == 0 { cancel() } else { end() }
    } else {
      switch index {
      case 0: model.paused = false
      case 1: game?.toggleFullScreen(nil)
      case 2: settings()
      default: askToEnd()
      }
    }
  }
  func end(error: String = "") {
    guard let current = model.session.game, !model.session.ending else { return }
    model.session = .ending(current)
    model.confirming = false
    model.paused = false
    model.core.finish { [weak self] failure in
      guard let self else { return }
      if let activity = self.activity { ProcessInfo.processInfo.endActivity(activity) }
      self.activity = nil
      self.game?.delegate = nil
      self.game?.close()
      self.game = nil
      self.surface = nil
      self.setClock(60)
      self.model.session = failure.isEmpty ? .idle : .pending(self.model.core.pending)
      self.model.message = [error, failure].filter { !$0.isEmpty }.joined(separator: "  ")
      self.model.reload()
      if self.shouldQuit && failure.isEmpty {
        NSApp.terminate(nil)
        return
      }
      self.shouldQuit = false
      #if !OFFLINE_TESTS
        if failure.isEmpty && error.isEmpty { self.model.refresh() }
      #endif
      self.showLibrary()
      if !failure.isEmpty { self.model.panel = .recovery }
    }
  }
  func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
    guard game != nil else { return .terminateNow }
    shouldQuit = true
    askToEnd()
    return .terminateCancel
  }
  func applicationWillTerminate(_ notification: Notification) {
    model?.preview.select(nil, autoplay: false)
    clock?.invalidate()
    if let events { NSEvent.removeMonitor(events) }
    model?.core.cancelLogin()
    model?.core.releaseControls()
  }
  func windowShouldClose(_ sender: NSWindow) -> Bool {
    if sender === game {
      askToEnd()
      return false
    }
    return true
  }
  func windowDidResignKey(_ note: Notification) {
    if note.object as? NSWindow === lobby { model.lobbyActive = false }
    if note.object as? NSWindow === game {
      model.core.releaseControls()
      lastFlags = []
    }
  }
  func windowDidBecomeKey(_ note: Notification) {
    if note.object as? NSWindow === lobby { updateLobbyActivity() }
  }
  func windowDidChangeOcclusionState(_ note: Notification) {
    if note.object as? NSWindow === lobby { updateLobbyActivity() }
  }
  func applicationDidBecomeActive(_ notification: Notification) { updateLobbyActivity() }
  func applicationDidResignActive(_ notification: Notification) { model?.lobbyActive = false }
  private func updateLobbyActivity() {
    guard let lobby, let model else { return }
    model.lobbyActive = NSApp.isActive && lobby.isKeyWindow && !lobby.isMiniaturized
      && lobby.occlusionState.contains(.visible)
  }
  func windowDidMiniaturize(_ note: Notification) {
    if note.object as? NSWindow === game { model.core.suspend(true) }
  }
  func windowDidDeminiaturize(_ note: Notification) {
    if note.object as? NSWindow === game { model.core.suspend(false) }
  }
  var gameActive: Bool { game?.isKeyWindow == true && NSApp.isActive }
  var sending: Bool { gameActive && model.session.live && !model.paused && !model.confirming }
  func tick() {
    let time = ProcessInfo.processInfo.systemUptime
    if time - lastStatus >= 0.25 {
      lastStatus = time
      let connected = model.core.controllerConnected
      model.updateController(connected, name: model.core.controller)
      if modeItem?.isHidden == connected { modeItem?.isHidden = !connected }
      modeItem?.title = "切换到" + model.targetMode
      if !connected && model.immersive && !changingSpace && model.panel == nil {
        model.immersive = false
        if restoreWindow && lobby.styleMask.contains(.fullScreen) {
          changingSpace = true
          lobby.toggleFullScreen(nil)
        }
      }
      if let g = model.session.game, !model.session.ending {
        let stats = model.core.status
        if let failure = stats["error"] {
          end(error: failure)
          return
        }
        if let text = stats["stage"] { model.status = text }
        if let text = stats["hud"] {
          if !model.session.live { model.session = .playing(g) }
          model.hud = text
        }
      }
    }
    if let surface, model.session.live, game?.occlusionState.contains(.visible) == true {
      model.core.render(surface)
    }
    let bits = model.core.poll(sending)
    if bits == -1 {
      cancel()
      repeatState.held = 48
      return
    }
    guard let key = repeatState.read(bits, at: time), NSApp.isActive else { return }
    if gameActive {
      if model.paused || model.confirming {
        gameMenuInput(key)
      } else if !model.session.live && key == .cancel {
        askToEnd()
      }
    } else if lobby.isKeyWindow || lobby.attachedSheet?.isKeyWindow == true {
      guard model.visiblePanel == model.panel else { return }
      model.padMode = true
      model.navigate(key)
    }
  }
  func gameMenuInput(_ key: Pad) {
    switch key {
    case .cancel, .back: cancel()
    case .up, .left, .down, .right:
      if model.confirming {
        model.endFocused.toggle()
      } else {
        model.pauseIndex = (model.pauseIndex + ((key == .up || key == .left) ? 3 : 1)) % 4
      }
    case .confirm: menuChoice(model.confirming ? (model.endFocused ? 1 : 0) : model.pauseIndex)
    default: break
    }
  }
}
