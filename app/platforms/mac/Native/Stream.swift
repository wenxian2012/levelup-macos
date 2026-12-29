import MetalKit
import SwiftUI

private struct Screen: NSViewRepresentable {
  let surface: LUVideoSurface
  func makeNSView(context: Context) -> LUVideoSurface { surface }
  func updateNSView(_ view: LUVideoSurface, context: Context) {}
}

struct StreamMetrics: Equatable {
  static let warningRTT = 100
  let resolution: String
  let fps: Int?
  let rtt: Int?
  let lost: UInt64?
  var highLatency: Bool { (rtt ?? -1) >= Self.warningRTT }

  init(_ status: [String: String]) {
    func number(_ key: String) -> Int? {
      guard let raw = status[key], let value = Int(raw), value >= 0 else { return nil }
      return value
    }
    if let width = number("width"), let height = number("height"), width > 0, height > 0 {
      resolution = "\(width) × \(height)"
    } else {
      resolution = "—"
    }
    fps = number("fps")
    rtt = number("rttMs")
    lost = status["lost"].flatMap(UInt64.init)
  }
}

struct PerformanceHUD: View {
  let metrics: StreamMetrics

  var body: some View {
    HStack(spacing: 14) {
      Text(metrics.resolution)
      Text((metrics.fps.map(String.init) ?? "—") + " FPS")
      HStack(spacing: 5) {
        Image(
          systemName: metrics.highLatency
            ? "exclamationmark.triangle.fill" : "antenna.radiowaves.left.and.right"
        )
        .font(.caption).accessibilityHidden(true)
        Text((metrics.rtt.map(String.init) ?? "—") + " ms")
      }
      .foregroundStyle(metrics.highLatency ? Color(red: 1, green: 0.38, blue: 0.36) : .white)
      .accessibilityLabel(metrics.highLatency ? "网络延迟过高" : "网络往返延迟")
      .accessibilityValue(metrics.rtt.map { "\($0) 毫秒" } ?? "暂无数据")
      Text("丢包 " + (metrics.lost.map(String.init) ?? "—"))
    }
    .font(.system(size: 12, weight: .medium)).monospacedDigit().foregroundStyle(.white)
    .lineLimit(1).minimumScaleFactor(0.8)
    .padding(.horizontal, 13).padding(.vertical, 7)
    .background(.black.opacity(0.8), in: Capsule())
    .overlay { Capsule().strokeBorder(.white.opacity(0.15)) }
    .accessibilityElement(children: .combine).allowsHitTesting(false)
  }
}

enum GameAction: String, CaseIterable {
  case resume = "继续游戏"
  case pointer = "鼠标模式"
  case fullscreen = "切换全屏"
  case hud = "性能 HUD"
  case settings = "设置"
  case stop = "结束云游戏"
  var icon: String {
    switch self {
    case .resume: return "play.fill"
    case .pointer: return "computermouse"
    case .hud: return "gauge.with.dots.needle.50percent"
    case .fullscreen: return "arrow.up.left.and.arrow.down.right"
    case .settings: return "gearshape"
    case .stop: return "stop.fill"
    }
  }
}

struct Stream: View {
  let model: Library
  let screen: LUVideoSurface
  let action: (GameAction) -> Void
  let confirmEnd: () -> Void
  var body: some View {
    ZStack {
      Color.black
      Screen(surface: screen).allowsHitTesting(false)
      if model.session.ending || (!model.session.live && !model.confirming) {
        VStack(spacing: 18) {
          ProgressView()
          Text(model.session.ending ? "正在结束云游戏…" : model.status).font(.headline)
          if !model.session.ending {
            Button("取消连接") { action(.stop) }.buttonStyle(ActionStyle(kind: .secondary))
          }
        }.foregroundStyle(.white)
      }
      if model.session.live && !model.confirming && !model.paused
        && (model.recoverPointer || !model.inputHint.isEmpty)
      {
        Label(
          model.recoverPointer ? "点击画面恢复鼠标捕获   ·   ⇧⌘P 游戏菜单" : model.inputHint,
          systemImage: "computermouse"
        )
        .font(.callout.weight(.medium)).foregroundStyle(.white)
        .padding(.horizontal, 16).padding(.vertical, 10).background(
          .black.opacity(0.78), in: .capsule
        )
        .padding(.top, model.showsHUD ? 50 : 16).frame(maxHeight: .infinity, alignment: .top)
        .allowsHitTesting(false)
      }
      if model.confirming || model.paused {
        Color.black.opacity(0.45)
        GeometryReader { geometry in
          let compact = geometry.size.height < 490
          menu(compact: compact)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .padding(.top, compact ? 42 : 0)
        }
      }
      if model.session.live && model.showsHUD, let metrics = model.hud {
        PerformanceHUD(metrics: metrics)
          .padding(10).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
          .allowsHitTesting(false)
      }
    }.preferredColorScheme(.dark)
  }

