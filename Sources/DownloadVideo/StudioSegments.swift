import SwiftUI

struct SegmentOption: Identifiable {
  let id: String
  let title: String
  let icon: String?

  init(_ id: String, _ title: String, icon: String? = nil) {
    self.id = id
    self.title = title
    self.icon = icon
  }
}

/// Same geometry and selection behavior as the timer and native settings in Tracker.
struct StudioSegments: View {
  let title: String
  @Binding var selection: String
  let options: [SegmentOption]
  @Environment(\.colorScheme) private var scheme
  @FocusState private var focused: String?

  private var rail: Color {
    scheme == .dark ? Color(white: 0.13) : Color(red: 238/255, green: 238/255, blue: 239/255)
  }
  private var paper: Color { scheme == .dark ? Color(white: 0.09) : .white }
  private var ink: Color { scheme == .dark ? .primary : Color(red: 25/255, green: 35/255, blue: 58/255) }
  private var muted: Color { scheme == .dark ? .secondary : Color(red: 89/255, green: 102/255, blue: 123/255) }

  private func move(by distance: Int) -> KeyPress.Result {
    guard let index = options.firstIndex(where: { $0.id == selection }) else { return .ignored }
    let next = options[(index + distance + options.count) % options.count].id
    selection = next
    focused = next
    return .handled
  }

  var body: some View {
    HStack(spacing: 2) {
      ForEach(options) { option in
        let selected = selection == option.id
        Button {
          selection = option.id
          focused = option.id
        } label: {
          HStack(spacing: 6) {
            if let icon = option.icon {
              Image(systemName: icon).font(.system(size: 13, weight: .medium))
                .frame(width: 15, height: 15)
                .foregroundStyle(selected ? Studio.link : muted).accessibilityHidden(true)
            }
            Text(option.title).lineLimit(1)
              .font(Studio.font(13, .medium))
              .foregroundStyle(selected ? ink : muted)
          }.padding(.horizontal, 10).frame(height: 30)
            .background {
              if selected {
                RoundedRectangle(cornerRadius: 6).fill(paper)
                  .shadow(color: .black.opacity(0.15), radius: 1, y: 1)
              }
            }
            .overlay {
              if focused == option.id {
                RoundedRectangle(cornerRadius: 6).strokeBorder(.primary.opacity(0.32))
              }
            }
            .contentShape(Rectangle())
        }.buttonStyle(.plain).focusable()
          .focused($focused, equals: option.id)
          .onKeyPress(.leftArrow) { move(by: -1) }
          .onKeyPress(.rightArrow) { move(by: 1) }
          .accessibilityAddTraits(selected ? .isSelected : [])
      }
    }.padding(3).background(rail, in: RoundedRectangle(cornerRadius: 8))
      .accessibilityElement(children: .contain).accessibilityLabel(title)
  }
}
