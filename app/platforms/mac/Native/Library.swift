import Observation
import SwiftUI

struct Game: Identifiable, Decodable, Hashable {
  let id, name, full, cover, landscape, summary: String
  let videoUrl: String?
  let tags: [String]
}

enum Page: String, CaseIterable {
  case home = "主页"
  case library = "游戏库"
  case favorites = "收藏"
  var symbol: String {
    switch self {
    case .home: return "house.fill"
    case .library: return "square.grid.2x2.fill"
    case .favorites: return "heart.fill"
    }
  }
}

enum HomeRow: String {
  case recent = "最近游玩"
  case latest = "最新上架"
}
enum LobbyTool: CaseIterable { case mode, search, sync, settings, account, preview }
enum LobbyFocus: Equatable {
  case games, categories
  case tool(LobbyTool)
}

enum Panel: String, Identifiable {
  case detail, settings, login, profile, search, recovery, controls, gamepad
  var id: String { rawValue }
}

enum Pad: Int, CaseIterable {
  case up = 1
  case down = 2
  case left = 4
  case right = 8
  case start = 16
  case back = 32
  case previous = 256
  case next = 512
  case confirm = 4096
  case cancel = 8192
  case x = 16384
  case y = 32768
}

struct PadRepeat {
  var held = 0
  var next: TimeInterval = 0
  mutating func read(_ bits: Int, at time: TimeInterval) -> Pad? {
    let pressed = bits & ~held
    held = bits
    if pressed != 0 {
      next = time + 0.38
      return Pad.allCases.first { pressed & $0.rawValue != 0 }
    }
    if time >= next && bits & 15 != 0 {
      next = time + 0.115
      return Pad.allCases.first { bits & $0.rawValue & 15 != 0 }
    }
    return nil
  }
}

enum Session: Equatable {
  case idle
  case connecting(Game)
  case playing(Game)
  case ending(Game)
  case pending(String)
  var game: Game? {
    switch self {
    case .connecting(let g), .playing(let g), .ending(let g): return g
    default: return nil
    }
  }
  var ending: Bool {
    if case .ending = self { return true }
    return false
  }
  var live: Bool {
    if case .playing = self { return true }
    return false
  }
  enum Action {
    case launch, activate, occupied, wait, recover
    var title: String {
      switch self {
      case .activate: return "返回游戏"
      case .recover: return "处理会话"
      default: return "启动游戏"
      }
    }
    var enabled: Bool { self != .occupied && self != .wait }
    var notice: String? {
      switch self {
      case .launch: return nil
      case .occupied: return "请先结束正在运行的游戏"
      case .wait: return "正在结束云游戏…"
      case .recover: return "请先确认上次游戏已结束"
      case .activate: return "会话进行中，后台仍可能计时"
      }
    }
  }
  func request(_ id: String) -> Action {
    switch self {
    case .idle: return .launch
    case .pending: return .recover
    case .ending: return .wait
    case .connecting(let g), .playing(let g): return g.id == id ? .activate : .occupied
    }
  }
}

