import AppKit
import SwiftUI
import KhulumaCore

private enum AppThemeKey: EnvironmentKey {
  static let defaultValue = AppTheme.default
}

extension EnvironmentValues {
  var appTheme: AppTheme {
    get { self[AppThemeKey.self] }
    set { self[AppThemeKey.self] = newValue }
  }

  fileprivate var palette: Palette {
    appTheme.fixedPalette ?? (colorScheme == .dark ? .dark : .light)
  }
}

extension AppTheme {
  fileprivate var fixedPalette: Palette? {
    switch self {
    case .default: nil
    case .dracula: .dracula
    case .catppuccinMocha: .mocha
    case .ivory: .ivory
    }
  }

  var windowCanvas: NSColor {
    fixedPalette?.canvas ?? NSColor(name: NSColor.Name("Khuluma.canvas")) { appearance in
      appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? Palette.dark.canvas : Palette.light.canvas
    }
  }
}

/// Every colour Khuluma draws, for one appearance.
struct Palette {
  var canvas: NSColor
  var track: NSColor
  var rule: NSColor
  /// Grouped card headers and disclosed child rows (Settings).
  var well: NSColor
  /// A raised control: the dropdown pill.
  var control: NSColor
  /// The hairline around a control, crisper than a rule.
  var controlBorder: NSColor
  /// The floating save toast: opaque, so scrolled cards never bleed through.
  var toast: NSColor
  /// The ember ramp, faint to hot.
  var amber, orange, flame, red: NSColor
  var accentText: NSColor
  /// Text on the selection fill: 4.5:1 against the composited pill.
  var selectedText: NSColor
  var selection: NSColor
  var barBase, barTop: NSColor
  /// Bars not hovered or today.
  var barOpacity: Double

  /// White canvas; the ramp is re-tuned (OKLCH L 0.775 → 0.56) so every step
  /// keeps contrast, and accent text reaches 4.5:1.
  static let light = Palette(
    canvas: hex(0xFFFFFF), track: hex(0xEFEDEB), rule: hex(0xE5E2E0),
    well: hex(0xF7F6F4), control: hex(0xFFFFFF), controlBorder: ink(0.16), toast: hex(0xFFFFFF),
    amber: hex(0xF0A432), orange: hex(0xEC7F1F), flame: hex(0xE3581E), red: hex(0xCC3622),
    accentText: hex(0xB8401A), selectedText: hex(0xA8370F), selection: hex(0xE3581E, alpha: 0.14),
    barBase: hex(0xEC7F1F), barTop: hex(0xCC3622), barOpacity: 0.9)

  static let dark = Palette(
    canvas: .windowBackgroundColor, track: ink(0.07), rule: ink(0.1),
    well: ink(0.045), control: ink(0.13), controlBorder: ink(0.10), toast: hex(0x3A3A3A),
    amber: hex(0xF6B44B), orange: hex(0xF28C38), flame: hex(0xEA5F2A), red: hex(0xD93A26),
    // #F59656: 4.5:1 on the dark canvas, its wells and error surfaces.
    accentText: hex(0xF59656), selectedText: hex(0xFFB48E), selection: hex(0xEA5F2A, alpha: 0.22),
    barBase: hex(0xF28C38), barTop: hex(0xD93A26), barOpacity: 0.9)

  static let dracula = Palette(
    canvas: hex(0x282A36), track: hex(0x44475A), rule: hex(0x474B60),
    well: hex(0x313441), control: hex(0x44475A), controlBorder: hex(0x6272A4), toast: hex(0x383A4C),
    amber: hex(0x66518D), orange: hex(0x976BD2), flame: hex(0xBD93F9), red: hex(0xFF79C6),
    accentText: hex(0xD3B6FF), selectedText: hex(0xF8F8F2), selection: hex(0xBD93F9, alpha: 0.22),
    barBase: hex(0xBD93F9), barTop: hex(0xFF79C6), barOpacity: 0.8)

