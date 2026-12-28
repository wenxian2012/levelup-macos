import MetalKit
import SwiftUI

private struct Screen: NSViewRepresentable {
  let surface: LUVideoSurface
  func makeNSView(context: Context) -> LUVideoSurface { surface }
  func updateNSView(_ view: LUVideoSurface, context: Context) {}
}

struct Stream: View {
  let model: Library
  let screen: LUVideoSurface
  let action: (Int) -> Void
  var body: some View {
    ZStack {
      Color.black
      Screen(surface: screen).allowsHitTesting(false)
      if model.session.ending || (!model.session.live && !model.confirming) {
        VStack(spacing: 18) {
          ProgressView()
          Text(model.session.ending ? "正在结束云游戏…" : model.status).font(.headline)
          if !model.session.ending {
            Button("取消连接") { action(3) }.buttonStyle(ActionStyle(kind: .secondary))
          }
        }.foregroundStyle(.white)
      }
      if model.session.live && model.settings["stats"] == 1 {
        Text(model.hud).font(.system(.callout, design: .monospaced)).padding(10)
          .background(.black.opacity(0.7), in: .capsule).padding(12)
          .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
          .allowsHitTesting(false)
      }
      if model.confirming || model.paused {
        Color.black.opacity(0.45)
        VStack(spacing: 16) {
          if model.confirming {
            Text("结束本次云游戏？").font(.title.bold())
            Text("结束后会释放云端实例，请确认游戏进度已经保存。").foregroundStyle(.secondary)
            HStack(spacing: 12) {
              Button("继续游戏") { action(0) }.buttonStyle(ActionStyle())
                .ring(!model.endFocused, radius: 21)
              Button("结束云游戏", role: .destructive) { action(1) }
                .buttonStyle(ActionStyle(kind: .destructive))
                .ring(model.endFocused, radius: 21)
            }
          } else {
            Text(model.session.game?.name ?? "云游戏").font(.title.bold())
              .lineLimit(2).multilineTextAlignment(.center).frame(maxWidth: 340)
            Text("云端仍在运行，可能继续计时").foregroundStyle(.secondary)
            ForEach(0..<4, id: \.self) { i in
              Button {
                action(i)
              } label: {
                HStack(spacing: 12) {
                  Image(
                    systemName: [
                      "play.fill", "arrow.up.left.and.arrow.down.right", "gearshape", "stop.fill",
                    ][i]
                  )
                  .frame(width: 20)
                  Text(["继续游戏", "切换全屏", "设置", "结束云游戏"][i])
                  Spacer()
                }.frame(width: 204)
              }.buttonStyle(ActionStyle(kind: i == 0 ? .primary : i == 3 ? .warning : .secondary))
                .ring(i == model.pauseIndex, radius: 21)
            }
          }
        }.padding(.horizontal, 32).padding(.vertical, 24).glassEffect(in: .rect(cornerRadius: 26))
      }
    }.preferredColorScheme(.dark)
  }
}

extension Application {
  func handle(_ e: NSEvent) -> NSEvent? {
    if !gameActive {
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
          e.modifierFlags.intersection([.option, .control]).isEmpty {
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
    if e.type == .keyDown || e.type == .keyUp || e.type == .flagsChanged {
      if e.modifierFlags.contains(.command) && e.type == .keyDown { return e }
      if e.type == .keyDown && !e.isARepeat {
        if e.keyCode == 53 {
          cancel()
          return nil
        }
        if e.keyCode == 103 {
          game?.toggleFullScreen(nil)
          return nil
        }
        if model.paused || model.confirming {
          if let k = [123: Pad.left, 124: .right, 125: .down, 126: .up, 36: .confirm][
            Int(e.keyCode)]
          {
            gameMenuInput(k)
            return nil
          }
        }
      }
      guard sending else { return e }
      let f = e.modifierFlags
      let flags: Int32 =
        (f.contains(.shift) ? 1 : 0) | (f.contains(.control) ? 2 : 0)
        | (f.contains(.option) ? 4 : 0)
      if e.type == .flagsChanged {
        let mods: [(NSEvent.ModifierFlags, Int32)] = [(.shift, 16), (.control, 17), (.option, 18)]
        for (flag, code) in mods where lastFlags.contains(flag) != f.contains(flag) {
          model.core.key(code, down: f.contains(flag), flags: flags)
        }
        lastFlags = f
        return e
      }
      if let code = Self.virtualKeys[Int(e.keyCode)] {
        if !e.isARepeat { model.core.key(code, down: e.type == .keyDown, flags: flags) }
        return nil
      }
      return e
    }
    guard sending, let surface else { return e }
    let p = surface.convert(e.locationInWindow, from: nil)
    let bounds = surface.bounds
    let up = [NSEvent.EventType.leftMouseUp, .rightMouseUp, .otherMouseUp].contains(e.type)
    guard bounds.contains(p) || up, bounds.width > 0, bounds.height > 0 else { return e }
    let scale = min(bounds.width / 16, bounds.height / 9)
    let nx = (p.x - bounds.midX) / (16 * scale) + 0.5
    let ny = (bounds.midY - p.y) / (9 * scale) + 0.5
    let button: Int32
    switch e.type {
    case .leftMouseDown, .leftMouseUp: button = 1
    case .otherMouseDown, .otherMouseUp: button = 2
    case .rightMouseDown, .rightMouseUp: button = 3
    default: button = 0
    }
    model.core.pointer(nx, y: ny, button: button, down: !up)
    return e
  }
  static let virtualKeys: [Int: Int32] = {
    var map: [Int: Int32] = [
      36: 13, 48: 9, 49: 32, 51: 8, 114: 45, 115: 36, 116: 33, 117: 46, 119: 35, 121: 34,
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
    for (i, code) in [122, 120, 99, 118, 96, 97, 98, 100, 101, 109, 103, 111].enumerated()
    where code != 103 {
      map[code] = Int32(112 + i)
    }
    return map
  }()
}
