import CoreText
import SwiftUI

typealias ViewState<Value> = SwiftUI.State<Value>

enum Page: String, CaseIterable {
  case download = "Télécharger"
  case history = "Historique"
  case settings = "Réglages"
  var symbol: String {
    switch self {
    case .download: return "arrow.down.to.line"
    case .history: return "clock.arrow.circlepath"
    case .settings: return "gearshape"
    }
  }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
  weak var workspace: Workspace?
  func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
    guard let workspace, !workspace.movingPaths.isEmpty else { return .terminateNow }
    workspace.onMovesFinished = { sender.reply(toApplicationShouldTerminate: true) }
    return .terminateLater
  }
  func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
    workspace?.operations.contains(where: \.active) != true && workspace?.widgetVisible != true
  }
  func applicationWillTerminate(_ notification: Notification) { workspace?.shutdown() }
}

@main
struct DownloadVideoApp: App {
  @NSApplicationDelegateAdaptor(AppDelegate.self) var delegate
  @StateObject private var model = Workspace()
  @StateObject private var updates = AppUpdates()
  init() {
    if let font = Bundle.main.url(forResource: "Outfit", withExtension: "ttf") {
      CTFontManagerRegisterFontsForURL(font as CFURL, .process, nil)
    }
  }
  var body: some Scene {
    Window("DownloadVideo", id: "main") {
      MainView(model: model)
        .onAppear { delegate.workspace = model }
        .environmentObject(updates)
        .modifier(UpdatePrompt(updates: updates))
        .environment(\.locale, Locale(identifier: "fr"))
        .tint(Studio.primary)
    }
    .defaultSize(width: 930, height: 625)
    .windowResizability(.contentMinSize)
    .commands {
      CommandGroup(replacing: .appSettings) {
        Button("Réglages…") {
          NotificationCenter.default.post(name: .showDownloadSettings, object: nil)
        }
        .keyboardShortcut(",", modifiers: .command)
      }
      CommandGroup(after: .appInfo) {
        Button("Rechercher les mises à jour…") { Task { await updates.check(manual: true) } }
      }
      SidebarCommands()
      CommandGroup(after: .sidebar) {
        Button("Afficher ou masquer la barre latérale") {
          NSApp.sendAction(#selector(NSSplitViewController.toggleSidebar(_:)), to: nil, from: nil)
        }.keyboardShortcut("b", modifiers: .command)
      }
    }
  }
}
extension Notification.Name { static let showDownloadSettings = Self("DownloadVideo.settings") }

struct MainView: View {
  @ObservedObject var model: Workspace
  @EnvironmentObject var updates: AppUpdates
  @AppStorage("automaticEngineChecks") private var automaticEngineChecks = false
  @ViewState private var page = Page.download
  @ViewState private var sheet: Sheet?
  @Environment(\.colorScheme) var appearance
  private static let mark = Bundle.main.url(forResource: "DownloadVideoMark", withExtension: "png")
    .flatMap(NSImage.init(contentsOf:))
  var body: some View {
    NavigationSplitView {
      VStack(alignment: .leading, spacing: 5) {
        HStack(spacing: 8) {
          if let image = Self.mark {
            Image(nsImage: image).resizable().interpolation(.high)
              .frame(width: 26, height: 26).accessibilityHidden(true)
          }
          Text("DownloadVideo")
            .font(Studio.font(18, .semibold))
            .lineLimit(1)
            .fixedSize(horizontal: true, vertical: false)
        }.padding(.bottom, 10)
        Divider()
        ForEach(Page.allCases, id: \.self) { item in
          Button {
            page = item
          } label: {
            HStack(spacing: 9) {
              Image(systemName: item.symbol).frame(width: 17).foregroundStyle(
                page == item ? Studio.link : Color.secondary)
              Text(item.rawValue).font(Studio.font(14, page == item ? .semibold : .regular))
                .lineLimit(1)
              Spacer()
            }.padding(.horizontal, 9).frame(height: 30).contentShape(Rectangle())
          }.buttonStyle(.plain)
            .background(
              page == item
                ? Studio.primary.opacity(appearance == .dark ? 0.65 : 0.13) : Color.clear,
              in: RoundedRectangle(cornerRadius: 6)
            )
            .accessibilityAddTraits(page == item ? .isSelected : [])
        }
        Spacer()
      }.padding(12).frame(maxHeight: .infinity, alignment: .topLeading)
        .navigationSplitViewColumnWidth(min: 186, ideal: 186)
    } detail: {
      Group {
        if model.ready {
          switch page {
          case .download: DownloadView(model: model, show: { sheet = $0 })
          case .history: HistoryView(model: model, show: { sheet = $0 })
          case .settings: PreferencesView(model: model, show: { sheet = $0 })
          }
        } else {
          VStack(spacing: 16) {
            if model.notice == nil {
              ProgressView()
            } else {
              Button("Relire le profil") { Task { await model.load() } }
            }
          }
        }
      }.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
    .frame(minWidth: 730, minHeight: 470)
    .navigationTitle("DownloadVideo")
    .task { await model.load() }
    .task { await updates.check() }
    .onReceive(Timer.publish(every: 6 * 3600, on: .main, in: .common).autoconnect()) { _ in
      Task { await updates.check() }
      if automaticEngineChecks { Task { await model.checkEngines(manual: false) } }
    }
    .task(id: automaticEngineChecks) {
      if automaticEngineChecks { await model.checkEngines(manual: false) }
    }
    .onChange(of: page) { _, _ in Task { await model.refreshAvailability() } }
    .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification))
    { _ in
      Task { await model.refreshAvailability() }
      Task { await updates.check() }
      if automaticEngineChecks { Task { await model.checkEngines(manual: false) } }
    }
    .onReceive(NotificationCenter.default.publisher(for: .showDownloadSettings)) { _ in
      page = .settings
    }
    .sheet(item: $sheet) { item in SheetContent(item: item, model: model).tint(Studio.primary) }
    .alert(
      "DownloadVideo",
      isPresented: Binding(get: { model.notice != nil }, set: { if !$0 { model.notice = nil } })
    ) {
      Button("Fermer") { model.notice = nil }
    } message: {
      Text(model.notice ?? "")
    }
  }
}