  static let mocha = Palette(
    canvas: hex(0x1E1E2E), track: hex(0x313244), rule: hex(0x45475A),
    well: hex(0x272739), control: hex(0x313244), controlBorder: hex(0x585B70), toast: hex(0x313244),
    amber: hex(0x415278), orange: hex(0x6188C7), flame: hex(0x89B4FA), red: hex(0xCBA6F7),
    accentText: hex(0x89DCEB), selectedText: hex(0xCDD6F4), selection: hex(0x89B4FA, alpha: 0.18),
    barBase: hex(0x89B4FA), barTop: hex(0xCBA6F7), barOpacity: 0.8)

  static let ivory = Palette(
    canvas: hex(0xFFFAEE), track: hex(0xEFE7D6), rule: hex(0xE0D5BF),
    well: hex(0xF8F1E2), control: hex(0xFFFDF6), controlBorder: hex(0xD2C4AA), toast: hex(0xFFFDF6),
    amber: hex(0xD6AB58), orange: hex(0xC87E33), flame: hex(0xAB5627), red: hex(0x803A21),
    accentText: hex(0x8B411F), selectedText: hex(0x753317), selection: hex(0xAB5627, alpha: 0.14),
    barBase: hex(0xC87E33), barTop: hex(0x803A21), barOpacity: 0.9)
}

/// Resolve per view, so even a dark-to-dark change invalidates existing
/// shapes without replacing views or losing their state.
struct ThemeColor: ShapeStyle {
  private let value: @Sendable (Palette) -> Color

  init(_ color: @escaping @Sendable (Palette) -> NSColor) {
    value = { Color(nsColor: color($0)) }
  }

  private init(value: @escaping @Sendable (Palette) -> Color) { self.value = value }

  static let primary = ThemeColor(value: { _ in .primary })
  static let secondary = ThemeColor(value: { _ in .secondary })
  static let clear = ThemeColor(value: { _ in .clear })

  func opacity(_ amount: Double) -> Self {
    ThemeColor(value: { palette in value(palette).opacity(amount) })
  }

  func resolve(in environment: EnvironmentValues) -> Color { value(environment.palette) }
}

struct ThemeGradient: ShapeStyle {
  let vertical: Bool

  func resolve(in environment: EnvironmentValues) -> LinearGradient {
    let palette = environment.palette
    let stops = vertical ? [palette.barBase, palette.barTop] : [palette.amber, palette.flame, palette.red]
    return LinearGradient(colors: stops.map { Color(nsColor: $0) },
                          startPoint: vertical ? .bottom : .leading, endPoint: vertical ? .top : .trailing)
  }
}

private func hex(_ value: UInt32, alpha: CGFloat = 1) -> NSColor {
  NSColor(srgbRed: CGFloat((value >> 16) & 0xFF) / 255, green: CGFloat((value >> 8) & 0xFF) / 255,
          blue: CGFloat(value & 0xFF) / 255, alpha: alpha)
}

/// The label colour at an opacity, as `Color.primary.opacity` draws it.
private func ink(_ opacity: CGFloat) -> NSColor {
  NSColor(name: nil) { appearance in
    var color = NSColor.labelColor
    appearance.performAsCurrentDrawingAppearance {
      color = NSColor.labelColor.usingColorSpace(.sRGB) ?? .labelColor
    }
    return color.withAlphaComponent(color.alphaComponent * opacity)
  }
}

/// Window and page backgrounds.
enum Surface {
  static let canvas = ThemeColor { $0.canvas }
  /// A card's header band, and the tint behind a disclosed child row.
  static let well = ThemeColor { $0.well }
  /// A raised pill: the Settings dropdown.
  static let control = ThemeColor { $0.control }
  /// The hairline around a control.
  static let controlBorder = ThemeColor { $0.controlBorder }
  /// The opaque floating toast. In dark it is a solid #3A3A3A: a translucent
  /// pill let the page's cards and text show through while it scrolled.
  static let toast = ThemeColor { $0.toast }
}

