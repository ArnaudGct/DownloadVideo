import AppKit
import SwiftUI

@MainActor
final class DockActivity: NSView {
  private var fraction: Double?
  private var lastCount = 0

  func update(count: Int, progress: Double?) {
    guard lastCount != count || fraction != progress else { return }
    lastCount = count
    fraction = progress
    let tile = NSApp.dockTile
    tile.badgeLabel = count > 0 ? String(count) : nil
    tile.contentView = count > 0 ? self : nil
    tile.display()
  }

  override func draw(_ dirtyRect: NSRect) {
    NSApp.applicationIconImage.draw(in: bounds)
    let d = bounds.width * 0.37
    let rect = NSRect(x: bounds.width * 0.04, y: bounds.height * 0.04, width: d, height: d)
    NSColor.white.setFill()
    NSBezierPath(ovalIn: rect).fill()
    let inner = rect.insetBy(dx: d * 0.08, dy: d * 0.08)
    NSColor(white: 0.84, alpha: 1).setFill()
    NSBezierPath(ovalIn: inner).fill()
    NSColor(Studio.primary).setFill()
    if let fraction {
      let pie = NSBezierPath()
      let center = NSPoint(x: rect.midX, y: rect.midY)
      pie.move(to: center)
      pie.appendArc(withCenter: center, radius: inner.width / 2, startAngle: 90,
        endAngle: 90 - 360 * fraction, clockwise: true)
      pie.close()
      pie.fill()
    } else {
      NSImage(systemSymbolName: "arrow.down", accessibilityDescription: nil)?
        .draw(in: inner.insetBy(dx: 4, dy: 4))
    }
  }
}

private struct WindowGrip: NSViewRepresentable {
  let reveal: () -> Void
  final class Grip: NSView {
    var reveal: (() -> Void)?
    private var start: NSEvent?
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func mouseDown(with event: NSEvent) {
      start = event.clickCount == 2 ? nil : event
      if event.clickCount == 2 { reveal?() }
    }
    override func mouseUp(with event: NSEvent) { start = nil }
    override func mouseDragged(with event: NSEvent) {
      guard let start else { return }
      self.start = nil
      window?.performDrag(with: start)
    }
    override func resetCursorRects() { addCursorRect(bounds, cursor: .openHand) }
  }
  func makeNSView(context: Context) -> Grip {
    let grip = Grip()
    grip.toolTip = "Glisser pour déplacer le widget ou double-cliquer pour afficher dans le Finder"
    return grip
  }
  func updateNSView(_ view: Grip, context: Context) { view.reveal = reveal }
}

private struct DeliveryCard: View {
  @ObservedObject var model: Workspace
  let ids: [String]
  let dismiss: (String) -> Void
  let dismissAll: () -> Void
  var body: some View {
    ScrollView {
      VStack(spacing: 0) {
        ForEach(ids, id: \.self) { id in
          HStack(spacing: 8) {
            if let op = model.operations.first(where: { $0.id == id }),
              let media = op.result, op.available != false, !model.isMoving(op) {
              MediaDragHandle(media: media, title: op.label,
                reveal: { Task { await model.reveal(op) } },
                missing: { model.missingDragFile(id, media: media) },
                delivered: { model.setDrop($0, for: id, media: media) })
              VStack(alignment: .leading, spacing: 3) {
                Label(media.drop?.label ?? "Téléchargement terminé",
                  systemImage: "checkmark.circle.fill").font(Studio.font(12, .medium)).foregroundStyle(Studio.link).lineLimit(1)
                Text(op.label).foregroundStyle(Studio.ink).font(Studio.font(14, .semibold)).lineLimit(1).truncationMode(.middle)
                Text(media.summary).font(Studio.font(12)).foregroundStyle(.secondary).lineLimit(1)
              }.frame(maxWidth: .infinity, alignment: .leading).overlay {
                WindowGrip { Task { await model.reveal(op) } }
              }
              Menu {
                Button("Afficher dans le Finder") { Task { await model.reveal(op) } }
                Button("Copier le chemin") {
                  NSPasteboard.general.clearContents()
                  NSPasteboard.general.setString(media.path, forType: .string)
                }
                if ids.count > 1 {
                  Divider()
                  Button("Tout masquer", action: dismissAll)
                }
              } label: {
                Image(systemName: "ellipsis").frame(width: 24, height: 24).contentShape(Rectangle())
              }.menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden)
                .fixedSize().accessibilityLabel("Actions du fichier").help("Actions du fichier")
            } else {
              Text("Fichier indisponible").frame(maxWidth: .infinity)
            }
            Button { dismiss(id) } label: { Image(systemName: "xmark.circle.fill").frame(width: 24, height: 24).contentShape(Rectangle()) }
              .buttonStyle(.plain).foregroundStyle(.secondary).accessibilityLabel("Masquer").help("Masquer ce fichier")
          }.padding(.horizontal, 14).frame(height: 84)
        }
      }
    }.scrollDisabled(ids.count <= 3)
      .frame(width: 414, height: CGFloat(min(ids.count, 3)) * 84)
      .clipShape(RoundedRectangle(cornerRadius: 16)).background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16))
      .overlay(RoundedRectangle(cornerRadius: 16).strokeBorder(Studio.line))
  }
}

