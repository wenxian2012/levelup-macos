import AVFoundation
import SwiftUI

// This test target has no account data. All game operations use a local stand-in.
private final class MockCore: LUCore {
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
  override var status: [String: String] { ["hud": "1920 × 1080"] }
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

@MainActor func runOfflineTests(_ app: Application) {
  let model = app.model!
  let core = model.core as! MockCore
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
  for url in ["", "file:///tmp/test.mp4", "http://example.org/test.mp4",
              "https://example.org/bad.WEBM?q=1", "https://user@example.org/video.mp4"] {
    precondition(PreviewSource(id: a.id, link: url) == nil)
  }
  let link = "https://example.org/preview.mp4?version=2"
  precondition(PreviewSource(id: a.id, link: link)?.url.absoluteString == link)
  let files = HomeArtwork(game: a, portrait: core.coverPath(a.id))
  precondition(Set([files.portrait, files.title, files.scene]).count == 3)
  for size in [CGSize(width: 860, height: 490), CGSize(width: 1120, height: 686),
               CGSize(width: 1920, height: 945)] {
    for rows in 1...2 {
      let layout = HomeLayout(size: size, console: size.width > 1200, rows: rows)
      let rowHeight = layout.width / HomeLayout.ratio + layout.heading + 18
      precondition(layout.heroHeight + CGFloat(rows) * rowHeight + layout.bottom <= size.height + 0.1)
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
  model.focus = 11
  model.navigate(.left)
  precondition(model.panel == .settings)
  model.focus = 7
  model.navigate(.left)
  precondition(core.settings["strength"]?.intValue == 70)
  let slider = PercentControl(frame: NSRect(x: 0, y: 0, width: 220, height: 24))
  slider.maxValue = 100
  slider.changed = { model.change("strength", $0) }
  slider.track(NSPoint(x: 110, y: 12))
  precondition(core.settings["strength"]?.intValue == 50)
  slider.track(NSPoint(x: 220, y: 12))
  precondition(core.settings["strength"]?.intValue == 100)
  model.dismiss()
  model.launch(a)
  precondition(app.game != nil && model.session == .connecting(a))
  model.launch(a)
  model.launch(b)
  precondition(core.starts == 1)
  model.session = .playing(a)
  precondition(model.session.request(a.id).title == "返回游戏")
  precondition(!model.session.request(b.id).enabled && !Session.ending(a).request(a.id).enabled)
  app.cancel()
  precondition(model.paused && model.pauseIndex == 0)
  app.gameMenuInput(.down)
  precondition(model.pauseIndex == 1)
  app.gameMenuInput(.cancel)
  precondition(!model.paused && model.session == .playing(a))
  model.pick(b)
  model.navigate(.confirm)
  precondition(model.panel == .detail && core.starts == 1)
  model.dismiss()
  model.openAccount()
  precondition(model.panel == .profile && !model.canReauthenticate)
  model.dismiss()
  model.launch(b)
  precondition(core.starts == 1 && model.session == .playing(a))
  precondition(app.windowShouldClose(app.game!) == false && model.confirming && !model.endFocused)
  app.gameMenuInput(.confirm)
  precondition(!model.confirming && core.stops == 0)
  core.failRelease = true
  app.askToEnd()
  app.gameMenuInput(.right)
  app.gameMenuInput(.confirm)
  precondition(core.stops == 1 && app.game == nil)
  model.launch(b)
  precondition(core.starts == 1 && model.panel == .recovery)
  model.retry()
  precondition(model.session == .idle && Session.ending(a).request(b.id) == .wait)
  model.launch(b)
  app.end()
  precondition(core.starts == 2 && core.stops == 2 && model.session == .idle)
  Task { @MainActor in
    do {
      try await testHomePreview(app)
      precondition(core.starts == 2)
      print("PASS: catalog \(model.games.count), account, history, navigation, controls, single session, muted preview")
      fflush(stdout)
      NSApp.terminate(nil)
    } catch {
      fatalError("Home preview test: \(error)")
    }
  }
}

// Two seconds of generated frames. No accounts, network requests or bundled media.
private func makePreviewClip(_ url: URL) async throws {
  let writer = try AVAssetWriter(outputURL: url, fileType: .mp4)
  let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
    AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: 320, AVVideoHeightKey: 180,
  ])
  let buffers = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input,
    sourcePixelBufferAttributes: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA])
  writer.add(input)
  precondition(writer.startWriting())
  writer.startSession(atSourceTime: .zero)
  for i in 0..<48 {
    while !input.isReadyForMoreMediaData {
      if let error = writer.error { throw error }
      try await Task.sleep(for: .milliseconds(5))
    }
    var pixel: CVPixelBuffer?
    precondition(CVPixelBufferCreate(kCFAllocatorDefault, 320, 180, kCVPixelFormatType_32BGRA,
                                     nil, &pixel) == kCVReturnSuccess)
    let frame = pixel!
    CVPixelBufferLockBaseAddress(frame, [])
    memset(CVPixelBufferGetBaseAddress(frame), 60 + Int32(i * 3), CVPixelBufferGetBytesPerRow(frame) * 180)
    CVPixelBufferUnlockBaseAddress(frame, [])
    precondition(buffers.append(frame, withPresentationTime: CMTime(value: Int64(i), timescale: 24)))
  }
  input.markAsFinished()
  await writer.finishWriting()
  if let error = writer.error { throw error }
}

@MainActor private func testHomePreview(_ app: Application) async throws {
  let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mp4")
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
  precondition(player?.currentItem == nil && preview.layer == nil && !model.tools.contains(.preview))
  preview.select(PreviewSource(fixture: url.appendingPathExtension("missing")), autoplay: false)
  preview.toggleExpanded()
  try await waitFor(.failed)
  precondition(!preview.expanded && !preview.visible && preview.layer == nil)
  preview.select(nil, autoplay: false)
}