/// One ink, in steps of opacity.
enum Ink {
  static let color = ThemeColor.primary
  /// Empty days, tracks and quiet fills.
  static let track = ThemeColor { $0.track }
  /// Hairlines between sections and rows.
  static let rule = ThemeColor { $0.rule }

  /// A small caps label: under a figure, or heading a group of rows.
  static func label(_ text: String) -> some View {
    Text(text.uppercased())
      .font(.system(size: 10, weight: .medium))
      .tracking(0.8)
      .foregroundStyle(.secondary)
      .lineLimit(1)
      .minimumScaleFactor(0.8)
  }
}

/// Activity and selection colours. Default uses the original ember ramp.
enum Ember {
  static let amber = ThemeColor { $0.amber }
  static let orange = ThemeColor { $0.orange }
  static let flame = ThemeColor { $0.flame }
  static let red = ThemeColor { $0.red }

  /// Heatmap levels 1–4, faint to hot.
  static let levels = [amber, orange, flame, red]
  /// The single accent: selection, focus marks, the active control.
  static let accent = flame
  /// Text in the accent colour.
  static let accentText = ThemeColor { $0.accentText }
  /// Text on `selection`.
  static let selectedText = ThemeColor { $0.selectedText }
  /// The selected row or segment's fill.
  static let selection = ThemeColor { $0.selection }

  static let horizontal = ThemeGradient(vertical: false)
  static let vertical = ThemeGradient(vertical: true)
}

/// A bar's opacity: full when highlighted, else the palette's resting value.
struct BarOpacity: ViewModifier {
  let highlighted: Bool
  @Environment(\.palette) private var palette

  func body(content: Content) -> some View {
    content.opacity(highlighted ? 1 : palette.barOpacity)
  }
}

/// Heatmap cell colours.
enum HeatColor {
  static let empty = Ink.track

  static func fill(_ level: Int) -> ThemeColor {
    Ember.levels[min(max(level, 1), Ember.levels.count) - 1]
  }
}

/// Khuluma's own mark: a symbol inside an ink ring, like the eyes in the
/// app icon. Monochrome, so it follows light and dark mode.
struct RingMark: View {
  let symbol: String
  var size: CGFloat = 24
  var tint: ThemeColor = Ink.color.opacity(0.85)

  var body: some View {
    Circle()
      .strokeBorder(tint, lineWidth: 1.6)
      .frame(width: size, height: size)
      .overlay {
        Image(systemName: symbol)
          .font(.system(size: size * 0.42, weight: .semibold))
          .foregroundStyle(tint)
      }
      .accessibilityHidden(true)
  }
}

/// A faint full-width hairline.
struct Rule: View {
  var body: some View {
    Rectangle().fill(Ink.rule).frame(height: 1)
  }
}

/// Hover state without @State: the Command Line Tools have no SwiftUI macro plugin.
final class HoverState: ObservableObject {
  @Published var active = false
}

/// A small switch drawn in SwiftUI. AppKit draws its switch as inactive (grey)
/// in a menu window, which isn't key, so `.tint` has no effect there.
struct KhulumaSwitchStyle: ToggleStyle {
  func makeBody(configuration: Configuration) -> some View {
    SwitchBody(configuration: configuration)
  }

  private struct SwitchBody: View {
    let configuration: ToggleStyleConfiguration
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @StateObject private var hover = HoverState()

    var body: some View {
      Button { configuration.isOn.toggle() } label: {
        HStack(spacing: 6) {
          configuration.label
          ZStack(alignment: configuration.isOn ? .trailing : .leading) {
            Capsule()
              .fill(configuration.isOn ? Ember.accent : Ink.track)
              .overlay(Capsule().fill(Ink.color.opacity(hover.active && isEnabled ? 0.06 : 0)))
              .overlay(Capsule().strokeBorder(Ink.color.opacity(configuration.isOn ? 0 : 0.12), lineWidth: 0.5))
            Circle()
              .fill(.white)
              .shadow(color: .black.opacity(0.25), radius: 1, y: 0.5)
              .padding(1.5)
          }
          .frame(width: 26, height: 15)
          .animation(reduceMotion ? nil : .easeOut(duration: 0.15), value: configuration.isOn)
        }
        .contentShape(Rectangle())
      }
      .buttonStyle(.plain)
      .onHover { hover.active = $0 }
      .opacity(isEnabled ? 1 : 0.45)
      .accessibilityElement(children: .combine)
      .accessibilityAddTraits(.isToggle)
      .accessibilityValue(configuration.isOn ? "On" : "Off")
    }
  }
}