  private func menu(compact: Bool) -> some View {
    VStack(spacing: compact ? 5 : 12) {
      if model.confirming {
        Text("结束本次云游戏？").font(.title.bold())
        Text("结束后会释放云端实例，请确认游戏进度已经保存。").foregroundStyle(.white.opacity(0.76))
        HStack(spacing: 12) {
          Button(model.paused ? "返回菜单" : "继续游戏") { action(.resume) }.buttonStyle(ActionStyle())
            .ring(!model.endFocused, radius: 21)
          Button("结束云游戏", role: .destructive) { confirmEnd() }
            .buttonStyle(ActionStyle(kind: .destructive))
            .ring(model.endFocused, radius: 21)
        }
      } else {
        Text(model.session.game?.name ?? "云游戏").font(compact ? .headline : .title.bold())
          .lineLimit(1).frame(maxWidth: 340)
        Text("云端仍在运行，可能继续计时").foregroundStyle(.white.opacity(0.76))
        VStack(spacing: compact ? 4 : 9) {
          ForEach(GameAction.allCases, id: \.self) { item in
            Group {
              if item == .hud {
                Toggle(isOn: Binding(get: { model.showsHUD }, set: model.setHUD)) {
                  HStack(spacing: 12) {
                    Image(systemName: item.icon).frame(width: 20)
                    Text(item.rawValue)
                    Spacer()
                  }
                }
                .foregroundStyle(.white).toggleStyle(.switch).controlSize(.small)
                .font(.system(size: 13, weight: .semibold))
                .frame(width: 224, height: 36).padding(.horizontal, 16)
                .background(.primary.opacity(0.075), in: Capsule())
                .overlay { Capsule().strokeBorder(.primary.opacity(0.09)).allowsHitTesting(false) }
              } else {
                Button {
                  action(item)
                } label: {
                  HStack(spacing: 12) {
                    Image(systemName: item.icon).frame(width: 20)
                    Text(item.rawValue)
                    Spacer()
                    if item == .pointer {
                      Text(model.wantsCapture ? "捕获鼠标" : "自由指针").foregroundStyle(
                        .white.opacity(0.76))
                      Image(systemName: "chevron.up.chevron.down").font(.caption)
                    }
                  }.frame(width: 224)
                    .foregroundStyle(item == .resume ? Color.actionText : .white)
                }
                .buttonStyle(
                  ActionStyle(
                    kind: item == .resume ? .primary : item == .stop ? .warning : .secondary)
                )
              }
            }
            .overlay {
              if item == model.pauseChoice {
                Capsule().strokeBorder(Color.actionFill, lineWidth: 2)
                  .padding(-3).allowsHitTesting(false)
              }
            }
          }
        }
        if !compact && model.connected && model.gamePadHints {
          HStack {
            Label("确认", systemImage: model.glyph(.confirm))
            Label("返回", systemImage: model.glyph(.cancel))
          }.font(.callout).foregroundStyle(.white.opacity(0.76))
        } else if !compact {
          Text("⇧⌘M 切换鼠标   ·   ⇧⌘P 游戏菜单").font(.callout).foregroundStyle(.white.opacity(0.76))
        }
      }
    }
    .foregroundStyle(.white)
    .padding(.horizontal, 32).padding(.vertical, compact ? 10 : 18)
    .background(.black.opacity(0.38), in: .rect(cornerRadius: 26))
    .glassEffect(in: .rect(cornerRadius: 26))
  }
}