@MainActor @Observable final class Library {
  let core: LUCore
  var games = [Game]()
  var filtered = [Game]()
  private var initials = [String: String]()
  var favorites = Set<String>()
  var recent = [String]()
  var shelves = ["全部游戏"]
  private(set) var shelf = "全部游戏"
  private(set) var page = Page.home
  var query = "" {
    didSet {
      guard query != oldValue else { return }
      if oldValue.isEmpty { pageSelections[page] = selected }
      selected = query.isEmpty ? (pageSelections[page] ?? "") : ""
      lobbyFocus = .games
      filter()
    }
  }
  var showsCategories: Bool { page == .library && query.isEmpty }
  var targetMode: String { immersive ? "桌面模式" : "主机模式" }
  var selected = ""
  var lobbyFocus = LobbyFocus.games
  var showingGrid: Bool { page != .home || !query.isEmpty }
  let preview = HomePreview()
  var lobbyActive = false
  var previewSource: PreviewSource? {
    guard lobbyActive, !showingGrid, panel == nil, visiblePanel == nil,
      session == .idle, message.isEmpty, let game = homeGame
    else { return nil }
    return PreviewSource(id: game.id, link: game.videoUrl)
  }
  private(set) var homeRow = HomeRow.latest
  private(set) var latestGames = [Game]()
  var homeRows: [HomeRow] { recentGames.isEmpty ? [.latest] : [.recent, .latest] }
  func games(in row: HomeRow) -> [Game] { row == .recent ? recentGames : latestGames }
  private var rowSelections = [HomeRow: String]()
  private var pageSelections = [Page: String]()
  var homeGames: [Game] { games(in: homeRow) }
  var homeGame: Game? { homeGames.first { $0.id == selected } ?? homeGames.first }
  func selection(in row: HomeRow) -> String? {
    let list = games(in: row)
    let id = homeRow == row ? selected : rowSelections[row]
    return list.first { $0.id == id }?.id ?? list.first?.id
  }
  var gridTitle: String { page == .favorites ? page.rawValue : shelf }
  var columns = 4
  var immersive = false
  var padMode = false
  var connected = false
  var padName = ""
  var tools: [LobbyTool] {
    LobbyTool.allCases.filter {
      switch $0 {
      case .mode: return connected
      case .preview: return preview.source != nil
      default: return true
      }
    }
  }
  func updateController(_ available: Bool, name: String) {
    padName = name
    guard available != connected else { return }
    connected = available
    if !available {
      padMode = false
      lobbyFocus = .games
    }
  }
  func selectPage(_ next: Page) {
    lobbyFocus = .games
    if query.isEmpty { pageSelections[page] = selected }
    page = next
    query = ""
    selected = pageSelections[next] ?? ""
    filter()
  }
  var emptyActionTitle: String {
    if !query.isEmpty { return "清除搜索" }
    return games.isEmpty ? "重新同步" : "查看全部游戏"
  }
  func performEmptyAction() {
    guard filtered.isEmpty else { return }
    if !query.isEmpty {
      query = ""
    } else if games.isEmpty {
      if !syncBusy { refresh() }
    } else {
      selectPage(.library)
      category(shelves[0])
    }
  }
  func category(_ title: String) {
    guard page == .library, shelves.contains(title) else { return }
    shelf = title
    selected = ""
    filter()
  }
  func choose(_ row: HomeRow, id: String? = nil) {
    let list = games(in: row)
    guard !list.isEmpty else { return }
    if !showingGrid { rowSelections[homeRow] = selected }
    lobbyFocus = .games
    homeRow = row
    let target = id ?? rowSelections[row]
    selected = list.first { $0.id == target }?.id ?? list[0].id
  }
  func moveCover(_ step: Int, in row: HomeRow) {
    let list = games(in: row)
    guard !list.isEmpty else { return }
    let target = selection(in: row)
    let index = list.firstIndex { $0.id == target } ?? 0
    choose(row, id: list[min(list.count - 1, max(0, index + step))].id)
  }
  var account = ""
  var avatarURL: URL?
  private var avatarRequest = 0

