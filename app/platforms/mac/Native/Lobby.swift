import SwiftUI

struct Lobby: View {
  @Bindable var model: Library
  @Environment(\.colorScheme) private var scheme
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @FocusState private var searching: Bool
  @State private var searchVisible = false
  @State private var presentedPanel: Panel?
  @State private var closingSheet = false
  private var home: Bool { !model.showingGrid }
  private var previewSource: PreviewSource? {
    searchVisible || searching || presentedPanel != nil || closingSheet ? nil : model.previewSource
  }

  var body: some View {
    VStack(spacing: 0) {
      header
      alerts.background(.ultraThinMaterial)
      if !model.showingGrid, let game = model.homeGame {
        Home(model: model, game: game)
      } else {
        HStack(spacing: 0) {
          if model.showsCategories { categories }
          if model.filtered.isEmpty { empty } else { grid }
        }.frame(maxWidth: .infinity, maxHeight: .infinity)
      }
      if model.connected { hints }
    }
    .opacity(model.preview.expanded ? 0 : 1)
    .allowsHitTesting(!model.preview.expanded)
    .accessibilityHidden(model.preview.expanded)
    .animation(reduceMotion ? nil : .easeOut(duration: 0.2), value: model.preview.expanded)
    .background {
      if !model.showingGrid, let game = model.homeGame {
        HomeBackdrop(model: model, game: game).ignoresSafeArea()
      } else {
        Color.canvas.ignoresSafeArea()
      }
    }
    .overlay(alignment: .bottom) {
      if model.preview.expanded {
        PreviewControls(model: model).padding(.bottom, 32)
      }
    }
    .environment(\.colorScheme, home ? .dark : scheme)
    .onChange(of: previewSource, initial: true) { _, source in
      model.preview.select(source, autoplay: !reduceMotion)
      if source == nil, model.lobbyFocus == .tool(.preview) { model.lobbyFocus = .games }
    }
    .onChange(of: reduceMotion) { _, reduced in
      if reduced {
        model.preview.select(nil, autoplay: false)
        model.preview.select(previewSource, autoplay: false)
      }
    }
    .onDisappear { model.preview.select(nil, autoplay: false) }
    // AppKit may reuse the previous sheet's frame when its item changes in place.
    // Wait for dismissal so the next panel gets its own fitted window.
    .sheet(item: $presentedPanel, onDismiss: sheetClosed) { panel in
      Panels(model: model, panel: panel)
        .onAppear { model.visiblePanel = panel }
        .allowsHitTesting(model.panel == panel)
    }
    .onChange(of: model.panel, initial: true) { _, requested in
      guard !closingSheet, presentedPanel != requested else { return }
      if presentedPanel != nil {
        closingSheet = true
        presentedPanel = nil
      } else {
        presentedPanel = requested
      }
    }
    .onReceive(NotificationCenter.default.publisher(for: .init("LevelUpFind"))) { _ in
      if model.panel == nil { find() }
    }
    .onChange(of: searching) { _, focused in
      if !focused && model.query.isEmpty { searchVisible = false }
    }
    .onChange(of: model.padMode) { _, active in
      if active {
        searching = false
        searchVisible = false
      } else if !model.immersive {
        model.lobbyFocus = .games
      }
    }
    .onChange(of: model.immersive) { _, _ in
      model.lobbyFocus = .games
      searchVisible = false
      searching = false
    }
    .onChange(of: model.page) { _, _ in
      searching = false
      searchVisible = false
    }
  }
  private func sheetClosed() {
    model.visiblePanel = nil
    if !closingSheet { model.dismiss() }
    model.panelClosed()
    closingSheet = false
    presentedPanel = model.panel
  }
  private func find() {
    if model.immersive {
      model.panel = .search
    } else {
      if searchVisible || !model.query.isEmpty {
        searching = true
      } else {
        searchVisible = true
      }
    }
  }
  private var searchBar: some View {
    HStack(spacing: 8) {
      Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
      if model.immersive {
        Button(model.query, action: find).buttonStyle(.plain).lineLimit(1)
          .frame(maxWidth: .infinity, alignment: .leading)
      } else {
        TextField("搜索游戏、拼音或首字母", text: $model.query).textFieldStyle(.plain)
          .focused($searching)
          .task {
            // Wait for AppKit to install the field editor before assigning focus.
            await Task.yield()
            if !Task.isCancelled && searchVisible { searching = true }
          }
          .onSubmit {
            searching = false
            model.padMode = !model.query.isEmpty
          }
          .onExitCommand { endSearch() }
      }
      Button("关闭搜索", systemImage: "xmark.circle.fill") { endSearch() }
        .labelStyle(.iconOnly).buttonStyle(.plain).foregroundStyle(.secondary)
    }.font(.system(size: 15)).padding(.horizontal, 12)
      .frame(height: model.immersive ? 44 : 36)
      .background(.quaternary, in: Capsule())
      .overlay { Capsule().stroke(searching ? Color.actionFill : .clear, lineWidth: 2) }
      .ring(model.lobbyFocus == .tool(.search), radius: 24)
  }
  private func endSearch() {
    model.query = ""
    searchVisible = false
    searching = false
  }
  private func tabs(compact: Bool) -> some View {
    HStack(spacing: 2) {
      ForEach(Page.allCases, id: \.self) { page in
        let active = model.page == page
        Button {
          searching = false
          searchVisible = false
          model.selectPage(page)
        } label: {
          Label(page.rawValue, systemImage: page.symbol)
            .font(home ? .system(size: model.immersive && !compact ? 20 : model.immersive ? 15 : 13,
                                weight: active ? .semibold : .medium)
                       : (model.immersive ? .title3.bold() : .headline)).lineLimit(1)
            .frame(
              width: compact ? (model.immersive ? 91 : 78) : (model.immersive ? 122 : 93),
              height: model.immersive ? (home ? 44 : 38) : 30
            )
        }.buttonStyle(SegmentStyle(selected: active, home: home))
      }
    }.padding(3).background {
      if home {
        Capsule().fill(.black.opacity(0.34)).background(.ultraThinMaterial, in: Capsule())
          .overlay { Capsule().strokeBorder(.white.opacity(0.14)) }
      } else { Capsule().fill(.quaternary) }
    }
  }
  private var header: some View {
    GeometryReader { geo in
      let console = model.immersive
      let size: CGFloat = console ? 44 : 36
      let expanded = searchVisible || !model.query.isEmpty
      let compact = geo.size.width < (console ? 1220 : 1000)
      HStack(spacing: 8) {
        if console {
          TimelineView(.everyMinute) { context in
            Text(context.date, style: .time).font(.system(size: 24, weight: .medium))
              .monospacedDigit()
          }
          if !compact && !expanded {
            Label(model.padName, systemImage: "gamecontroller.fill").lineLimit(1)
              .foregroundStyle(.secondary).frame(maxWidth: 155)
          }
        } else {
          Text("LevelUp").font(.system(size: 21, weight: .heavy, design: .rounded))
            .padding(.leading, 68)
        }
        Spacer(minLength: 0)
          .frame(width: console ? nil : max(0, (geo.size.width - 800) / 2))
        tabs(compact: compact)
        Spacer(minLength: 0)
        if model.connected {
          Button(
            model.targetMode, systemImage: console ? "macwindow" : "gamecontroller.fill",
            action: model.toggleLobby
          )
          .help("切换到" + model.targetMode + " ⌘G")
          .ring(model.lobbyFocus == .tool(.mode), radius: size / 2)
        }
        if expanded {
          searchBar.frame(width: compact ? 175 : 244)
        } else {
          Button("搜索", systemImage: "magnifyingglass", action: find)
            .help("搜索游戏 ⌘F").ring(model.lobbyFocus == .tool(.search), radius: size / 2)
        }
        Button {
          model.refresh()
        } label: {
          ZStack {
            Image(systemName: "arrow.clockwise").opacity(model.syncBusy ? 0 : 1)
            if model.syncBusy { ProgressView().controlSize(.small) }
          }
        }.disabled(model.syncBusy).help("同步游戏库").accessibilityLabel("同步游戏库")
          .ring(model.lobbyFocus == .tool(.sync), radius: size / 2)
        Button("设置", systemImage: "gearshape.fill") { model.panel = .settings }
          .help("设置 ⌘,").ring(model.lobbyFocus == .tool(.settings), radius: size / 2)
        Button {
          model.openAccount()
        } label: {
          HStack(spacing: 7) {
            Avatar(url: model.avatarURL, size: size)
            if !expanded {
              Text(model.account).font(.headline).lineLimit(1).frame(
                width: console ? 90 : 70, alignment: .leading)
            }
          }.contentShape(Capsule())
        }.buttonStyle(.plain).help(model.core.signedIn ? "个人中心" : "扫码登录")
          .accessibilityLabel(model.account)
          .ring(model.lobbyFocus == .tool(.account), radius: size / 2)
      }.buttonStyle(RoundControl(size: size, icon: home || scheme == .dark ? .white : .black))
        .frame(width: geo.size.width, height: geo.size.height)
    }.frame(height: model.immersive ? 84 : 64)
      .padding(.horizontal, model.immersive ? 38 : 24)
      .background {
        if !model.showingGrid, model.homeGame != nil {
          Color.clear.contentShape(Rectangle()).gesture(WindowDragGesture())
        } else {
          Color.canvas.gesture(WindowDragGesture())
        }
      }
  }
  private var categories: some View {
    ScrollViewReader { proxy in
      ScrollView {
        VStack(alignment: .leading, spacing: 5) {
          Text("游戏分类").font(.headline).foregroundStyle(.secondary)
            .padding(.leading, 10).padding(.bottom, 8)
          ForEach(model.shelves, id: \.self) { name in
            let active = model.shelf == name
            Button {
              model.lobbyFocus = .games
              model.category(name)
            } label: {
              HStack {
                Text(name).fontWeight(active ? .semibold : .regular)
                Spacer()
                if active { Image(systemName: "checkmark").font(.caption.bold()) }
              }.padding(.horizontal, 13).frame(height: model.immersive ? 48 : 36)
                .foregroundStyle(active ? Color.actionFill : .primary)
                .background(
                  active ? Color.actionFill.opacity(0.14) : .clear, in: .rect(cornerRadius: 10)
                )
                .contentShape(Rectangle())
            }.buttonStyle(.plain).id(name)
              .ring(active && model.lobbyFocus == .categories)
              .accessibilityAddTraits(active ? .isSelected : [])
          }
        }.font(model.immersive ? .title3 : .body).padding(14)
      }.onChange(of: model.shelf) { _, title in proxy.scrollTo(title) }
    }.frame(width: model.immersive ? 220 : 170)
      .background(.quaternary.opacity(0.55), in: .rect(cornerRadius: 18))
      .padding(.leading, model.immersive ? 40 : 20).padding(.bottom, 18)
  }
  private var empty: some View {
    let search = !model.query.isEmpty
    let favorites = model.page == .favorites && !search
    return ContentUnavailableView {
      Label(
        search ? "没有找到游戏" : favorites ? "暂无收藏" : "暂无游戏",
        systemImage: search ? "magnifyingglass" : favorites ? "heart" : "gamecontroller")
    } description: {
      Text(search ? "试试其他游戏名称、拼音或首字母" : favorites ? "点击游戏卡片上的爱心加入收藏" : "请同步游戏库后重试")
    } actions: {
      Button(model.emptyActionTitle) {
        endSearchIfNeeded()
      }.buttonStyle(ActionStyle())
        .ring((model.padMode || model.immersive) && model.lobbyFocus == .games, radius: 21)
        .disabled(model.games.isEmpty && model.syncBusy && !search)
    }
  }
  private func endSearchIfNeeded() {
    searching = false
    searchVisible = false
    model.performEmptyAction()
  }
  private func hint(_ button: Pad, _ name: String) -> some View {
    Button {
      model.navigate(button)
    } label: {
      HStack(spacing: 6) {
        Image(systemName: model.glyph(button))
          .font(.system(size: model.immersive ? 24 : 20, weight: .medium))
        Text(name)
      }.frame(minHeight: model.immersive ? 48 : 36).contentShape(Rectangle())
    }.buttonStyle(.plain).accessibilityLabel(name)
  }
  private var hints: some View {
    HStack(spacing: model.immersive ? 20 : 13) {
      hint(.previous, "上一页")
      hint(.next, "下一页")
      Spacer(minLength: 0)
      hint(.x, "搜索")
      hint(.y, "设置")
      hint(.start, model.targetMode).help("Menu / Start")
      if model.immersive || model.showingGrid || model.lobbyFocus != .games {
        hint(.cancel, "返回")
      }
      hint(
        .confirm,
        model.lobbyFocus == .tool(.preview) ? "观看预览" :
          model.lobbyFocus != .games ? "选择" : model.filtered.isEmpty ? model.emptyActionTitle : "查看详情"
      )
      .padding(.horizontal, 14)
      .background(home ? Color.cream : .actionFill, in: Capsule())
      .foregroundStyle(home ? Color.black : .actionText)
    }.font(model.immersive ? .title3 : .headline).lineLimit(1)
      .padding(.horizontal, model.immersive ? 46 : 26).padding(.vertical, model.immersive ? 10 : 8)
      .background {
        if home {
          Color.black.opacity(0.18).overlay(alignment: .top) {
            Rectangle().fill(.white.opacity(0.1)).frame(height: 1)
          }
        } else { Rectangle().fill(.bar) }
      }
  }
  @ViewBuilder private var alerts: some View {
    if let current = model.session.game {
      HStack {
        Image(systemName: "play.circle.fill").foregroundStyle(.green)
        Text(current.name).fontWeight(.semibold).lineLimit(1)
        Text(model.session.ending ? "正在结束…" : "会话进行中，后台仍可能计时").foregroundStyle(.secondary)
        Spacer()
        Button("结束游戏", action: model.closeGame).buttonStyle(ActionStyle(kind: .secondary))
          .disabled(model.session.ending)
        Button("返回游戏", action: model.showGame).buttonStyle(ActionStyle())
          .disabled(model.session.ending)
      }.padding(12).background(.quaternary, in: .rect(cornerRadius: 14)).padding(.horizontal, 24)
    } else if case .pending = model.session {
      HStack {
        Label("上次游戏尚未确认结束", systemImage: "exclamationmark.triangle")
        Spacer()
        Button("处理会话") { model.panel = .recovery }.buttonStyle(ActionStyle())
      }.padding(12).background(.orange.opacity(0.12), in: .rect(cornerRadius: 14)).padding(
        .horizontal, 24)
    }
    if !model.message.isEmpty {
      HStack {
        Text(model.message).textSelection(.enabled)
        Spacer()
        Button("知道了") { model.message = "" }.buttonStyle(ActionStyle(kind: .secondary))
      }.padding(12).background(.orange.opacity(0.13), in: .rect(cornerRadius: 12)).padding(
        .horizontal, 24)
    }
  }
  private var grid: some View {
    GeometryReader { geo in
      let count = max(2, Int((geo.size.width - 30) / (model.immersive ? 223 : 156)))
      ScrollViewReader { proxy in
        ScrollView {
          VStack(alignment: .leading, spacing: 18) {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
              Text(model.query.isEmpty ? model.gridTitle : "“\(model.query)” 的搜索结果")
                .font(.title.bold()).lineLimit(1)
              Text("\(model.filtered.count) 款").foregroundStyle(.secondary)
              Spacer()
            }
            LazyVGrid(
              columns: Array(repeating: GridItem(.flexible(), spacing: 18), count: count),
              spacing: 22
            ) {
              ForEach(model.filtered) { game in GameTile(model: model, game: game).id(game.id) }
            }
          }.padding(.horizontal, model.immersive ? 40 : 24).padding(.top, 8).padding(.bottom, 24)
            .id("libraryTop")
        }.onAppear {
          model.columns = count
          if model.padMode || model.immersive { proxy.scrollTo(model.selected) }
        }
        .onChange(of: count) { _, n in model.columns = n }
        .onChange(of: model.selected) { _, id in
          if model.padMode || model.immersive { proxy.scrollTo(id) }
        }
        .onChange(of: model.shelf) { _, _ in proxy.scrollTo("libraryTop", anchor: .top) }
        .onChange(of: model.query) { _, query in
          if query.isEmpty {
            proxy.scrollTo(model.selected)
          } else {
            proxy.scrollTo("libraryTop", anchor: .top)
          }
        }
        .onChange(of: model.padMode) { _, active in if active { proxy.scrollTo(model.selected) } }
      }
    }.id(model.page)
  }
}
