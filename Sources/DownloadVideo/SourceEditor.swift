import AppKit
import SwiftUI

struct SourceEditor: NSViewRepresentable {
  var text: String
  var change: (String) -> Void
  var submit: () -> Void
  class Input: NSTextView {
    var submit: (() -> Void)?
    override func viewDidMoveToWindow() {
      super.viewDidMoveToWindow()
      DispatchQueue.main.async { [weak self] in
        guard let self, let window = self.window, window.attachedSheet == nil else { return }
        if window.firstResponder === window || window.firstResponder == nil {
          window.makeFirstResponder(self)
        }
      }
    }
    override func setAccessibilityValue(_ accessibilityValue: Any?) {
      super.setAccessibilityValue(accessibilityValue)
      didChangeText()
    }
    override func keyDown(with event: NSEvent) {
      if [36, 76].contains(event.keyCode), !event.modifierFlags.contains(.shift), !hasMarkedText() {
        submit?()
        return
      }
      if event.keyCode == 48 {
        if event.modifierFlags.contains(.shift) {
          window?.selectPreviousKeyView(nil)
        } else {
          window?.selectNextKeyView(nil)
        }
        return
      }
      super.keyDown(with: event)
    }
  }
  class Coordinator: NSObject, NSTextViewDelegate {
    var parent: SourceEditor
    init(_ parent: SourceEditor) { self.parent = parent }
    func textDidChange(_ notification: Notification) {
      if let editor = notification.object as? NSTextView { parent.change(editor.string) }
    }
  }
  func makeCoordinator() -> Coordinator { Coordinator(self) }
  func makeNSView(context: Context) -> NSScrollView {
    let scroll = NSScrollView()
    scroll.hasVerticalScroller = true
    scroll.autohidesScrollers = true
    scroll.drawsBackground = false
    let input = Input(frame: .zero)
    input.isRichText = false
    input.drawsBackground = false
    input.isAutomaticQuoteSubstitutionEnabled = false
    input.isAutomaticDashSubstitutionEnabled = false
    input.isAutomaticTextReplacementEnabled = false
    input.isAutomaticLinkDetectionEnabled = false
    input.font = NSFont(name: "Outfit-Regular", size: 14) ?? NSFont.systemFont(ofSize: 14)
    input.textColor = .labelColor
    input.insertionPointColor = NSColor(Studio.link)
    input.textContainerInset = NSSize(width: 8, height: 9)
    input.isHorizontallyResizable = false
    input.isVerticallyResizable = true
    input.autoresizingMask = [.width]
    input.textContainer?.widthTracksTextView = true
    input.textContainer?.containerSize = NSSize(width: 0, height: CGFloat.greatestFiniteMagnitude)
    input.setAccessibilityLabel("Sources")
    input.setAccessibilityHelp("Entrée pour télécharger, Maj-Entrée pour un retour à la ligne.")
    input.delegate = context.coordinator
    scroll.documentView = input
    return scroll
  }
  func updateNSView(_ scroll: NSScrollView, context: Context) {
    context.coordinator.parent = self
    guard let input = scroll.documentView as? Input else { return }
    input.submit = submit
    if input.string != text { input.string = text }
  }
}
