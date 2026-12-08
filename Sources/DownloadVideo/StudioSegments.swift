import AppKit
import SwiftUI

private typealias SegmentState<T> = SwiftUI.State<T>

struct SegmentOption<Value: Hashable>: Identifiable {
  let id: Value
  let title: String
  let icon: String?

  init(_ id: Value, _ title: String, icon: String? = nil) {
    self.id = id
    self.title = title
    self.icon = icon
  }
}

/// Native settings tabs from Tracker. The group supplies its own focus indicator.
struct StudioSegments<Value: Hashable>: View {
  let title: String
  @Binding var selection: Value
  let options: [SegmentOption<Value>]
  @Environment(\.colorScheme) private var scheme
  @Environment(\.layoutDirection) private var direction
  @FocusState private var focused: Value?
  @SegmentState private var legacyFocus: Value?

  private var rail: Color {
    scheme == .dark ? Color(white: 0.13) : Color(red: 238/255, green: 238/255, blue: 239/255)
  }
  private var paper: Color { scheme == .dark ? Color(white: 0.09) : .white }
  private var ink: Color { scheme == .dark ? .primary : Color(red: 25/255, green: 35/255, blue: 58/255) }
  private var muted: Color { scheme == .dark ? .secondary : Color(red: 89/255, green: 102/255, blue: 123/255) }

  private func next(_ step: Int) -> Value {
    guard let index = options.firstIndex(where: { $0.id == selection }) else { return selection }
    let distance = direction == .rightToLeft ? -step : step
    return options[(index + distance + options.count) % options.count].id
  }

  var body: some View {
    if #available(macOS 14, *) {
      segments.focusEffectDisabled()
    } else {
      segments
    }
  }

  private var segments: some View {
    HStack(spacing: 2) {
      ForEach(options) { option in
        if #available(macOS 14, *) {
          Button {
            selection = option.id
            focused = option.id
          } label: {
            segmentLabel(option, hasFocus: focused == option.id)
          }
          .buttonStyle(.plain).focusable().focused($focused, equals: option.id)
          .onKeyPress(.leftArrow) { moveFocus(-1) }
          .onKeyPress(.rightArrow) { moveFocus(1) }
          .accessibilityAddTraits(selection == option.id ? .isSelected : [])
        } else {
          segmentLabel(option, hasFocus: legacyFocus == option.id).accessibilityHidden(true)
            .overlay {
              LegacySegmentInput(title: option.title, selected: selection == option.id,
                wantsFocus: legacyFocus == option.id,
                activate: { selection = option.id },
                navigate: { step in
                  let value = next(step)
                  selection = value
                  legacyFocus = value
                },
                focusChanged: { active in
                  if active { legacyFocus = option.id }
                  else if legacyFocus == option.id { legacyFocus = nil }
                })
              .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
      }
    }
    .padding(3).background(rail, in: RoundedRectangle(cornerRadius: 8))
    .accessibilityElement(children: .contain).accessibilityLabel(title)
  }

  @available(macOS 14, *)
  private func moveFocus(_ step: Int) -> KeyPress.Result {
    let value = next(step)
    selection = value
    focused = value
    return .handled
  }

  private func segmentLabel(_ option: SegmentOption<Value>, hasFocus: Bool) -> some View {
    let selected = selection == option.id
    let shape = RoundedRectangle(cornerRadius: 6)
    return HStack(spacing: 6) {
      if let icon = option.icon {
        Image(systemName: icon).font(.system(size: 13, weight: .medium))
          .frame(width: 15, height: 15)
          .foregroundStyle(selected ? Studio.link : muted).accessibilityHidden(true)
      }
      Text(verbatim: option.title).lineLimit(1).font(.custom("Outfit", size: 13).weight(.medium))
        .foregroundStyle(selected ? ink : muted)
    }
    .padding(.horizontal, 10).frame(height: 30)
    .background { if selected { shape.fill(paper).shadow(color: .black.opacity(0.15), radius: 1, y: 1) } }
    .overlay { if hasFocus { shape.strokeBorder(.primary.opacity(0.32), lineWidth: 1) } }
    .contentShape(Rectangle())
  }
}

/// Ventura predates focusEffectDisabled. An AppKit button handles input over the same SwiftUI label.
private struct LegacySegmentInput: NSViewRepresentable {
  let title: String
  let selected: Bool
  let wantsFocus: Bool
  let activate: () -> Void
  let navigate: (Int) -> Void
  let focusChanged: (Bool) -> Void

  final class Input: NSButton {
    var actions: LegacySegmentInput?
    override var intrinsicContentSize: NSSize { .zero }
    override var acceptsFirstResponder: Bool { true }
    @objc func choose() {
      window?.makeFirstResponder(self)
      actions?.activate()
    }
    override func becomeFirstResponder() -> Bool {
      let accepted = super.becomeFirstResponder()
      if accepted { actions?.focusChanged(true) }
      return accepted
    }
    override func resignFirstResponder() -> Bool {
      let resigned = super.resignFirstResponder()
      if resigned { actions?.focusChanged(false) }
      return resigned
    }
    override func keyDown(with event: NSEvent) {
      switch event.keyCode {
      case 123: actions?.navigate(-1)
      case 124: actions?.navigate(1)
      default: super.keyDown(with: event)
      }
    }
  }

  func makeNSView(context: Context) -> Input {
    let button = Input()
    button.isBordered = false
    button.isTransparent = true
    button.focusRingType = .none
    button.target = button
    button.action = #selector(Input.choose)
    return button
  }
  func updateNSView(_ button: Input, context: Context) {
    button.actions = self
    button.setAccessibilityLabel(title)
    button.setAccessibilitySelected(selected)
    if wantsFocus, let window = button.window, window.firstResponder !== button {
      window.makeFirstResponder(button)
    }
  }
}
