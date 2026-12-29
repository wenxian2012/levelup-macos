import SwiftUI

enum SettingRow: Int, CaseIterable {
  case quality, volume, stats, vq, layout, invert, rumble, strength, haptics, test
  case controls, gamepad, appearance, licenses, done
  static let mainRows: [Self] = [
    .quality, .volume, .stats, .vq, .controls, .gamepad, .appearance, .licenses, .done,
  ]
  static let padRows: [Self] = [.layout, .invert, .rumble, .strength, .haptics, .test, .done]
  var key: String { String(describing: self) }
}

extension Library {
  func openLicenses() {
    if let url = Bundle.main.resourceURL {
      NSWorkspace.shared.open(url.appending(path: "Licenses"))
    }
  }
  func adjustSetting(_ row: SettingRow, direction: Int, confirm: Bool) {
    switch row {
    case .done: if confirm { cancelPanel() }
    case .test: if confirm { previewMessage = core.preview() }
    case .licenses: if confirm { openLicenses() }
    case .volume, .strength:
      change(row.key, min(100, max(0, (settings[row.key] ?? 0) + direction * 5)))
    case .stats: setHUD(confirm ? !showsHUD : direction > 0)
    case .controls: if confirm { openControls(session.game?.id) }
    case .gamepad:
      if confirm {
        panel = .gamepad
        focus = SettingRow.layout.rawValue
      }
    default:
      let count =
        row == .quality ? Self.qualities.count : (row == .layout || row == .appearance ? 3 : 2)
      change(row.key, ((settings[row.key] ?? 0) + count + direction) % count)
    }
  }
}

struct InputSettings: View {
  let model: Library
  @Bindable var editor: InputEditor
  private var usingPad: Bool { model.connected && model.padMode }
  private var count: Int { editor.group == .options ? 5 : editor.targets.count }
  private func focused(_ index: Int) -> Bool {
    (usingPad || editor.keyboardFocus) && editor.row == index
  }
  private var modal: Bool { editor.recording != nil || editor.prompt != nil }

  var body: some View {
    VStack(spacing: 14) {
      header
      HStack(spacing: 0) {
        sidebar.frame(width: 158)
        Divider()
        VStack(spacing: 0) {
          if editor.group == .options {
            options
          } else {
            mappingList
          }
        }.frame(maxWidth: .infinity, maxHeight: .infinity)
          .background(Color(nsColor: .controlBackgroundColor))
      }
      .background(.primary.opacity(0.045))
      .clipShape(.rect(cornerRadius: 16))
      .overlay { RoundedRectangle(cornerRadius: 16).stroke(.primary.opacity(0.09)) }
      footer
    }
    .controlSize(.regular)
    .disabled(modal).accessibilityHidden(modal)
    .overlay {
      if modal {
        Color.black.opacity(0.22).padding(-24).onTapGesture {}
        dialog
      }
    }
  }

  private var scopeTitle: String {
    guard let id = editor.scope else { return "所有游戏" }
    return model.games.first(where: { $0.id == id })?.name
      ?? [model.detail, model.session.game].compactMap { $0 }.first(where: { $0.id == id })?.name
      ?? id
  }

  private var header: some View {
    HStack(spacing: 12) {
      Button("返回", systemImage: "chevron.left") { model.requestControls(.close) }
        .buttonStyle(RoundControl(icon: .primary)).help("返回")
      Text("键盘与鼠标").font(.title2.bold()).accessibilityAddTraits(.isHeader)
      if editor.dirty { Text("未保存").font(.caption).foregroundStyle(.secondary) }
      Spacer()
      Text("配置范围").foregroundStyle(.secondary)
      Menu {
        Button {
          model.requestControls(.scope(nil))
        } label: {
          Label("所有游戏", systemImage: editor.scope == nil ? "checkmark" : "square.grid.2x2")
        }
        Divider()
        ForEach(model.games) { game in
          Button {
            model.requestControls(.scope(game.id))
          } label: {
            if editor.scope == game.id {
              Label(game.name, systemImage: "checkmark")
            } else {
              Text(game.name)
            }
          }
        }
      } label: {
        Text(scopeTitle)
          .lineLimit(1)
      }.frame(maxWidth: 224).controlSize(.large).ring(focused(-1))
        .accessibilityLabel("配置范围").accessibilityValue(scopeTitle)
    }
  }

