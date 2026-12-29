import SwiftUI

/// Use the same control for VoiceOver, keyboard, trackpad and controller edits.
final class PercentControl: NSSlider {
  var step = 1
  var changed: (Int) -> Void = { _ in }
  override var acceptsFirstResponder: Bool { true }

  func track(_ point: NSPoint) {
    let margin = min(bounds.width / 4, knobThickness / 2)
    let fraction = min(1, max(0, (point.x - margin) / max(1, bounds.width - 2 * margin)))
    let next = snapped(minValue + fraction * (maxValue - minValue))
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
  func snapped(_ value: Double) -> Int {
    min(
      Int(maxValue),
      max(Int(minValue), Int(minValue) + Int(((value - minValue) / Double(step)).rounded()) * step))
  }
  override func keyDown(with event: NSEvent) {
    switch event.keyCode {
    case 123, 125:
      integerValue = snapped(doubleValue - Double(step))
      changed(integerValue)
    case 124, 126:
      integerValue = snapped(doubleValue + Double(step))
      changed(integerValue)
    default: super.keyDown(with: event)
    }
  }
  @objc func sendEdit() {
    integerValue = snapped(doubleValue)
    changed(integerValue)
  }
}

struct PercentSlider: NSViewRepresentable {
  let label: String
  @Binding var value: Int
  var range = 0...100
  var step = 1
  func makeNSView(context: Context) -> PercentControl {
    let view = PercentControl(frame: .zero)
    view.minValue = Double(range.lowerBound)
    view.maxValue = Double(range.upperBound)
    view.step = step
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