/// A segmented control in Khuluma's look: capsule segments on an ink track,
/// the selected one tinted ember like the Settings sidebar's selected row.
struct KhulumaSegments<Option: Hashable>: View {
  enum Size {
    case small, regular
    var font: Font { self == .small ? .callout : .system(size: 13) }
    var height: CGFloat { self == .small ? 22 : 26 }
  }

  let label: String
  let options: [(value: Option, title: String)]
  @Binding var selection: Option
  var size: Size = .regular
  /// Settings' cards: each label is measured on its own and the whole control
  /// is scaled down to `maxWidth`, so three or four options still fit the
  /// 560-point window's control column without pushing the row.
  var compact = false
  /// The most this control may draw. Nil keeps the intrinsic width.
  var maxWidth: CGFloat?
  var preview: ((Option?) -> Void)? = nil

  @Namespace private var pill
  @FocusState private var focused: Bool
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @Environment(\.isEnabled) private var isEnabled

  private func titleWidth(_ title: String) -> CGFloat {
    let font = NSFont.systemFont(ofSize: size == .small ? NSFont.preferredFont(forTextStyle: .callout).pointSize : 13,
                                 weight: .semibold)
    return ((title as NSString).size(withAttributes: [.font: font]).width).rounded(.up)
  }

  /// Equal widths by default (the sliding pill reads better). Compact measures
  /// each label, then shrinks every segment together until the control fits.
  private var segmentWidths: [CGFloat] {
    let padding: CGFloat = compact ? 18 : 24
    let measured = options.map { titleWidth($0.title) + padding }
    var widths = compact ? measured : Array(repeating: measured.max() ?? 0, count: measured.count)
    if let maxWidth {
      let room = maxWidth - 4  // the track's own 2 pt either side
      let total = widths.reduce(0, +)
      if total > room, total > 0 {
        widths = widths.map { max(22, ($0 * room / total).rounded(.down)) }
      }
    }
    return widths
  }

  var body: some View {
    let widths = segmentWidths
    return HStack(spacing: 0) {
      ForEach(Array(options.enumerated()), id: \.element.value) { index, option in
        Segment(title: option.title, selected: option.value == selection, size: size,
                width: widths[min(index, widths.count - 1)], enabled: isEnabled, pill: pill) {
          select(option.value)
        }
        .onHover { inside in preview?(inside ? option.value : nil) }
      }
    }
    .padding(2)
    .frame(height: size.height)
    .background(Capsule().fill(Ink.track))
    .overlay(Capsule().strokeBorder(Ink.rule, lineWidth: 0.5))
    .overlay(Capsule().strokeBorder(Ember.accent, lineWidth: focused ? 2 : 0))
    .fixedSize()
    .opacity(isEnabled ? 1 : 0.45)
    // One keyboard stop for the whole control; arrows move the selection.
    .focusable(interactions: .activate)
    .focusEffectDisabled()
    .focused($focused)
    .onMoveCommand { direction in
      switch direction {
      case .left: step(-1)
      case .right: step(1)
      default: break
      }
    }
    .accessibilityElement(children: .contain)
    .accessibilityLabel(label)
  }

  private func step(_ offset: Int) {
    guard let index = options.firstIndex(where: { $0.value == selection }) else { return }
    let next = index + offset
    if options.indices.contains(next) { select(options[next].value) }
  }

  private func select(_ value: Option) {
    guard isEnabled else { return }
    withAnimation(reduceMotion ? nil : .easeOut(duration: 0.18)) { selection = value }
  }