  private var sidebar: some View {
    VStack(alignment: .leading, spacing: 5) {
      ForEach(BindingGroup.allCases, id: \.self) { category in
        let selected = category == editor.group
        Button {
          editor.select(category)
        } label: {
          HStack(spacing: 9) {
            Image(systemName: category.icon).frame(width: 21)
            Text(category.rawValue)
            Spacer(minLength: 0)
          }.font(.system(size: 13, weight: selected ? .semibold : .regular))
            .padding(.horizontal, 12).frame(height: 35)
            .foregroundStyle(selected ? Color.actionText : .primary)
            .background(selected ? Color.actionFill : .clear, in: .rect(cornerRadius: 9))
            .contentShape(Rectangle())
        }.buttonStyle(.plain).accessibilityAddTraits(selected ? .isSelected : [])
        if category == .options { Divider().padding(.vertical, 4) }
      }
      Spacer(minLength: 0)
      Text(editor.scope == nil ? "适用于所有游戏" : "未修改项跟随全局设置")
        .font(.caption).foregroundStyle(.secondary).padding(.horizontal, 6)
    }.padding(12)
  }
  private var options: some View {
    Form {
      Section("鼠标") {
        HStack {
          Text("捕获灵敏度")
          Spacer()
          PercentSlider(label: "捕获灵敏度", value: $editor.draft.sensitivity, range: 25...300, step: 5)
            .frame(minWidth: 120, maxWidth: 210).frame(height: 24)
          Text("\(editor.draft.sensitivity)%").monospacedDigit().frame(
            width: 47, alignment: .trailing)
          resetOption(\.sensitivity, "捕获灵敏度")
        }.ring(focused(0))
        HStack {
          Toggle("反转视角 Y 轴", isOn: $editor.draft.invertY).toggleStyle(.switch)
          resetOption(\.invertY, "反转视角 Y 轴")
        }.ring(focused(1))
        Text("开启后，向上移动鼠标时低头，向下移动鼠标时抬头。")
          .font(.caption).foregroundStyle(.secondary)
        HStack {
          Toggle("反转滚轮方向", isOn: $editor.draft.invertScroll).toggleStyle(.switch)
          resetOption(\.invertScroll, "反转滚轮方向")
        }.ring(focused(2))
      }
      Section("快捷键") {
        HStack {
          Picker("Esc", selection: $editor.draft.gameEsc) {
            Text("打开 LevelUp 菜单").tag(false)
            Text("发送给游戏").tag(true)
          }
          resetOption(\.gameEsc, "Esc")
        }.ring(focused(3))
        HStack {
          Picker("F11", selection: $editor.draft.gameF11) {
            Text("切换全屏").tag(false)
            Text("发送给游戏").tag(true)
          }
          resetOption(\.gameF11, "F11")
        }.ring(focused(4))
        Text("⇧⌘M 捕获或释放鼠标   ·   ⇧⌘P 打开游戏菜单")
          .font(.caption).foregroundStyle(.secondary)
      }
    }.formStyle(.grouped)
  }
  private func resetOption<T: Equatable>(
    _ path: WritableKeyPath<InputPreferences, T>, _ title: String
  ) -> some View {
    let changed = editor.draft[keyPath: path] != editor.baseline[keyPath: path]
    return Button("重置\(title)", systemImage: "arrow.counterclockwise") {
      editor.draft[keyPath: path] = editor.baseline[keyPath: path]
    }.labelStyle(.iconOnly).buttonStyle(.borderless)
      .help("已更改，点击重置").disabled(!changed).opacity(changed ? 1 : 0)
  }

