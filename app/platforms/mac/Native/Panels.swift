import SwiftUI

struct Panels: View {
  @Bindable var model: Library
  let panel: Panel
  private var height: CGFloat {
    switch panel {
    case .profile: return 530
    case .controls: return 560
    case .settings, .gamepad: return 562
    case .detail: return 388
    case .login: return 440
    case .search: return 424
    case .recovery: return 212
    }
  }
  private var width: CGFloat {
    switch panel {
    case .controls: return min(820, max(700, (NSScreen.main?.visibleFrame.width ?? 900) - 60))
    case .login: return 380
    case .detail: return model.immersive ? 760 : 710
    case .search: return 808
    default: return 570
    }
  }
  func focused(_ index: Int) -> Bool { model.padMode && model.focus == index }
  var body: some View {
    VStack(alignment: .leading, spacing: 20) {
      switch panel {
      case .settings, .gamepad: settings
      case .controls: InputSettings(model: model, editor: model.controls)
      case .detail: if let game = model.detail { detail(game) }
      case .profile: PlayerPanel(model: model, player: model.player)
      case .login: login
      case .search: keyboard
      case .recovery:
        Text("上次游戏尚未确认结束").font(.title.bold())
        Text("重试将请求云端结束上次游戏，未保存的进度可能丢失。确认释放之前无法启动其他游戏。")
        HStack(spacing: 12) {
          Spacer()
          Button("稍后处理") { model.dismiss() }.buttonStyle(ActionStyle(kind: .secondary))
            .keyboardShortcut(.defaultAction).ring(focused(0), radius: 21).disabled(model.retrying)
          Button(model.retrying ? "正在结束…" : "重试结束游戏", role: .destructive) { model.retry() }
            .buttonStyle(ActionStyle(kind: .destructive)).ring(focused(1), radius: 21)
            .disabled(model.retrying)
        }
      }
    }.padding(.horizontal, panel == .controls ? 20 : 32).padding(
      .vertical, panel == .controls ? 18 : 24
    ).frame(width: width, height: height)
      .presentationSizing(.fitted)
      .controlSize(.large).interactiveDismissDisabled(
        model.retrying || panel == .controls || panel == .gamepad
      )
      .onExitCommand { model.cancelPanel() }
  }
  func detail(_ game: Game) -> some View {
    let action = model.session.request(game.id)
    let style = ActionStyle.game(immersive: model.immersive)
    return HStack(spacing: 24) {
      Poster(game: game, path: model.core.coverPath(game.id), radius: 16)
        .frame(width: 224, height: 336)
        .shadow(color: .black.opacity(0.15), radius: 9, y: 4)
      VStack(alignment: .leading, spacing: 12) {
        HStack(alignment: .top, spacing: 12) {
          Text(game.name).font(.system(size: model.immersive ? 30 : 26, weight: .bold)).lineLimit(2)
            .minimumScaleFactor(0.75).accessibilityAddTraits(.isHeader)
          Spacer(minLength: 0)
          Button("控制设置", systemImage: "slider.horizontal.3") { model.openControls(game.id) }
            .buttonStyle(RoundControl()).help("控制设置").ring(focused(3), radius: 20)
          Button("关闭", systemImage: "xmark") { model.dismiss() }
            .buttonStyle(RoundControl()).help("关闭 Esc").ring(focused(2), radius: 20)
        }
        if !game.full.isEmpty && game.full != game.name {
          Text(game.full).foregroundStyle(.secondary).lineLimit(1)
        }
        if !game.tags.isEmpty {
          Text(game.tags.joined(separator: "   ·   ")).lineLimit(1)
            .font(.headline).foregroundStyle(Color.actionFill)
        }
        ScrollView {
          Text(game.summary.isEmpty ? "暂无游戏介绍" : game.summary)
            .lineSpacing(5).textSelection(.enabled)
            .frame(maxWidth: .infinity, alignment: .leading)
        }.scrollBounceBehavior(.basedOnSize).frame(maxHeight: .infinity)
        Button {
          model.openControls(game.id)
        } label: {
          HStack {
            Label("控制设置", systemImage: "keyboard")
            Spacer()
            Text(model.inputConfig.games[game.id] == nil ? "使用全局设置" : "使用专属配置")
              .foregroundStyle(.secondary)
            Image(systemName: "chevron.right").font(.caption).foregroundStyle(.secondary)
          }.contentShape(Rectangle())
        }.buttonStyle(.plain).font(.callout)
        if let notice = action.notice {
          Label(
            notice, systemImage: action == .activate ? "play.circle.fill" : "exclamationmark.circle"
          )
          .font(.callout).foregroundStyle(.secondary)
        }
        Divider()
        HStack(spacing: 12) {
          Label(model.qualityLabel, systemImage: "display")
            .font(.system(size: model.immersive ? 15 : 13, weight: .medium))
            .lineLimit(1).minimumScaleFactor(0.85)
            .monospacedDigit().foregroundStyle(.secondary)
            .help("设置中的串流画质与时长倍率")
          Spacer(minLength: 0)
          FavoriteButton(model: model, game: game, size: style.height)
            .ring(focused(1), radius: style.height / 2 + 3)
          Button(action.title, systemImage: action == .recover ? "arrow.clockwise" : "play.fill") {
            model.launch(game)
          }.buttonStyle(style).keyboardShortcut(.defaultAction)
            .ring(focused(0), radius: style.height / 2 + 3)
            .disabled(!action.enabled || model.retrying)
        }
      }.frame(height: 336)
    }
  }
  private var login: some View {
    VStack(spacing: 18) {
      Text("登录 LevelUp").font(.title.bold())
      RoundedRectangle(cornerRadius: 16).fill(.white).frame(width: 230, height: 230).overlay {
        if let qr = model.qr {
          Image(nsImage: qr).resizable().interpolation(.none).scaledToFit().padding(12)
        } else if model.loginMessage.contains("正在") {
          ProgressView()
        } else {
          Image(systemName: "qrcode").font(.largeTitle).foregroundStyle(.gray)
        }
      }
      Text(model.loginMessage)
      HStack(spacing: 12) {
        Button("取消") { model.dismiss() }.buttonStyle(ActionStyle(kind: .secondary))
          .ring(focused(1), radius: 21)
        Button("刷新二维码", systemImage: "arrow.clockwise") { model.login(model.launchAfterLogin) }
          .buttonStyle(ActionStyle()).ring(focused(0), radius: 21)
      }
    }.frame(maxWidth: .infinity)
  }
  private var keyboard: some View {
    VStack(spacing: 16) {
      HStack {
        Image(systemName: "magnifyingglass").font(.title2)
        TextField("游戏名称、拼音或首字母", text: $model.query)
          .textFieldStyle(.plain).font(.title3).onSubmit { model.dismiss() }
          .onChange(of: model.query) { _, _ in
            if model.panel == .search && model.focus >= Library.keyboard.count { model.focus = 0 }
          }
        Button("关闭搜索", systemImage: "xmark") { model.cancelPanel() }
          .buttonStyle(RoundControl())
      }
      HStack(spacing: 18) {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible()), count: 8), spacing: 10) {
          ForEach(Library.keyboard.indices, id: \.self) { i in
            Button {
              model.typeKey(i)
            } label: {
              Text(Library.keyboard[i]).font(.headline)
                .frame(maxWidth: .infinity, minHeight: 44)
                .background(.quaternary, in: .rect(cornerRadius: 10))
                .contentShape(Rectangle())
            }.buttonStyle(.plain).ring(focused(i))
          }
        }.frame(width: 444)
        Divider()
        VStack(alignment: .leading, spacing: 6) {
          if model.searchPreview.isEmpty {
            Text(model.query.isEmpty ? "输入关键词搜索全部游戏" : "没有找到游戏").foregroundStyle(.secondary)
          }
          ForEach(Array(model.searchPreview.enumerated()), id: \.element.id) { i, item in
            Button {
              model.pick(item)
            } label: {
              HStack {
                Poster(game: item, path: model.core.coverPath(item.id), radius: 4)
                  .frame(width: 28, height: 42)
                Text(item.name).font(.headline).lineLimit(1)
                Spacer()
                Image(systemName: "chevron.right").foregroundStyle(.secondary)
              }.padding(.horizontal, 6).frame(height: 46).contentShape(Rectangle())
            }.buttonStyle(.plain).ring(focused(Library.keyboard.count + i))
          }
        }.frame(maxWidth: .infinity, alignment: .leading)
      }.frame(height: 264)
      HStack {
        if model.connected {
          HStack(spacing: 16) {
            Label("键盘", systemImage: model.glyph(.previous))
            Label("结果", systemImage: model.glyph(.next))
            Label("删除", systemImage: model.glyph(.x))
          }.font(.headline).imageScale(.large)
        }
        Spacer()
        Button(model.query.isEmpty ? "返回" : "查看全部结果（\(model.filtered.count)）") {
          model.dismiss()
        }.buttonStyle(ActionStyle())
      }
    }
  }
  func binding(_ key: String) -> Binding<Int> {
    Binding(get: { model.settings[key] ?? 0 }, set: { model.change(key, $0) })
  }
  func toggle(_ name: String, _ row: SettingRow) -> some View {
    let b = binding(row.key)
    return Toggle(
      name, isOn: Binding(get: { b.wrappedValue != 0 }, set: { b.wrappedValue = $0 ? 1 : 0 })
    )
    .toggleStyle(.switch).ring(focused(row.rawValue)).id(row.rawValue)
  }
  func slider(_ name: String, _ row: SettingRow) -> some View {
    let value = binding(row.key)
    return HStack {
      Text(name)
      Spacer()
      PercentSlider(label: name, value: value).frame(width: 220, height: 24)
      Text("\(value.wrappedValue)%").monospacedDigit().frame(width: 48, alignment: .trailing)
    }.ring(focused(row.rawValue)).id(row.rawValue)
  }
  func picker(_ name: String, _ row: SettingRow, _ values: [String]) -> some View {
    Picker(name, selection: binding(row.key)) {
      ForEach(values.indices, id: \.self) { i in Text(values[i]).tag(i) }
    }.ring(focused(row.rawValue)).id(row.rawValue)
  }
  func controlLink(_ title: String, _ icon: String, _ row: SettingRow, _ note: String) -> some View
  {
    Button {
      model.adjustSetting(row, direction: 1, confirm: true)
    } label: {
      HStack {
        Label(title, systemImage: icon).fixedSize()
        Spacer()
        Text(note).lineLimit(1).foregroundStyle(.secondary)
        Image(systemName: "chevron.right").font(.caption).foregroundStyle(.secondary)
      }.contentShape(Rectangle())
    }.buttonStyle(.plain).ring(focused(row.rawValue)).id(row.rawValue)
  }
  private var settings: some View {
    VStack(spacing: 10) {
      HStack {
        if panel == .gamepad {
          Button("返回", systemImage: "chevron.left") { model.cancelPanel() }.buttonStyle(
            RoundControl())
        }
        Text(panel == .gamepad ? "手柄设置" : "设置").font(.title.bold()).accessibilityAddTraits(
          .isHeader)
        Spacer()
        Label(model.padName, systemImage: "gamecontroller").lineLimit(1).foregroundStyle(.secondary)
      }
      ScrollViewReader { proxy in
        Form {
          if panel == .gamepad {
            Section("手柄") {
              picker("按键布局", .layout, Library.layouts)
              toggle("反转摇杆 Y 轴", .invert)
              toggle("游戏震动", .rumble)
              slider("震动强度", .strength)
              toggle("界面微震动", .haptics)
              HStack {
                Button("测试手柄震动") { model.previewMessage = model.core.preview() }.ring(
                  focused(SettingRow.test.rawValue)
                ).id(SettingRow.test.rawValue)
                Text(model.previewMessage).font(.callout).foregroundStyle(.secondary)
              }
            }
          } else {
            Section("画面与音频") {
              picker("串流画质", .quality, Library.qualities)
              slider("游戏音量", .volume)
              toggle("显示性能 HUD", .stats)
              toggle("画质优先", .vq)
              Text("画质选项在下次启动游戏时生效。").font(.caption).foregroundStyle(.secondary)
            }
            Section("控制") {
              controlLink("键盘与鼠标", "keyboard", .controls, model.session.game?.name ?? "全局默认配置")
              controlLink("手柄设置", "gamecontroller", .gamepad, model.connected ? model.padName : "")
            }
            Section("通用") {
              picker("外观", .appearance, ["跟随系统", "浅色", "深色"])
              LabeledContent(
                "LevelUp",
                value: Application.versionLabel
              )
              Button("开源许可证") { model.openLicenses() }
                .ring(focused(SettingRow.licenses.rawValue)).id(SettingRow.licenses.rawValue)
            }
          }
        }.formStyle(.grouped).controlSize(.regular)
          .onChange(of: model.focus) { _, index in
            if index != SettingRow.done.rawValue { proxy.scrollTo(index) }
          }
      }.frame(height: 428)
      HStack {
        if model.connected && model.padMode { Text("↑ ↓ 选择    ← → 调节").foregroundStyle(.secondary) }
        Spacer()
        Button("完成") { model.cancelPanel() }.buttonStyle(ActionStyle()).ring(
          focused(SettingRow.done.rawValue), radius: 21)
      }
    }
  }
}
