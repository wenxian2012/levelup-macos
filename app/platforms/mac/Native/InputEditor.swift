import SwiftUI

enum BindingGroup: String, CaseIterable {
  case options = "鼠标设置"
  case mouse = "鼠标按键"
  case common = "常用按键"
  case letters = "字母键"
  case numbers = "数字键"
  case arrows = "方向键"
  case functions = "功能键"
  var icon: String {
    switch self {
    case .options: return "slider.horizontal.3"
    case .mouse: return "computermouse"
    case .common: return "keyboard"
    case .letters: return "abc"
    case .numbers: return "123.rectangle"
    case .arrows: return "arrow.up.and.down.and.arrow.left.and.right"
    case .functions: return "fn"
    }
  }
  var targets: [InputBinding] {
    let keys: [Int32]
    switch self {
    case .options: return []
    case .mouse: return [.mouse(.left), .mouse(.right), .mouse(.middle)]
    case .common: keys = [32, 13, 9, 8, 16, 17, 18, 27] + Array(186...192) + Array(219...222)
    case .letters: keys = Array(65...90)
    case .numbers: keys = Array(48...57)
    case .arrows: keys = [37, 38, 39, 40, 33, 34, 35, 36, 45, 46]
    case .functions: keys = Array(112...123)
    }
    return keys.map(InputBinding.keyboard)
  }
}

@MainActor @Observable
final class InputEditor {
  enum Destination {
    case close
    case scope(String?)
  }
  enum Prompt {
    case leave(Destination)
    case replace(InputBinding, InputBinding, InputPreferences)
    case reset, error
    var actions: [String] {
      switch self {
      case .leave: return ["继续编辑", "放弃", "保存"]
      case .replace: return ["取消", "替换"]
      case .reset: return ["取消", "重置"]
      case .error: return ["好"]
      }
    }
  }
  struct Recording {
    let target: InputBinding
    let previous: InputBinding?
  }
  var origin = Panel.settings
  var scope: String?
  var baseline = InputPreferences()
  var original = InputPreferences()
  var draft = InputPreferences()
  var group = BindingGroup.mouse
  var query = ""
  var changedOnly = false
  var recording: Recording? { didSet { recordingNote = "" } }
  var prompt: Prompt? { didSet { choice = 0 } }
  var choice = 0
  var row = 0
  var column = 0
  var keyboardFocus = false
  var recordingNote = ""
  var dirty: Bool { draft != original }
  var resetTitle: String { scope == nil ? "恢复默认设置" : "恢复使用全局设置" }

  func load(_ id: String?, from config: InputConfiguration) {
    scope = id
    baseline = id == nil ? InputPreferences() : config.effective(nil)
    original = config.effective(id)
    draft = original
    recording = nil
    prompt = nil
    select(.mouse)
  }
  func select(_ category: BindingGroup) {
    group = category
    query = ""
    changedOnly = false
    row = 0
    column = 0
  }
  func changed(_ target: InputBinding) -> Bool {
    draft.sources(for: target) != baseline.sources(for: target)
  }
  var targets: [InputBinding] {
    let text = query.trimmingCharacters(in: .whitespaces)
    if text.isEmpty && !changedOnly { return group.targets }
    return BindingGroup.allCases.flatMap(\.targets).filter { target in
      if changedOnly && !changed(target) { return false }
      return text.isEmpty || target.name.localizedCaseInsensitiveContains(text)
        || draft.sources(for: target).contains { $0.name.localizedCaseInsensitiveContains(text) }
    }
  }

  func record(_ source: InputBinding) {
    guard let request = recording else { return }
    guard InputBinding.sources.contains(source) else {
      recordingNote = "此键已保留，请选择其他按键。"
      return
    }
    recording = nil
    let old = draft.bindings[source]
    if old == request.target { return }
    var updated = draft
    if let previous = request.previous { updated.bindings[previous] = nil }
    updated.bindings[source] = request.target
    if let old {
      prompt = .replace(source, old, updated)
    } else {
      draft = updated
    }
    column = 0
  }