  private var mappingList: some View {
    let rows = editor.targets
    return VStack(spacing: 0) {
      HStack(spacing: 12) {
        HStack {
          Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
          TextField("搜索所有按键", text: $editor.query).textFieldStyle(.plain)
          if !editor.query.isEmpty {
            Button("清除搜索", systemImage: "xmark.circle.fill") { editor.query = "" }
              .labelStyle(.iconOnly).buttonStyle(.plain)
          }
        }.padding(.horizontal, 10).frame(height: 30).background(
          .primary.opacity(0.06), in: .rect(cornerRadius: 8))
        Toggle("仅看已更改", isOn: $editor.changedOnly).toggleStyle(.checkbox)
      }.padding(.horizontal, 18).padding(.vertical, 13)
      HStack(spacing: 12) {
        Text("游戏接收的按键").frame(width: 120, alignment: .leading)
        Text("实际操作按键")
        Spacer()
      }.font(.caption.weight(.medium)).foregroundStyle(.secondary)
        .padding(.horizontal, 20).padding(.bottom, 10)
      Divider()
      ScrollViewReader { proxy in
        ScrollView {
          LazyVStack(spacing: 0) {
            ForEach(Array(rows.enumerated()), id: \.element) { i, target in
              bindingRow(target, i).id(i)
              Divider().padding(.horizontal, 20)
            }
          }
        }.overlay {
          if rows.isEmpty {
            ContentUnavailableView(
              editor.query.isEmpty ? "没有已更改的按键" : "没有匹配的按键", systemImage: "keyboard")
          }
        }.onChange(of: editor.row) { _, row in
          if usingPad || editor.keyboardFocus { proxy.scrollTo(row) }
        }
      }
      .id(editor.group)
      .onChange(of: editor.query) {
        editor.row = 0
        editor.column = 0
      }
      .onChange(of: editor.changedOnly) {
        editor.row = 0
        editor.column = 0
      }
      .onChange(of: rows) {
        editor.row = min(editor.row, max(0, rows.count - 1))
        editor.column = 0
      }
      Divider()
      HStack {
        Image(systemName: "plus.circle")
        Text(
          editor.group == .mouse
            ? "点左键旁的 + 再按 J，即可用 J 和鼠标左键执行同一操作。" : "添加按键会保留已有绑定。点击键帽可替换，点击 × 可移除。")
        Spacer(minLength: 0)
      }.font(.caption).foregroundStyle(.secondary).padding(.horizontal, 18).frame(height: 36)
    }
  }

  private func bindingRow(_ target: InputBinding, _ index: Int) -> some View {
    let sources = editor.draft.sources(for: target)
    let changed = editor.changed(target)
    let fixed = editor.draft.fixed(target)
    return HStack(alignment: .center, spacing: 12) {
      VStack(alignment: .leading, spacing: 3) {
        Text(target.name).font(.body.weight(.medium))
        if changed { Text("已更改").font(.caption).foregroundStyle(Color.actionFill) }
      }.frame(width: 120, alignment: .leading)
      KeycapFlow {
        if fixed {
          Label(target.name, systemImage: "lock.fill").font(.caption)
            .foregroundStyle(.secondary).help("系统修饰键或在鼠标设置中启用的快捷键")
        }
        if sources.isEmpty && !fixed { Text("未绑定").foregroundStyle(.tertiary) }
        ForEach(Array(sources.enumerated()), id: \.element) { i, source in
          HStack(spacing: 0) {
            Button(source.name) { editor.recording = .init(target: target, previous: source) }
              .font(.system(size: 12, weight: .semibold)).padding(.leading, 10)
              .accessibilityLabel("替换\(target.name)的绑定\(source.name)")
            Button("移除", systemImage: "xmark") {
              editor.draft.bindings[source] = nil
              editor.column = 0
            }.labelStyle(.iconOnly).font(.system(size: 9, weight: .bold)).foregroundStyle(
              .secondary
            )
            .frame(width: 25, height: 28).contentShape(Rectangle())
            .accessibilityLabel("移除\(source.name)到\(target.name)的绑定")
          }.buttonStyle(.plain).fixedSize()
            .background(.primary.opacity(0.06), in: .rect(cornerRadius: 7))
            .overlay { RoundedRectangle(cornerRadius: 7).stroke(.primary.opacity(0.14)) }
            .ring(focused(index) && editor.column == i, radius: 8)
        }
        Button("添加\(target.name)的绑定", systemImage: "plus") {
          editor.recording = .init(target: target, previous: nil)
        }.labelStyle(.iconOnly).buttonStyle(.bordered).help("添加按键")
          .ring(focused(index) && editor.column >= sources.count, radius: 7)
      }
      Spacer(minLength: 0)
      Button("重置\(target.name)", systemImage: "arrow.counterclockwise") {
        editor.restore(target)
      }.labelStyle(.iconOnly).buttonStyle(.borderless).help("重置此行").disabled(!changed).opacity(
        changed ? 1 : 0)
    }.padding(.horizontal, 20).padding(.vertical, 13).frame(minHeight: 60)
      .background(focused(index) ? Color.actionFill.opacity(0.10) : .clear)
  }