  private struct Segment: View {
    let title: String
    let selected: Bool
    let size: Size
    let width: CGFloat
    let enabled: Bool
    let pill: Namespace.ID
    let action: () -> Void
    @StateObject private var hover = HoverState()

    var body: some View {
      Button(action: action) {
        Text(title)
          .font(size.font)
          .fontWeight(selected ? .semibold : .regular)
          .foregroundStyle(selected ? Ember.selectedText : hover.active && enabled ? ThemeColor.primary : ThemeColor.secondary)
          .lineLimit(1)
          .minimumScaleFactor(0.7)
          .frame(width: width)
          .frame(maxHeight: .infinity)
          .contentShape(Capsule())
      }
      .buttonStyle(SegmentButtonStyle(selected: selected, hovering: hover.active && enabled, pill: pill))
      .focusable(false)
      .onHover { hover.active = $0 }
      .accessibilityLabel(title)
      .accessibilityAddTraits(selected ? .isSelected : [])
    }
  }

  private struct SegmentButtonStyle: ButtonStyle {
    let selected: Bool
    let hovering: Bool
    let pill: Namespace.ID

    func makeBody(configuration: Configuration) -> some View {
      configuration.label
        .background {
          if selected {
            Capsule().fill(Ember.selection).matchedGeometryEffect(id: "pill", in: pill)
          } else if configuration.isPressed || hovering {
            Capsule().fill(Ink.color.opacity(configuration.isPressed ? 0.10 : 0.06))
          }
        }
    }
  }
}

/// One entry in a `KhulumaDropdown`: a choice carrying a tag, a plain action
/// such as Choose File…, or a hairline between groups.
struct DropdownItem: Equatable {
  enum Kind: Equatable { case choice, action, separator }

  let title: String
  /// The choice's value, or the action's own tag.
  var tag = ""
  var kind = Kind.choice
  var isEnabled = true

  static func choice(_ title: String, _ tag: String, enabled: Bool = true) -> DropdownItem {
    DropdownItem(title: title, tag: tag, kind: .choice, isEnabled: enabled)
  }

  static func action(_ title: String, tag: String) -> DropdownItem {
    DropdownItem(title: title, tag: tag, kind: .action)
  }

  static let separator = DropdownItem(title: "", kind: .separator)
}

/// Khuluma's own dropdown: a crisp 22-point pill in the control surface that
/// opens a native menu. The system pop-up bezel and its second chevron are
/// never drawn, so a picker matches the rest of Settings (see
/// `design/settings/r1-visible-choices.html`, `.pop`).
struct KhulumaDropdown: View {
  let title: String
  let items: [DropdownItem]
  /// The current tag: its menu entry carries a checkmark.
  var selected: String?
  /// Fills the row, for a wide picker such as Microphone.
  var expands = false
  /// Caps the pill: a long file or device name ends in an ellipsis instead
  /// of widening the row.
  var maxWidth: CGFloat?
  var accessibilityLabel: String?
  let onSelect: (String) -> Void
  var onAction: (String) -> Void = { _ in }

  // Not @State: the Command Line Tools have no SwiftUI macro plugin.
  @StateObject private var hover = HoverState()
  @StateObject private var presenter = DropdownPresenter()
  @Environment(\.isEnabled) private var isEnabled
  @Environment(\.colorScheme) private var scheme

  /// Padding, the gap and the chevron, which sit beside the title.
  private static let chrome: CGFloat = 30

  init(_ title: String, items: [DropdownItem], selected: String? = nil, expands: Bool = false,
       maxWidth: CGFloat? = nil, accessibilityLabel: String? = nil,
       onSelect: @escaping (String) -> Void, onAction: @escaping (String) -> Void = { _ in }) {
    self.title = title
    self.items = items
    self.selected = selected
    self.expands = expands
    self.maxWidth = maxWidth
    self.accessibilityLabel = accessibilityLabel
    self.onSelect = onSelect
    self.onAction = onAction
  }