@MainActor
final class CompletionPanel: NSObject, NSWindowDelegate {
  private let panel = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel],
    backing: .buffered, defer: true)
  private weak var model: Workspace?
  private var ids = [String]()
  private var expiry: Task<Void, Never>?
  private var deadlines = [String: ContinuousClock.Instant]()
  private var trackingMenu = false
  var isVisible: Bool { panel.isVisible }
  private var anchor: NSPoint?
  private let key = "deliveryWidgetPosition"

  override init() {
    super.init()
    panel.isOpaque = false
    panel.backgroundColor = .clear
    panel.hasShadow = true
    panel.hidesOnDeactivate = false
    panel.isReleasedWhenClosed = false
    panel.level = .floating
    panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
    panel.delegate = self
    NotificationCenter.default.addObserver(self, selector: #selector(menuChanged(_:)),
      name: NSMenu.didBeginTrackingNotification, object: nil)
    NotificationCenter.default.addObserver(self, selector: #selector(menuChanged(_:)),
      name: NSMenu.didEndTrackingNotification, object: nil)
    if let saved = UserDefaults.standard.string(forKey: key) { anchor = NSPointFromString(saved) }
  }

  @objc private func menuChanged(_ note: Notification) {
    trackingMenu = note.name == NSMenu.didBeginTrackingNotification
  }

  func show(_ id: String, in model: Workspace) {
    guard model.widgetSettings.enabled else { return }
    self.model = model
    ids.removeAll { $0 == id }
    ids.insert(id, at: 0)
    deadlines[id] = deadline()
    render()
  }

  private func deadline() -> ContinuousClock.Instant? {
    guard let seconds = model?.widgetSettings.seconds, seconds > 0 else { return nil }
    return .now.advanced(by: .seconds(seconds))
  }

  func dismiss(_ id: String) {
    guard ids.contains(id) else { return }
    ids.removeAll { $0 == id }
    deadlines[id] = nil
    render()
  }

  func dismissAll() {
    ids.removeAll()
    deadlines.removeAll()
    render()
  }

  func settingsChanged() {
    guard !ids.isEmpty else { return }
    guard model?.widgetSettings.enabled == true else { dismissAll(); return }
    for id in ids { deadlines[id] = deadline() }
    scheduleExpiry()
  }

  func resetPosition() {
    anchor = nil
    UserDefaults.standard.removeObject(forKey: key)
    if isVisible { render() }
  }

  func windowDidMove(_ notification: Notification) {
    guard panel.isVisible, NSEvent.pressedMouseButtons != 0 else { return }
    anchor = panel.frame.origin
    UserDefaults.standard.set(NSStringFromPoint(panel.frame.origin), forKey: key)
  }

  private func render() {
    expiry?.cancel()
    guard !ids.isEmpty, let model else {
      panel.orderOut(nil)
      panel.contentView = nil
      return
    }
    let card = DeliveryCard(model: model, ids: ids,
      dismiss: { [weak self] in self?.dismiss($0) },
      dismissAll: { [weak self] in self?.dismissAll() })
    if let host = panel.contentView as? NSHostingView<DeliveryCard> {
      host.rootView = card
    } else {
      panel.contentView = NSHostingView(rootView: card)
    }
    let size = NSSize(width: 414, height: CGFloat(min(ids.count, 3)) * 84)
    let screens = NSScreen.screens
    guard let screen = anchor.flatMap({ point in screens.first { $0.frame.contains(point) } })
      ?? screens.first(where: { $0.frame.contains(NSEvent.mouseLocation) }) ?? NSScreen.main else { return }
    let area = screen.visibleFrame.insetBy(dx: 12, dy: 12)
    var point = anchor ?? NSPoint(x: area.minX + 8, y: area.minY + 8)
    point.x = max(area.minX, min(point.x, area.maxX - size.width))
    point.y = max(area.minY, min(point.y, area.maxY - size.height))
    if anchor == nil { anchor = point }
    panel.setFrame(NSRect(origin: point, size: size), display: true)
    panel.orderFrontRegardless()
    scheduleExpiry()
  }

  private func scheduleExpiry() {
    expiry?.cancel()
    guard let next = deadlines.values.min() else { return }
    expiry = Task { [weak self] in
      do {
        try await Task.sleep(until: next, clock: .continuous)
        while NSEvent.pressedMouseButtons != 0 || self?.trackingMenu == true ||
          self?.panel.frame.contains(NSEvent.mouseLocation) == true {
          try await Task.sleep(for: .milliseconds(300))
        }
        try Task.checkCancellation()
        guard let self else { return }
        let now = ContinuousClock.now
        deadlines = deadlines.filter { $0.value > now }
        ids.removeAll { self.deadlines[$0] == nil }
        render()
      } catch {}
    }
  }
}