  private var footer: some View {
    HStack(spacing: 10) {
      Button(editor.resetTitle + "…") { editor.prompt = .reset }
        .buttonStyle(.borderless).ring(focused(count))
      Spacer()
      if usingPad {
        HStack {
          Text("肩键切换分类")
          if editor.group != .options { Label("移除", systemImage: model.glyph(.x)) }
          Label("重置", systemImage: model.glyph(.y))
        }.font(.caption).foregroundStyle(.secondary)
      } else if model.session.live {
        Text("云端仍在运行，可能继续计时").font(.caption).foregroundStyle(.secondary)
      }
      if editor.keyboardFocus && !model.session.live && !usingPad {
        Text("⌥ ← → 切换分类 · 回车录入 · 退格移除").font(.caption).foregroundStyle(.secondary)
      }
      Button("取消") { model.requestControls(.close) }.buttonStyle(ActionStyle(kind: .secondary))
      Button("保存") { model.finishControls(.close, save: true) }.buttonStyle(ActionStyle())
        .keyboardShortcut("s", modifiers: .command).ring(focused(count + 1), radius: 20)
    }
  }
  @ViewBuilder private var dialog: some View {
    VStack(spacing: 16) {
      if let request = editor.recording {
        Image(systemName: "keyboard").font(.largeTitle)
        Text("请按下希望使用的按键").font(.title2.bold())
        if let previous = request.previous {
          Text("替换「\(previous.name)」，游戏接收「\(request.target.name)」").font(.headline)
        } else {
          Text("添加一个触发「\(request.target.name)」的按键").font(.headline)
        }
        if !editor.recordingNote.isEmpty { Text(editor.recordingNote).foregroundStyle(.orange) }
        Text("支持键盘或鼠标按键，按 Esc 取消。").foregroundStyle(.secondary)
      } else if let prompt = editor.prompt {
        switch prompt {
        case .leave:
          Text("保存更改？").font(.title2.bold())
          Text("保存后生效，放弃将恢复上次保存的设置。")
        case .replace(let source, let old, let updated):
          Text("替换已有绑定？").font(.title2.bold())
          Text("「\(source.name)」当前发送「\(old.name)」，将改为发送「\(updated.bindings[source]?.name ?? "无")」。")
        case .reset:
          Text(editor.resetTitle + "？").font(.title2.bold())
          Text("将重置当前配置的映射及鼠标选项，保存后生效。")
        case .error:
          Text("保存失败，请重试。").font(.title2.bold())
        }
        HStack {
          ForEach(Array(prompt.actions.enumerated()), id: \.offset) { i, label in
            Button(label) { model.answerControls(i) }
              .buttonStyle(ActionStyle(kind: i == prompt.actions.count - 1 ? .primary : .secondary))
              .ring(i == editor.choice, radius: 20)
          }
        }
      }
    }.padding(30).frame(width: 440)
      .background(Color.canvas, in: .rect(cornerRadius: 22)).shadow(radius: 18)
      .accessibilityElement(children: .contain).accessibilityAddTraits(.isModal)
  }
}

// Keep an arbitrary number of alternative bindings readable without horizontal scrolling.
private struct KeycapFlow: Layout {
  func positions(_ items: Subviews, width: CGFloat) -> ([CGPoint], CGSize) {
    var points = [CGPoint]()
    var x: CGFloat = 0
    var y: CGFloat = 0
    var height: CGFloat = 0
    var used: CGFloat = 0
    for item in items {
      let size = item.sizeThatFits(.unspecified)
      if x > 0 && x + size.width > width {
        x = 0
        y += height + 8
        height = 0
      }
      points.append(CGPoint(x: x, y: y))
      used = max(used, x + size.width)
      x += size.width + 8
      height = max(height, size.height)
    }
    return (points, CGSize(width: used, height: y + height))
  }
  func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
    positions(subviews, width: proposal.width ?? .infinity).1
  }
  func placeSubviews(
    in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()
  ) {
    let points = positions(subviews, width: bounds.width).0
    for (i, item) in subviews.enumerated() {
      item.place(
        at: CGPoint(x: bounds.minX + points[i].x, y: bounds.minY + points[i].y),
        proposal: .unspecified)
    }
  }
}
