import AppKit
import KhulumaCore
import SwiftUI
import UniformTypeIdentifiers

/// The Settings tab's pages, in sidebar order.
enum SettingsPage: String, CaseIterable, Identifiable {
  case recording, transcription, text, delivery, snippets, indicator, theme, sounds, general, experimental, diagnostics
  var id: String { rawValue }

  var groupHeading: String? {
    switch self {
    case .recording: "Dictation"
    case .indicator: "Appearance & Sound"
    case .general: "System"
    default: nil
    }
  }

  var title: String {
    switch self {
    case .general: "General"
    case .recording: "Recording"
    case .sounds: "Sounds"
    case .transcription: "Transcription"
    case .text: "Text"
    case .snippets: "Snippets"
    case .indicator: "Indicator"
    case .theme: "Theme"
    case .experimental: "Experimental"
    case .diagnostics: "Diagnostics"
    case .delivery: "Paste & send"
    }
  }

  var symbol: String {
    switch self {
    case .general: "gearshape"
    case .recording: "mic"
    case .sounds: "speaker.wave.2"
    case .transcription: "waveform"
    case .text: "text.alignleft"
    case .snippets: "text.quote"
    case .indicator: "capsule"
    case .theme: "circle.lefthalf.filled"
    case .experimental: "flask"
    case .diagnostics: "stethoscope"
    case .delivery: "paperplane"
    }
  }
}

