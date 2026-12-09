import AppKit
import QuickLookThumbnailing
import SwiftUI

struct MediaDragHandle: View {
  let media: Media
  let title: String
  let reveal: () -> Void
  let missing: () -> Void
  let delivered: (MediaDrop) -> Void
  @ViewState private var preview: NSImage?

  private static let previews: NSCache<NSString, NSImage> = {
    let cache = NSCache<NSString, NSImage>()
    cache.countLimit = 96
    return cache
  }()
  private var key: String { media.path + "\n" + (media.fingerprint ?? "") }

  var body: some View {
    ZStack(alignment: .bottomTrailing) {
      ZStack {
        RoundedRectangle(cornerRadius: 6).fill(Studio.settingsPanel)
        if let preview {
          Image(nsImage: preview).resizable().scaledToFill()
        } else {
          Image(systemName: media.video == nil && media.audio != nil ? "waveform" : "film")
            .foregroundStyle(.secondary)
        }
      }.frame(width: 68, height: 42).clipShape(RoundedRectangle(cornerRadius: 6))
      Image(systemName: "circle.grid.2x3.fill").font(.system(size: 9))
        .foregroundStyle(.white).padding(3).background(.black.opacity(0.65), in: Capsule())
        .padding(3)
    }
    .accessibilityHidden(true)
    .overlay {
      DragSurface(media: media, title: title, preview: preview, reveal: reveal, missing: missing, delivered: delivered)
    }
    .help("Glisser vers une autre application ou double-cliquer pour afficher dans le Finder")
    .task(id: key) {
      let cacheKey = key as NSString
      preview = Self.previews.object(forKey: cacheKey)
      guard preview == nil else { return }
      let request = QLThumbnailGenerator.Request(fileAt: URL(fileURLWithPath: media.path),
        size: CGSize(width: 96, height: 64), scale: 2, representationTypes: .thumbnail)
      let generator = QLThumbnailGenerator.shared
      let result = await withTaskCancellationHandler {
        try? await generator.generateBestRepresentation(for: request)
      } onCancel: { generator.cancel(request) }
      guard !Task.isCancelled, let image = result?.nsImage else { return }
      Self.previews.setObject(image, forKey: cacheKey)
      preview = image
    }
  }
}

private struct DragSurface: NSViewRepresentable {
  let media: Media
  let title: String
  let preview: NSImage?
  let reveal: () -> Void
  let missing: () -> Void
  let delivered: (MediaDrop) -> Void

  final class Handle: NSView, NSDraggingSource {
    var content: DragSurface?
    private var start: NSPoint?
    private var completion: ((MediaDrop) -> Void)?

    override func resetCursorRects() {
      super.resetCursorRects()
      addCursorRect(bounds, cursor: .openHand)
    }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func mouseDown(with event: NSEvent) {
      start = event.clickCount == 2 ? nil : event.locationInWindow
      if event.clickCount == 2 { content?.reveal() }
    }
    override func mouseUp(with event: NSEvent) { start = nil }

    override func mouseDragged(with event: NSEvent) {
      guard let start, let content else { return }
      let location = event.locationInWindow
      guard hypot(location.x - start.x, location.y - start.y) >= 3 else { return }
      self.start = nil
      guard let url = content.media.readableDragURL else { content.missing(); return }
      let item = NSDraggingItem(pasteboardWriter: url as NSURL)
      let image = content.preview ?? NSWorkspace.shared.icon(forFile: url.path)
      item.setDraggingFrame(bounds, contents: image)
      completion = content.delivered
      beginDraggingSession(with: [item], event: event, source: self)
    }

    func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation {
      context == .outsideApplication ? [.copy, .link, .generic] : []
    }
    func draggingSession(_ session: NSDraggingSession, endedAt point: NSPoint, operation: NSDragOperation) {
      defer { completion = nil }
      guard !operation.intersection([.copy, .link, .generic]).isEmpty else { return }
      let drop = MediaDrop(date: Date(), application: Self.destination(at: point))
      if let completion { Task { @MainActor in completion(drop) } }
    }

    // Resolve the window at the drop point before another app can take focus.
    static func destination(at point: NSPoint) -> String? {
      let number = NSWindow.windowNumber(at: point, belowWindowWithWindowNumber: 0)
      guard number > 0, let windows = CGWindowListCopyWindowInfo(.optionIncludingWindow, CGWindowID(number)) as? [[String: Any]],
        let window = windows.first(where: { ($0[kCGWindowNumber as String] as? Int) == number }),
        let pid = window[kCGWindowOwnerPID as String] as? Int32,
        pid != ProcessInfo.processInfo.processIdentifier,
        let app = NSRunningApplication(processIdentifier: pid),
        app.bundleIdentifier != "com.apple.dock",
        app.activationPolicy == .regular
      else { return nil }
      return MediaDrop.name(identifier: app.bundleIdentifier, localizedName: app.localizedName)
    }
  }

  func makeNSView(context: Context) -> Handle {
    let view = Handle()
    view.setAccessibilityElement(true)
    view.setAccessibilityRole(.image)
    view.setAccessibilityHelp("Glisser ce fichier vers une autre application.")
    return view
  }
  func updateNSView(_ view: Handle, context: Context) {
    view.content = self
    view.setAccessibilityLabel("Glisser le fichier " + title)
    view.toolTip = "Glisser vers une autre application ou double-cliquer pour afficher dans le Finder"
  }
}