  func restore(_ target: InputBinding) {
    var updated = draft
    var conflict: (InputBinding, InputBinding)?
    for source in InputBinding.sources
    where draft.bindings[source] == target || baseline.bindings[source] == target {
      if let current = draft.bindings[source], current != target { conflict = (source, current) }
      updated.bindings[source] = baseline.bindings[source]
    }
    if let (key, old) = conflict { prompt = .replace(key, old, updated) } else { draft = updated }
    column = 0
  }
  func adjust(_ direction: Int) {
    switch row {
    case 0: draft.sensitivity = min(300, max(25, draft.sensitivity + direction * 5))
    case 1: draft.invertY.toggle()
    case 2: draft.invertScroll.toggle()
    case 3: draft.gameEsc.toggle()
    case 4: draft.gameF11.toggle()
    default: break
    }
  }
}

extension Library {
  func openControls(_ id: String?) {
    let editor = InputEditor()
    editor.origin = panel == .detail ? .detail : .settings
    editor.load(id, from: inputConfig)
    controls = editor
    panel = .controls
  }
  func requestControls(_ destination: InputEditor.Destination) {
    if controls.dirty {
      controls.prompt = .leave(destination)
    } else {
      finishControls(destination, save: false)
    }
  }
  func finishControls(_ destination: InputEditor.Destination, save: Bool) {
    guard panel == .controls else { return }
    if save && controls.dirty {
      var config = inputConfig
      config.update(controls.draft, for: controls.scope)
      guard config.save(inputDefaults) else {
        controls.prompt = .error
        return
      }
      inputConfig = config
      input = config.effective(session.game?.id)
    }
    switch destination {
    case .close:
      controls.recording = nil
      panel = controls.origin
      focus = panel == .detail ? 3 : SettingRow.controls.rawValue
    case .scope(let id):
      let selectingScope = controls.row == -1
      controls.load(id, from: inputConfig)
      if selectingScope { controls.row = -1 }
    }
  }
  func answerControls(_ index: Int) {
    let editor = controls
    guard let prompt = editor.prompt else { return }
    editor.prompt = nil
    guard index > 0 else { return }
    switch prompt {
    case .leave(let destination): finishControls(destination, save: index == 2)
    case .reset: editor.draft = editor.baseline
    case .replace(_, _, let updated): editor.draft = updated
    case .error: break
    }
  }
  func controlsEvent(_ event: NSEvent) -> Bool {
    guard panel == .controls else { return false }
    let editor = controls
    if event.type == .leftMouseDown || event.type == .scrollWheel { editor.keyboardFocus = false }
    if event.modifierFlags.contains(.command) {
      editor.recording = nil
      if event.type == .keyDown && event.keyCode == 13 {
        if !event.isARepeat && editor.prompt == nil { requestControls(.close) }
        return true
      }
      return false
    }
    if event.type == .keyDown && event.keyCode == 53 {
      if !event.isARepeat { navigateControls(.cancel) }
      return true
    }
    if editor.recording != nil {
      if event.type == .keyDown, !event.isARepeat,
        let vk = Application.virtualKeys[Int(event.keyCode)]
      {
        editor.record(.keyboard(vk))
      } else if [.leftMouseDown, .rightMouseDown, .otherMouseDown].contains(event.type),
        let button = MouseButton(rawValue: event.buttonNumber)
      {
        editor.record(.mouse(button))
      }
      return true
    }
    if event.type == .keyDown, editor.prompt != nil {
      if let key = [123: Pad.left, 124: .right, 36: .confirm, 76: .confirm][Int(event.keyCode)],
        !event.isARepeat
      {
        navigateControls(key)
      }
      return true
    }
    if event.type == .keyDown, !event.modifierFlags.contains(.control) {
      // AppKit often auto-focuses the search field when presenting a sheet.
      // Keep text editing keys native, but let Down or Return enter the results.
      if let field = event.window?.firstResponder as? NSTextView {
        guard !field.hasMarkedText(), [125, 126, 36, 76].contains(event.keyCode) else {
          return false
        }
        event.window?.makeFirstResponder(nil)
        if event.keyCode == 36 || event.keyCode == 76 {
          editor.row = 0
          editor.column = 0
          editor.keyboardFocus = true
          return true
        }
      }
      let keys: [UInt16: Pad] = [
        123: .left, 124: .right, 125: .down, 126: .up, 36: .confirm, 76: .confirm, 51: .x,
      ]
      if var key = keys[event.keyCode] {
        if event.modifierFlags.contains(.option) {
          guard key == .left || key == .right else { return false }
          key = key == .left ? .previous : .next
        }
        if !event.isARepeat || [.up, .down, .left, .right].contains(key) {
          padMode = false
          editor.keyboardFocus = true
          navigateControls(key)
        }
        return true
      }
    }
    return false
  }