/// Settings, "visible choices": titled cards, short choices laid out as
/// segments, the dictation model as radio cards, dependent rows disclosed and
/// a save toast. See `design/settings/r1-visible-choices.html`.
struct SettingsView: View {
  @ObservedObject var model: SettingsModel
  @StateObject var flamePreview = PreviewChoice<HUDStyle>()
  @FocusState private var sidebarFocused: Bool
  @FocusState private var searching: Bool
  private var hasQuery: Bool { !model.search.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

  /// The control column of a card row at the 560-point minimum window:
  /// 560 − 165 sidebar − 1 rule − 40 page insets − 2 card border − 28 row
  /// padding. Every segment and dropdown fits inside it.
  static let controlWidth: CGFloat = 324

  var body: some View {
    HStack(spacing: 0) {
      sidebar
      Rectangle().fill(Ink.rule).frame(width: 1)
      ScrollViewReader { proxy in
        VStack(spacing: 0) {
          HStack {
            Text(hasQuery ? "Results" : model.page.title)
              .font(.system(size: 20, weight: .semibold, design: .rounded))
              .accessibilityAddTraits(.isHeader)
            Spacer(minLength: 6)
            searchField(proxy)
          }
          .padding(.horizontal, 20)
          .padding(.top, 16)
          .padding(.bottom, 4)
          ScrollView {
            VStack(alignment: .leading, spacing: 0) {
              if hasQuery { results(proxy) } else { page }
            }
            .padding(.horizontal, 20)
            .padding(.bottom, 16)
            .frame(maxWidth: .infinity, alignment: .leading)
          }
          .id(hasQuery ? model.search : "page-" + model.page.rawValue)
        }
      }
      // A toast, not a footer: saves and errors float over the page and never
      // change its height.
      .overlay(alignment: .bottom) { toast }
    }
    .animation(.easeOut(duration: 0.2), value: showsToast)
    .toggleStyle(.switch)
    .controlSize(.small)
    .tint(Ember.accent)
    .background(Surface.canvas)
  }

  private func searchField(_ proxy: ScrollViewProxy) -> some View {
    HStack(spacing: 5) {
      Button {
        searching = true
      } label: {
        Image(systemName: "magnifyingglass")
      }
      .keyboardShortcut("f", modifiers: .command)
      .accessibilityLabel("Find a setting")
      .buttonStyle(.plain)
      TextField("Find a setting", text: $model.search)
        .textFieldStyle(.plain)
        .focused($searching)
        .onSubmit {
          if hasQuery, let item = SettingTopic.find(model.search).first { open(item, proxy) }
        }
        .onExitCommand { model.search = ""; searching = false }
      if !model.search.isEmpty {
        Button { model.search = ""; searching = true } label: {
          Image(systemName: "xmark.circle.fill")
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Clear search")
      }
    }
    .font(.system(size: 13))
    .padding(.horizontal, 8)
    .frame(width: 160, height: 27)
    .background(Surface.well, in: RoundedRectangle(cornerRadius: 7))
    .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(searching ? Ember.accent : Ink.rule,
                                                            lineWidth: searching ? 2 : 0.5))
  }

  private func open(_ item: SettingTopic, _ proxy: ScrollViewProxy) {
    guard let destination = SettingsPage.allCases.first(where: { $0.title == item.page }) else { return }
    select(destination)
    if let disclosure = item.disclosure { model.openDetails.insert(disclosure) }
    DispatchQueue.main.async {
      proxy.scrollTo(destination == .indicator && !model.showRecordingHUD ? "Layout" : item.card, anchor: .top)
      if let disclosure = item.disclosure { proxy.scrollTo(disclosure, anchor: .top) }
    }
  }

  private func resultLocation(_ item: SettingTopic) -> String {
    let path = [item.page, item.disclosure ?? item.card].joined(separator: " › ")
    if item.page == "Indicator" && item.key != "hud.enabled" && !model.showRecordingHUD {
      return path + " · Turn on the indicator first"
    }
    if item.key == "hud.transcribing_casing" && model.hud.transcribingStyle != .word { return path + " · Choose Word first" }
    if item.disclosure == "Advanced cleanup" && model.config?.cleanup.clean != "1" {
      return path + " · Choose a cleanup level first"
    }
    if item.title == "Language" && !showsLanguage { return path + " · Cohere or Scribe only" }
    if item.title == "Label sounds" && model.provider != "elevenlabs" { return path + " · Scribe only" }
    if ["Paste without sending", "Send delay"].contains(item.title), !model.usesAutoSend {
      return path + " · Requires Auto-send"
    }
    if item.title == "Keep audio for", model.config?.transcription.keepLogs != true { return path + " · Turn on logging first" }
    if item.card == "Events", model.config?.soundsEnabled == false { return path + " · Turn on Play sounds first" }
    if item.title == "Double-tap to lock", model.holdHotkey.isEmpty { return path + " · Set Hold to talk first" }
    if item.title == "Parakeet restarts", model.provider != "parakeet" { return path + " · Parakeet only" }
    if item.title == "Tagger model", !model.smartCleanup { return path + " · Turn on Smart cleanup first" }
    if item.title == "Flame", model.hud.style.family != .hearth { return path + " · Choose Hearth first" }
    if ["Transcribe while recording", "Faster local models"].contains(item.title), !model.isLocalProvider {
      return path + " · Local models only"
    }
    return path
  }

  @ViewBuilder private func results(_ proxy: ScrollViewProxy) -> some View {
    let matches = SettingTopic.find(model.search)
    if matches.isEmpty {
      Text("No settings found. Try a shorter search.")
        .foregroundStyle(.secondary).padding(.top, 18)
    } else {
      ForEach(matches) { item in
        Button { open(item, proxy) } label: {
          HStack {
            VStack(alignment: .leading, spacing: 3) {
              Text(item.title).font(.system(size: 14, weight: .medium))
              Text(resultLocation(item)).fixedSize(horizontal: false, vertical: true)
                .font(.system(size: 12)).foregroundStyle(.secondary)
            }
            Spacer()
            Image(systemName: "chevron.right").foregroundStyle(.secondary)
          }
          .padding(.vertical, 10)
          .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        Rule()
      }
    }
  }

  // MARK: Sidebar

  private var sidebar: some View {
    let collapsed = model.sidebarCollapsed
    let label = collapsed ? "Expand sidebar" : "Collapse sidebar"
    return VStack(spacing: 0) {
      GeometryReader { bounds in
        let compact = bounds.size.height < 452
        ScrollViewReader { reader in
          ScrollView {
            VStack(alignment: .leading, spacing: compact ? 0 : 2) {
              ForEach(SettingsPage.allCases) { page in
                if let heading = page.groupHeading {
                  if !collapsed {
                    Text(heading)
                      .font(.system(size: 11, weight: .semibold))
                      .foregroundStyle(.secondary)
                      .padding(.leading, 8)
                      .padding(.top, page == .recording ? 0 : compact ? 4 : 10)
                      .padding(.bottom, compact ? 1 : 3)
                      .accessibilityAddTraits(.isHeader)
                  } else if page != .recording {
                    Rule().padding(.vertical, 5)
                  }
                }
                SidebarRow(page: page, collapsed: collapsed, compact: compact, selected: !hasQuery && model.page == page,
                           focused: sidebarFocused && model.page == page) { select(page) }
                  .focusable(false)
                  .id(page)
              }
            }
          }
          .scrollIndicators(.automatic)
          .scrollIndicatorsFlash(onAppear: true)
          .onChange(of: model.page, initial: true) { _, page in reader.scrollTo(page) }
        }
      }
      // One Tab stop for the pages. The disclosure is independently reachable.
      .focusable()
      .focusEffectDisabled()
      .focused($sidebarFocused)
      .onMoveCommand { move($0) }
      .accessibilityElement(children: .contain)
      .accessibilityLabel("Settings pages")
      Rule()
      Button {
        model.setSidebarCollapsed(!collapsed)
      } label: {
        HStack(spacing: 9) {
          Image(systemName: "sidebar.left")
            .font(.system(size: 15, weight: .medium))
            .frame(width: 22)
          if !collapsed {
            Text(label).font(.system(size: 12))
          }
        }
        .padding(.horizontal, 8)
        .frame(maxWidth: .infinity, minHeight: 34, alignment: collapsed ? .center : .leading)
        .contentShape(Rectangle())
      }
      .buttonStyle(.plain)
      .foregroundStyle(.secondary)
      .accessibilityLabel(label)
      .help(label)
      .padding(.top, 4)
    }
    .padding(.horizontal, 10)
    .padding(.top, 14)
    .padding(.bottom, 8)
    .frame(width: collapsed ? 60 : 165)
    .background(Surface.well)
  }

  private func select(_ page: SettingsPage) {
    searching = false
    model.search = ""
    model.page = page
    sidebarFocused = true
  }

  /// Up/Down move selection and focus together.
  private func move(_ direction: MoveCommandDirection) {
    let pages = SettingsPage.allCases
    guard let index = pages.firstIndex(of: model.page) else { return }
    switch direction {
    case .up where index > 0: select(pages[index - 1])
    case .down where index < pages.count - 1: select(pages[index + 1])
    default: break
    }
  }

  @ViewBuilder private var page: some View {
    switch model.page {
    case .general: general
    case .recording: recording
    case .sounds: sounds
    case .transcription: transcription
    case .text: text
    case .snippets: SnippetsSettingsView(preview: model.preview)
    case .indicator: indicator
    case .theme: theme
    case .experimental: experimental
    case .diagnostics: diagnostics
    case .delivery: deliveryCard
    }
  }
}

// MARK: Building blocks

/// A sidebar page: ring mark and title, tinted ember when selected.
private struct SidebarRow: View {
  let page: SettingsPage
  let collapsed: Bool
  let compact: Bool
  let selected: Bool
  var focused = false
  let action: () -> Void
  // Not @State: the Command Line Tools have no SwiftUI macro plugin.
  @StateObject private var hover = Hover()

  var body: some View {
    Button(action: action) {
      HStack(spacing: 9) {
        RingMark(symbol: page.symbol, size: 22, tint: selected ? Ember.accent : Ink.color.opacity(0.7))
        if !collapsed {
          Text(page.title)
            .font(.system(size: 15, weight: selected ? .semibold : .medium))
            .foregroundStyle(selected ? Ember.selectedText : ThemeColor.primary)
            .lineLimit(1)
        }
      }
      .padding(.horizontal, 8)
      .frame(maxWidth: .infinity, minHeight: compact ? 27 : 32, maxHeight: compact ? 27 : 32, alignment: collapsed ? .center : .leading)
      .background(RoundedRectangle(cornerRadius: 7, style: .continuous)
        .fill(selected ? Ember.selection : hover.active ? Ink.track : .clear))
      .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous)
        .strokeBorder(Ember.accent, lineWidth: focused ? 2 : 0))
      .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .onHover { hover.active = $0 }
    .help(page.title)
    .accessibilityLabel(page.title)
    .accessibilityAddTraits(selected ? .isSelected : [])
  }

  private final class Hover: ObservableObject {
    @Published var active = false
  }
}