  /// The title's own width, capped so the pill never outgrows its row.
  private var titleWidth: CGFloat {
    let measured = (title as NSString).size(withAttributes: [.font: NSFont.systemFont(ofSize: 13)]).width
    let rounded = measured.rounded(.up) + 1
    guard let maxWidth else { return rounded }
    return min(rounded, max(40, maxWidth - Self.chrome))
  }

  var body: some View {
    Button { present() } label: { pill }
      .buttonStyle(.plain)
      .fixedSize(horizontal: !expands, vertical: false)
      .opacity(isEnabled ? 1 : 0.45)
      // The tinted bar of an open menu is AppKit's; the pill is ours.
      .background(MenuAnchor(presenter: presenter))
      .accessibilityLabel(accessibilityLabel ?? title)
      .accessibilityAddTraits(.isButton)
      .accessibilityValue(title)
  }

  private func present() {
    // The menu tracks modally: drop the hover tint so it can't stick.
    hover.active = false
    presenter.menu.onSelect = onSelect
    presenter.menu.onAction = onAction
    presenter.menu.rebuild(items, selected: selected)
    presenter.present()
  }

  private var pill: some View {
    let shape = RoundedRectangle(cornerRadius: 6, style: .continuous)
    return HStack(spacing: 5) {
      titleText
      if expands { Spacer(minLength: 0) }
      Image(systemName: "chevron.up.chevron.down")
        .font(.system(size: 9, weight: .semibold))
        .foregroundStyle(.secondary)
        .accessibilityHidden(true)
    }
    .padding(.leading, 9)
    .padding(.trailing, 7)
    .frame(height: 22)
    .frame(maxWidth: expands ? .infinity : nil, alignment: .leading)
    .background(shape.fill(Surface.control))
    .background(shape.fill(Ink.color.opacity(hover.active && isEnabled ? 0.05 : 0)))
    .overlay(shape.strokeBorder(Surface.controlBorder, lineWidth: 0.75))
    .shadow(color: .black.opacity(scheme == .dark ? 0.35 : 0.10), radius: 1, y: 0.5)
    .contentShape(shape)
    .onHover { hover.active = $0 }
  }

  @ViewBuilder private var titleText: some View {
    if expands {
      Text(title)
        .font(.system(size: 13))
        .lineLimit(1)
        .truncationMode(.tail)
    } else {
      Text(title)
        .font(.system(size: 13))
        .lineLimit(1)
        .truncationMode(.tail)
        .frame(width: titleWidth, alignment: .leading)
    }
  }
}

/// Owns the pill's menu and the view it pops from.
private final class DropdownPresenter: ObservableObject {
  weak var anchor: MenuAnchor.AnchorView?
  let menu = DropdownMenu()

  func present() { anchor?.pop(menu.menu) }
}

/// Pops the pill's menu from an invisible, pill-sized anchor whose bottom-left
/// corner is the pill's, so the menu's top-left sits just below the pill. `NSMenu` is the only AppKit part of a
/// dropdown; the button, its chrome and its chevron are all Khuluma's.
private struct MenuAnchor: NSViewRepresentable {
  let presenter: DropdownPresenter

  func makeNSView(context: Context) -> AnchorView {
    let view = AnchorView()
    presenter.anchor = view
    return view
  }

  func updateNSView(_ nsView: AnchorView, context: Context) {
    presenter.anchor = nsView
  }

  final class AnchorView: NSView {
    /// Never takes the click: the pill's own button opens the menu.
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    func pop(_ menu: NSMenu) {
      guard window != nil else { return }
      menu.minimumWidth = max(bounds.width, 90)
      menu.popUp(positioning: nil, at: NSPoint(x: 0, y: 0), in: self)
    }
  }
}

/// The menu behind a pill: choices carry a checkmark, actions report their
/// own tag, hairlines are separators and a disabled entry stays visible.
private final class DropdownMenu: NSObject {
  let menu = NSMenu()
  var onSelect: (String) -> Void = { _ in }
  var onAction: (String) -> Void = { _ in }