  func navigateControls(_ key: Pad) {
    let editor = controls
    let cancel = key == .cancel || key == .back
    if editor.recording != nil {
      if cancel { editor.recording = nil }
      return
    }
    let delta = key == .up || key == .left || key == .previous ? -1 : 1
    if let prompt = editor.prompt {
      if cancel {
        answerControls(0)
      } else if key == .confirm {
        answerControls(editor.choice)
      } else if [.left, .right, .up, .down].contains(key) {
        editor.choice = (editor.choice + delta + prompt.actions.count) % prompt.actions.count
      }
      return
    }
    if cancel {
      requestControls(.close)
      return
    }
    if key == .start {
      finishControls(.close, save: true)
      return
    }
    if key == .previous || key == .next {
      let groups = BindingGroup.allCases
      editor.select(
        groups[((groups.firstIndex(of: editor.group) ?? 0) + groups.count + delta) % groups.count])
      return
    }
    let targets = editor.targets
    let count = editor.group == .options ? 5 : targets.count
    // Scope precedes the visible rows, reset and save follow them.
    if key == .up || key == .down {
      editor.row = (editor.row + 1 + delta + count + 3) % (count + 3) - 1
      editor.column = 0
    } else if editor.row == -1 {
      guard [.left, .right, .confirm].contains(key) else { return }
      let ids: [String?] = [nil] + games.map { $0.id }
      let i = ids.firstIndex(of: editor.scope) ?? 0
      requestControls(.scope(ids[(i + delta + ids.count) % ids.count]))
    } else if editor.row >= count {
      if key == .confirm {
        if editor.row == count {
          editor.prompt = .reset
        } else {
          finishControls(.close, save: true)
        }
      }
    } else if editor.group == .options {
      if [.left, .right, .confirm].contains(key) { editor.adjust(delta) }
      if key == .y {
        switch editor.row {
        case 0: editor.draft.sensitivity = editor.baseline.sensitivity
        case 1: editor.draft.invertY = editor.baseline.invertY
        case 2: editor.draft.invertScroll = editor.baseline.invertScroll
        case 3: editor.draft.gameEsc = editor.baseline.gameEsc
        case 4: editor.draft.gameF11 = editor.baseline.gameF11
        default: break
        }
      }
    } else if targets.indices.contains(editor.row) {
      let target = targets[editor.row]
      let sources = editor.draft.sources(for: target)
      editor.column = min(editor.column, sources.count)
      if key == .left || key == .right {
        editor.column = (editor.column + sources.count + 1 + delta) % (sources.count + 1)
      } else if key == .confirm {
        editor.recording = .init(
          target: target,
          previous: sources.indices.contains(editor.column) ? sources[editor.column] : nil)
      } else if key == .x && sources.indices.contains(editor.column) {
        editor.draft.bindings[sources[editor.column]] = nil
        editor.column = 0
      } else if key == .y {
        editor.restore(target)
      }
    }
  }
}
