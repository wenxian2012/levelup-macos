import SwiftUI

/// Use the same control for VoiceOver, keyboard, trackpad and controller edits.
final class PercentControl: NSSlider {
  var changed: (Int) -> Void = { _ in }
  override var acceptsFirstResponder: Bool { true }

  func track(_ point: NSPoint) {
    let margin = min(bounds.width / 4, knobThickness / 2)
    let fraction = min(1, max(0, (point.x - margin) / max(1, bounds.width - 2 * margin)))
    let next = Int((fraction * 100).rounded())
    guard integerValue != next else { return }
    integerValue = next
    changed(next)
  }
  override func mouseDown(with event: NSEvent) {
    window?.makeFirstResponder(self)
    track(convert(event.locationInWindow, from: nil))
  }
  override func mouseDragged(with event: NSEvent) {
    track(convert(event.locationInWindow, from: nil))
  }
  override func mouseUp(with event: NSEvent) { track(convert(event.locationInWindow, from: nil)) }
  @objc func sendEdit() { changed(integerValue) }
}

struct PercentSlider: NSViewRepresentable {
  let label: String
  @Binding var value: Int
  func makeNSView(context: Context) -> PercentControl {
    let view = PercentControl(frame: .zero)
    view.minValue = 0
    view.maxValue = 100
    view.isContinuous = true
    view.target = view
    view.action = #selector(PercentControl.sendEdit)
    view.setAccessibilityLabel(label)
    view.setContentHuggingPriority(.defaultLow, for: .horizontal)
    return view
  }
  func updateNSView(_ view: PercentControl, context: Context) {
    view.changed = { value = $0 }
    if view.integerValue != value { view.integerValue = value }
  }
}