  func refreshAvatar() {
    avatarRequest += 1
    let request = avatarRequest
    avatarURL = nil
    guard core.signedIn else { return }
    core.loadProfile { [weak self] data in
      guard let self, request == avatarRequest, core.signedIn, let data,
        let profile = try? JSONDecoder().decode(PlayerProfile.self, from: data)
      else { return }
      avatarURL = Avatar.remoteURL(profile.headImg)
    }
  }
  var recentGames = [Game]()
  // The sheet owns its instance through the last frame of dismissal.
  @MainActor @Observable final class Player {
    var profile: PlayerProfile?
    var history = [String: PlayRecord]()
    var historyGames = [Game]()
    var profileBusy = false
    var historyLoading = Set<String>()
  }
  private(set) var player = Player()
  var canReauthenticate: Bool { session == .idle && !retrying }
  var profileActions: Int { 2 + player.historyGames.count + (canReauthenticate ? 1 : 0) }
  var syncBusy = false
  private var syncAgain = false
  var message = ""
  var session = Session.idle {
    didSet {
      if oldValue.game?.id != session.game?.id { input = inputConfig.effective(session.game?.id) }
    }
  }
  var visiblePanel: Panel?
  var panel: Panel? {
    didSet {
      guard panel != nil else { return }
      focus = 0
      previewMessage = ""
    }
  }
  var focus = 0
  var detail: Game?
  var qr: NSImage?
  var loginMessage = ""
  var launchAfterLogin: Game?
  var settings = [String: Int]()
  var retrying = false
  var openGame: (Game) -> Void = { _ in }
  var showGame: () -> Void = {}
  var toggleLobby: () -> Void = {}
  var closeGame: () -> Void = {}
  var previewMessage = ""
  var status = ""
  var hud: StreamMetrics?
  var showsHUD: Bool { settings["stats"] == 1 }
  func setHUD(_ visible: Bool) {
    if visible != showsHUD { change("stats", visible ? 1 : 0) }
  }
  var paused = false
  var confirming = false
  var endFocused = false
  var controls = InputEditor()
  var pauseIndex = 0
  var pauseChoice: GameAction { GameAction.allCases[pauseIndex] }
  var gamePadHints = false
  var wantsCapture = false
  var recoverPointer = false
  var inputHint = ""
  let inputDefaults: UserDefaults
  var inputConfig: InputConfiguration
  var input: InputPreferences
  // SDL reports physical positions. Match the labels printed on the controller.
  func glyph(_ key: Pad) -> String {
    let name = padName.lowercased()
    let nintendo = ["nintendo", "switch", "joy-con", "joycon"].contains(where: name.contains)
    let sony = ["playstation", "dualsense", "dualshock", "ps4", "ps5"].contains(
      where: name.contains)
    let southConfirms = settings["layout"] == 2
    switch key {
    case .start: return nintendo ? "plus.circle" : "line.3.horizontal.circle"
    case .previous, .next:
      let side = key == .previous ? "l" : "r"
      return side + (sony ? "1" : nintendo ? "" : "b") + ".rectangle.roundedbottom"
    case .confirm, .cancel:
      let south = (key == .confirm) == southConfirms
      if sony { return south ? "xmark.circle" : "circle.circle" }
      return south != nintendo ? "a.circle" : "b.circle"
    case .x, .y:
      let west = (key == .x) == southConfirms
      if sony { return west ? "square.circle" : "triangle.circle" }
      return west != nintendo ? "x.circle" : "y.circle"
    default: return "dpad"
    }
  }
  static let qualities = ["720p 超清 · 1×", "720p 准原生 · 1×", "1080p 超清 · 1×", "1080p 准原生 · 1.5×"]
  var qualityLabel: String {
    let index = settings["quality"] ?? 2
    return Self.qualities[Self.qualities.indices.contains(index) ? index : 2]
  }
  static let layouts = ["Nintendo", "游戏内 Xbox", "全局 Xbox"]
  static let keyboard =
    Array("ABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789").map(String.init) + ["空格", "删除", "清空", "完成"]
  init(core: LUCore) {
    self.core = core
    #if OFFLINE_TESTS
      inputDefaults = UserDefaults(suiteName: "LevelUpTests." + UUID().uuidString)!
    #else
      inputDefaults = .standard
    #endif
    let config = InputConfiguration.load(inputDefaults)
    inputConfig = config
    input = config.effective(nil)
    settings = core.settings.mapValues { $0.intValue }
    settings["appearance"] = UserDefaults.standard.integer(forKey: "appearance")
    applyAppearance()
    reload()
    if !core.pending.isEmpty { session = .pending(core.pending) }
  }
  func applyAppearance() {
    switch settings["appearance"] {
    case 1: NSApp.appearance = NSAppearance(named: .aqua)
    case 2: NSApp.appearance = NSAppearance(named: .darkAqua)
    default: NSApp.appearance = nil
    }
  }
  func reload() {
    account = core.account
    if !core.signedIn {
      avatarURL = nil
      avatarRequest += 1
    }
    favorites = Set(core.favorites)
    var recentIDs = Set<String>()
    recent = core.signedIn ? core.recent.filter { recentIDs.insert($0).inserted } : []
    games = (try? JSONDecoder().decode([Game].self, from: core.catalog())) ?? []
    var seen = Set<String>()
    games = games.filter { !$0.id.isEmpty && seen.insert($0.id).inserted }
    for g in games where initials[g.id] == nil {
      let latin = g.name.applyingTransform(.toLatin, reverse: false) ?? g.name
      let plain = latin.folding(
        options: [.diacriticInsensitive, .caseInsensitive], locale: Locale(identifier: "en_US"))
      let parts = plain.split(whereSeparator: { $0.isWhitespace })
      initials[g.id] = parts.joined() + " " + String(parts.compactMap(\.first))
    }
    let byID = Dictionary(uniqueKeysWithValues: games.map { ($0.id, $0) })
    let hadRecent = !recentGames.isEmpty
    recentGames = recent.compactMap { byID[$0] }
    latestGames = Array(games.prefix(10))
    let hasRecent = !recentGames.isEmpty
    if hadRecent != hasRecent {
      homeRow = homeRows[0]
      if !showingGrid { selected = homeGames.first?.id ?? "" }
    }
    shelves = ["全部游戏"] + Set(games.flatMap(\.tags)).subtracting(["全部游戏"]).sorted()
    if !shelves.contains(shelf) { shelf = shelves[0] }
    filter()
  }
  func filter() {
    var list = games
    if !query.isEmpty {
      let matches = Set(core.search(query))
      let normalized = query.lowercased().replacingOccurrences(of: " ", with: "")
      list = list.filter {
        matches.contains($0.id) || (initials[$0.id]?.contains(normalized) ?? false)
      }
    } else if page == .favorites {
      list = list.filter { favorites.contains($0.id) }
    }
    if showsCategories && shelf != shelves[0] { list = list.filter { $0.tags.contains(shelf) } }
    filtered = list
    let visible = showingGrid ? filtered : homeGames
    if !visible.contains(where: { $0.id == selected }) { selected = visible.first?.id ?? "" }
  }
  func refresh() {
    guard !syncBusy else {
      syncAgain = true
      return
    }
    syncBusy = true
    core.syncLibrary { [weak self] text in
      guard let self else { return }
      syncBusy = false
      reload()
      if syncAgain {
        syncAgain = false
        refresh()
      } else if !text.isEmpty {
        message = text
      }
    }
  }
  func favorite(_ game: Game) {
    // Store.toggleFavorite returns the new membership, including false for removal.
    let added = core.favorite(game.id)
    favorites = Set(core.favorites)
    if favorites.contains(game.id) != added { message = "无法保存收藏" }
    filter()
  }
  func change(_ key: String, _ value: Int) {
    if key == "appearance" {
      UserDefaults.standard.set(value, forKey: key)
      settings[key] = value
      applyAppearance()
    } else if core.change(key, value: value) {
      settings[key] = value
    } else {
      message = "无法保存设置，请检查磁盘权限"
    }
  }
  func panelClosed() {
    guard panel == nil else { return }
    core.cancelLogin()
    launchAfterLogin = nil
    qr = nil
  }
  func cancelPanel() {
    if panel == .controls {
      navigateControls(.cancel)
      return
    }
    if panel == .gamepad {
      panel = .settings
      focus = SettingRow.gamepad.rawValue
      return
    }
    guard !retrying else { return }
    if panel == .search { query = "" }
    dismiss()
  }
  func dismiss() {
    if panel == .login {
      core.cancelLogin()
      launchAfterLogin = nil
    }
    panel = nil
  }
  func openAccount() {
    guard core.signedIn else {
      login()
      return
    }
    player = Player()
    player.historyGames = Array(recentGames.prefix(3))
    panel = .profile
    refreshProfile()
  }
  func refreshProfile() {
    let current = player
    guard panel == .profile, core.signedIn, !current.profileBusy, current.historyLoading.isEmpty
    else { return }
    current.profileBusy = true
    current.historyLoading = Set(current.historyGames.map(\.id))
    core.loadProfile { [weak self, weak current] data in
      guard let self, let current, panel == .profile, player === current else { return }
      current.profileBusy = false
      current.profile = data.flatMap { try? JSONDecoder().decode(PlayerProfile.self, from: $0) }
      if let profile = current.profile {
        avatarRequest += 1
        avatarURL = Avatar.remoteURL(profile.headImg)
        if !profile.name.isEmpty { account = profile.name }
      }
    }
    for game in current.historyGames {
      core.playHistory(game.id) { [weak self, weak current] data in
        guard let self, let current, panel == .profile, player === current else { return }
        current.historyLoading.remove(game.id)
        current.history[game.id] = data.flatMap {
          try? JSONDecoder().decode(PlayRecord.self, from: $0)
        }
      }
    }
  }
  func profileAction(_ index: Int) {
    if index == 0 {
      dismiss()
    } else if index == 1 {
      refreshProfile()
    } else if player.historyGames.indices.contains(index - 2) {
      pick(player.historyGames[index - 2])
    } else if canReauthenticate {
      login()
    }
  }
  func login(_ game: Game? = nil) {
    guard session.game == nil, !retrying else {
      message = "请先结束当前游戏"
      return
    }
    launchAfterLogin = game
    qr = nil
    panel = .login
    loginMessage = "正在获取二维码…"
    core.login { [weak self] data, text, done in
      guard let self, self.panel == .login else { return }
      if let data { self.qr = NSImage(data: data) }
      self.loginMessage = text
      if done {
        let target = self.launchAfterLogin
        self.dismiss()
        self.player = Player()
        self.reload()
        self.refreshAvatar()
        self.session = self.core.pending.isEmpty ? .idle : .pending(self.core.pending)
        self.refresh()
        if let target { self.launch(target) }
      }
    }
  }
  func launch(_ game: Game) {
    guard !retrying else { return }
    switch session.request(game.id) {
    case .activate:
      dismiss()
      showGame()
    case .occupied:
      dismiss()
      message = "请先结束当前游戏，再启动其他游戏。"
    case .wait: message = "正在释放云端实例，请稍候。"
    case .recover: panel = .recovery
    case .launch:
      guard core.signedIn else {
        login(game)
        return
      }
      guard core.begin(game.id) else {
        if !core.pending.isEmpty {
          session = .pending(core.pending)
          panel = .recovery
        } else {
          dismiss()
          message = "无法启动此游戏，请刷新游戏库。"
        }
        return
      }
      dismiss()
      session = .connecting(game)
      status = "正在连接…"
      hud = nil
      paused = false
      confirming = false
      message = ""
      openGame(game)
    }
  }
  func retry() {
    guard case .pending = session, !retrying else { return }
    retrying = true
    core.retryRelease { [weak self] result in
      guard let self else { return }
      self.retrying = false
      if result.isEmpty { self.session = .idle }
      self.message = result
      self.dismiss()
    }
  }
  func pick(_ game: Game) {
    if (showingGrid ? filtered : homeGames).contains(where: { $0.id == game.id }) {
      selected = game.id
    }
    detail = game
    panel = .detail
  }
  func cycle(_ delta: Int) {
    let pages = Page.allCases
    let index = pages.firstIndex(of: page) ?? 0
    selectPage(pages[(index + pages.count + delta) % pages.count])
  }
  var searchPreview: [Game] { query.isEmpty ? [] : Array(filtered.prefix(5)) }
  func typeKey(_ i: Int) {
    let text = Self.keyboard[i]
    switch text {
    case "清空": query = ""
    case "删除": if !query.isEmpty { query.removeLast() }
    case "空格": query += " "
    case "完成": dismiss()
    default: query += text
    }
  }
  func navigate(_ key: Pad) {
    if panel == .controls {
      navigateControls(key)
      return
    }
    if preview.expanded && panel == nil {
      switch key {
      case .confirm: preview.toggle()
      case .cancel, .back, .start: preview.toggleExpanded()
      default: break
      }
      return
    }
    if key == .cancel && panel != nil {
      cancelPanel()
      return
    }
    let direction = key == .left || key == .up ? -1 : 1
    let horizontal = key == .left || key == .right
    let arrow = horizontal || key == .up || key == .down
    if arrow { core.pulse() }
    switch panel {
    case .controls: break
    case .settings, .gamepad:
      let rows = panel == .gamepad ? SettingRow.padRows : SettingRow.mainRows
      if key == .up || key == .down {
        let current = rows.firstIndex { $0.rawValue == focus } ?? 0
        focus = rows[(current + direction + rows.count) % rows.count].rawValue
      } else if horizontal || key == .confirm, let row = SettingRow(rawValue: focus),
        rows.contains(row)
      {
        adjustSetting(row, direction: direction, confirm: key == .confirm)
      }
    case .detail:
      guard let game = detail else { return }
      // The close button sits above the two actions, with launch on the right.
      switch key {
      case .left: focus = focus >= 2 ? 3 : 1
      case .right: focus = focus >= 2 ? 2 : 0
      case .up: focus = 2
      case .down: if focus >= 2 { focus = 0 }
      default: break
      }
      if key == .x { favorite(game) }
      if key == .confirm {
        if focus == 0 {
          let action = session.request(game.id)
          if action.enabled { launch(game) }
        } else if focus == 1 {
          favorite(game)
        } else if focus == 3 {
          openControls(game.id)
        } else {
          dismiss()
        }
      }
    case .profile:
      if horizontal && focus < 2 {
        focus = key == .left ? 1 : 0
      } else if !horizontal && arrow {
        focus = (focus + direction + profileActions) % profileActions
      }
      if key == .confirm { profileAction(focus) }
    case .login:
      if arrow { focus = 1 - focus }
      if key == .confirm { if focus == 0 { login(launchAfterLogin) } else { dismiss() } }
    case .recovery:
      guard !retrying else { return }
      if arrow { focus = direction < 0 ? 0 : 1 }
      if key == .confirm { if focus == 1 { retry() } else { dismiss() } }
    case .search:
      let count = Self.keyboard.count
      if key == .start {
        dismiss()
        return
      }
      if key == .x && !query.isEmpty {
        focus = 0
        query.removeLast()
        return
      }
      if focus >= count {
        if key == .left || key == .previous || searchPreview.isEmpty {
          focus = 0
          return
        }
        if key == .up || key == .down {
          focus = count + (focus - count + direction + searchPreview.count) % searchPreview.count
        }
        if key == .confirm, searchPreview.indices.contains(focus - count) {
          pick(searchPreview[focus - count])
        }
      } else if (key == .next || (key == .right && focus % 8 == 7)) && !searchPreview.isEmpty {
        focus = count
      } else if arrow {
        focus = (focus + direction * (horizontal ? 1 : 8) + count) % count
      } else if key == .confirm {
        typeKey(focus)
      }
    case nil:
      switch key {
      case .previous: cycle(-1)
      case .next: cycle(1)
      case .start: if connected { toggleLobby() }
      case .cancel:
        if lobbyFocus != .games {
          lobbyFocus = .games
        } else if !query.isEmpty {
          query = ""
        } else if page != .home {
          selectPage(.home)
        } else if immersive {
          toggleLobby()
        }
      case .back:
        if case .pending = session {
          panel = .recovery
        } else if session.game != nil {
          showGame()
        } else {
          openAccount()
        }
      case .x: panel = .search
      case .y: panel = .settings
      default:
        switch lobbyFocus {
        case .tool(let tool):
          if horizontal {
            let index = tools.firstIndex(of: tool) ?? 0
            lobbyFocus = .tool(tools[(index + direction + tools.count) % tools.count])
          }
          if key == .down { lobbyFocus = .games }
          if key == .confirm {
            switch tool {
            case .mode: if connected { toggleLobby() }
            case .search: panel = .search
            case .sync: if !syncBusy { refresh() }
            case .settings: panel = .settings
            case .account: openAccount()
            case .preview: preview.toggleExpanded()
            }
          }
        case .categories:
          if key == .right || key == .confirm { lobbyFocus = .games }
          if key == .up || key == .down {
            let i = (shelves.firstIndex(of: shelf) ?? 0) + direction
            if i < 0 {
              lobbyFocus = .tool(.search)
            } else if shelves.indices.contains(i) {
              category(shelves[i])
            }
          }
        case .games:
          if !showingGrid {
            if horizontal { moveCover(direction, in: homeRow) }
            if key == .up {
              if homeRow == .latest && !recentGames.isEmpty {
                choose(.recent)
              } else {
                lobbyFocus = .tool(.search)
              }
            }
            if key == .down && homeRow == .recent { choose(.latest) }
            if key == .confirm {
              if let game = homeGame { pick(game) } else { performEmptyAction() }
            }
            return
          }
          let i = filtered.firstIndex { $0.id == selected } ?? 0
          if key == .up && i < columns {
            lobbyFocus = .tool(.search)
            return
          }
          if key == .left && showsCategories && i % columns == 0 {
            lobbyFocus = .categories
            return
          }
          guard !filtered.isEmpty else {
            if key == .confirm { performEmptyAction() }
            return
          }
          if key == .confirm { pick(filtered[i]) }
          if arrow {
            selected =
              filtered[min(filtered.count - 1, max(0, i + direction * (horizontal ? 1 : columns)))]
              .id
          }
        }
      }
    }
  }
}
