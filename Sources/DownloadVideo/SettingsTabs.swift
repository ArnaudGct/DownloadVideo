import AppKit
import SwiftUI

struct SettingsTabs: NSViewRepresentable {
  @Binding var section: String
  private let names = ["Général", "Moteurs"]
  final class Coordinator: NSObject {
    var select: (Int) -> Void
    init(_ select: @escaping (Int) -> Void) { self.select = select }
    @objc func changed(_ sender: NSSegmentedControl) { select(sender.selectedSegment) }
  }
  func makeCoordinator() -> Coordinator { Coordinator { index in section = names[index] } }
  func makeNSView(context: Context) -> NSSegmentedControl {
    let control = NSSegmentedControl(
      labels: names, trackingMode: .selectOne, target: context.coordinator,
      action: #selector(Coordinator.changed(_:)))
    control.controlSize = .regular
    control.segmentStyle = .automatic
    control.segmentDistribution = .fillEqually
    control.selectedSegmentBezelColor = NSColor(Studio.primary)
    control.setAccessibilityLabel("Réglages")
    return control
  }
  func updateNSView(_ control: NSSegmentedControl, context: Context) {
    control.selectedSegment = names.firstIndex(of: section) ?? 0
  }
  func sizeThatFits(_ proposal: ProposedViewSize, nsView: NSSegmentedControl, context: Context)
    -> CGSize?
  {
    CGSize(width: 268, height: 24)
  }
}