extension Application {
  func handle(_ e: NSEvent) -> NSEvent? {
    if !gameActive {
      if model.visiblePanel == .controls && lobby.attachedSheet?.isKeyWindow == true
        && e.window === lobby.attachedSheet && model.controlsEvent(e)
      {
        return nil
      }
      if [.mouseMoved, .leftMouseDown, .scrollWheel, .keyDown].contains(e.type) && model.padMode {
        model.padMode = false
      }
      if e.type == .keyDown, model.panel != model.visiblePanel,
        !e.modifierFlags.contains(.command), [36, 76, 123, 124, 125, 126].contains(Int(e.keyCode))
      {
        return nil
      }
      if e.type == .keyDown, model.panel == .detail, lobby.attachedSheet?.isKeyWindow == true,
        e.modifierFlags.intersection([.command, .option, .control]).isEmpty,
        let key = [123: Pad.left, 124: .right, 125: .down, 126: .up, 36: .confirm, 76: .confirm][
          Int(e.keyCode)]
      {
        // A held Return that opened details must never start a paid session.
        if key == .confirm && e.isARepeat { return nil }
        model.padMode = true
        model.navigate(key)
        return nil
      }
      if e.type == .keyDown && !e.modifierFlags.contains(.command) && model.panel == nil
        && lobby.isKeyWindow && !(lobby.firstResponder is NSTextView)
      {
        if e.keyCode == 49, model.preview.source != nil,
          e.modifierFlags.intersection([.option, .control]).isEmpty
        {
          if !e.isARepeat { model.preview.toggle() }
          return nil
        }
        if let key = [123: Pad.left, 124: .right, 125: .down, 126: .up, 36: .confirm, 53: .cancel][
          Int(e.keyCode)]
        {
          model.padMode = true
          model.navigate(key)
          return nil
        }
      }
      return e
    }
    guard e.window === game else { return e }
    if model.panel == .controls && !model.confirming { return e }
    if e.type == .keyDown || e.type == .keyUp || e.type == .flagsChanged {
      let code = Int(e.keyCode)
      if e.type == .flagsChanged {
        if sending { desktop.modifiers(e.modifierFlags) }
        return e
      }
      if e.type == .keyDown {
        if e.modifierFlags.contains(.command) {
          // Dispatch before AppKit resolves ⌘M (minimize) or a game view swallows the shortcut.
          if e.modifierFlags.intersection([.command, .shift, .option, .control]) == [
            .command, .shift,
          ],
            model.session.live, !model.confirming, !transitioning,
            let key = e.charactersIgnoringModifiers?.lowercased(), key == "m" || key == "p"
          {
            if !e.isARepeat {
              if key == "m" { toggleCapture() } else { toggleGameMenu() }
            }
            return nil
          }
          return e
        }
        if model.gamePadHints { model.gamePadHints = false }
        if code == 53 && (!sending || !model.input.gameEsc) {
          if !e.isARepeat && !transitioning { cancel() }
          return nil
        }
        if code == 103 && (!sending || !model.input.gameF11) {
          if !e.isARepeat && !transitioning { game?.toggleFullScreen(nil) }
          return nil
        }
        if model.paused || model.confirming {
          if let k = [
            123: Pad.left, 124: .right, 125: .down, 126: .up, 36: .confirm, 76: .confirm,
          ][code] {
            if k != .confirm || !e.isARepeat { gameMenuInput(k) }
            return nil
          }
        }
      }
      guard sending, let vk = Self.virtualKeys[code] else { return e }
      if !e.isARepeat {
        let down = e.type == .keyDown
        var location: CGPoint?
        if !desktop.captured, let game, let surface, case .mouse = model.input.target(.keyboard(vk))
        {
          location = PointerMotion.point(
            surface.convert(game.mouseLocationOutsideOfEventStream, from: nil),
            in: surface.videoRect, flipped: surface.isFlipped, releasing: !down)
        }
        if !model.recoverPointer || !down || location == nil {
          desktop.key(vk, down: down, preferences: model.input, point: location)
        }
      }
      return nil
    }
    if model.gamePadHints
      && (e.type == .leftMouseDown || e.type == .rightMouseDown
        || (e.type == .mouseMoved && abs(e.deltaX) + abs(e.deltaY) > 3))
    {
      model.gamePadHints = false
    }
    guard sending, let surface else { return e }
    let up = [NSEvent.EventType.leftMouseUp, .rightMouseUp, .otherMouseUp].contains(e.type)
    let point =
      desktop.captured
      ? nil
      : PointerMotion.point(
        surface.convert(e.locationInWindow, from: nil),
        in: surface.videoRect, flipped: surface.isFlipped, releasing: up)
    if model.recoverPointer {
      if e.type == .leftMouseDown && point != nil {
        setCapture(true, recovering: true)
        return nil
      }
      return e
    }
    return desktop.pointer(e, point: point, preferences: model.input) ? nil : e
  }
  static let virtualKeys: [Int: Int32] = {
    var map: [Int: Int32] = [
      53: 27, 36: 13, 76: 13, 48: 9, 49: 32, 51: 8, 114: 45, 115: 36, 116: 33, 117: 46, 119: 35,
      121: 34,
      123: 37, 124: 39, 125: 40, 126: 38, 27: 189, 24: 187, 33: 219, 30: 221, 42: 220, 41: 186,
      39: 222,
      43: 188, 47: 190, 44: 191, 50: 192,
    ]
    for (i, code) in [
      0, 11, 8, 2, 14, 3, 5, 4, 34, 38, 40, 37, 46, 45, 31, 35, 12, 15, 1, 17, 32, 9, 13, 7, 16, 6,
    ].enumerated() {
      map[code] = Int32(65 + i)
    }
    for (i, code) in [29, 18, 19, 20, 21, 23, 22, 26, 28, 25].enumerated() {
      map[code] = Int32(48 + i)
    }
    for (i, code) in [122, 120, 99, 118, 96, 97, 98, 100, 101, 109, 103, 111].enumerated() {
      map[code] = Int32(112 + i)
    }
    return map
  }()
}