  func rebuild(_ items: [DropdownItem], selected: String?) {
    menu.removeAllItems()
    menu.autoenablesItems = false
    for item in items {
      guard item.kind != .separator else {
        menu.addItem(.separator())
        continue
      }
      let entry = DropdownMenuEntry(title: item.title, action: #selector(fire(_:)), keyEquivalent: "")
      entry.target = self
      entry.kind = item.kind
      entry.value = item.tag
      entry.isEnabled = item.isEnabled
      entry.state = item.kind == .choice && item.tag == selected ? .on : .off
      menu.addItem(entry)
    }
  }

  @objc private func fire(_ sender: NSMenuItem) {
    guard let entry = sender as? DropdownMenuEntry else { return }
    switch entry.kind {
    case .action: onAction(entry.value)
    case .choice: onSelect(entry.value)
    case .separator: break
    }
  }
}

private final class DropdownMenuEntry: NSMenuItem {
  var kind = DropdownItem.Kind.choice
  var value = ""
}

/// A small icon button: ember glyph, and on hover a pale ember rounded fill,
/// like the Settings sidebar's selected row. Its padding keeps neighbours'
/// fills apart.
struct KhulumaIconButtonStyle: ButtonStyle {
  func makeBody(configuration: Configuration) -> some View {
    IconBody(configuration: configuration)
  }

  private struct IconBody: View {
    let configuration: ButtonStyleConfiguration
    @Environment(\.isEnabled) private var isEnabled
    @StateObject private var hover = HoverState()

    var body: some View {
      configuration.label
        .font(.system(size: 12, weight: .medium))
        .foregroundStyle(hover.active && isEnabled ? Ember.selectedText : Ember.accent)
        .frame(width: 22, height: 20)
        .background {
          RoundedRectangle(cornerRadius: 5, style: .continuous)
            .fill(Ember.selection.opacity(configuration.isPressed ? 1 : hover.active && isEnabled ? 0.8 : 0))
        }
        .contentShape(RoundedRectangle(cornerRadius: 5, style: .continuous))
        .onHover { hover.active = $0 }
        .opacity(isEnabled ? 1 : 0.45)
    }
  }
}

/// The search field everywhere in Khuluma: a rounded rectangle with a thin
/// ember outline, stronger when focused, no shadow. `focusRequest` focuses it
/// each time it changes (Command-F).
struct KhulumaSearchField: View {
  let prompt: String
  @Binding var text: String
  var accessibilityLabel: String
  var focusRequest: Int = 0

  @FocusState private var focused: Bool
  @Environment(\.isEnabled) private var isEnabled
  @StateObject private var hover = HoverState()

  var body: some View {
    let shape = RoundedRectangle(cornerRadius: 7, style: .continuous)
    HStack(spacing: 5) {
      Image(systemName: "magnifyingglass")
        .font(.system(size: 11, weight: .medium))
        .foregroundStyle(focused ? Ember.accent : ThemeColor.secondary)
        .accessibilityHidden(true)
      TextField(accessibilityLabel, text: $text,
                prompt: Text(prompt).foregroundStyle(.secondary))
        .textFieldStyle(.plain)
        .font(.system(size: 13))
        .focused($focused)
        .labelsHidden()
        .accessibilityLabel(accessibilityLabel)
      if !text.isEmpty {
        Button { text = "" } label: {
          Image(systemName: "xmark.circle.fill").font(.system(size: 11))
        }
        .buttonStyle(.plain)
        .foregroundStyle(.secondary)
        .help("Clear")
        .accessibilityLabel("Clear search")
      }
    }
    .padding(.horizontal, 8)
    .frame(height: 24)
    .background(shape.fill(Surface.canvas))
    .overlay(shape.strokeBorder(Ember.accent.opacity(focused ? 0.9 : hover.active ? 0.5 : 0.3),
                                lineWidth: focused ? 1.5 : 1))
    .contentShape(shape)
    .onTapGesture { focused = true }
    .onHover { hover.active = $0 }
    .opacity(isEnabled ? 1 : 0.5)
    .onChange(of: focusRequest) { _, _ in focused = true }
    .onExitCommand { if focused { text.isEmpty ? (focused = false) : (text = "") } }
  }
}
