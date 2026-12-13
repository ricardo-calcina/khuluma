import SwiftUI

enum ChartScale {
  /// Three or four round steps from zero to just above the peak.
  static func ticks(peak: Int) -> [Int] {
    guard peak > 0 else { return [0, 100] }
    let raw = Double(peak) / 3
    let magnitude = pow(10, floor(log10(raw)))
    let step = max(1, Int([1, 2, 2.5, 5, 10].map { $0 * magnitude }.first { $0 >= raw } ?? 10 * magnitude))
    let top = Int((Double(peak) / Double(step)).rounded(.up)) * step
    return Array(stride(from: 0, through: top, by: step))
  }

  static func short(_ value: Int) -> String {
    value >= 1000 ? (value % 1000 == 0 ? "\(value / 1000)k" : String(format: "%.1fk", Double(value) / 1000))
      : "\(value)"
  }
}

enum ChartMotion {
  static func animation(_ reduced: Bool) -> Animation? {
    reduced ? nil : .smooth(duration: 0.38)
  }
}

enum ChartSlotMetrics {
  static let header: CGFloat = 22
  static let footer: CGFloat = 15
  static let gap: CGFloat = 7
  static let chrome = header + footer + 2 * gap
}

/// A fixed summary and key surround the flexible plot. Expanded lists can
/// grow beyond the slot once the plot reaches its minimum height.
struct ChartSlot<Control: View, Plot: View, Footer: View>: View {
  let height: CGFloat
  let summary: String
  var inspecting = false
  @ViewBuilder let control: Control
  @ViewBuilder let plot: Plot
  @ViewBuilder let footer: Footer

  var body: some View {
    VStack(alignment: .leading, spacing: ChartSlotMetrics.gap) {
      HStack(spacing: 8) {
        Text(summary).font(.callout).monospacedDigit()
          .foregroundStyle(inspecting ? .primary : .secondary)
          .lineLimit(1).frame(maxWidth: .infinity, alignment: .leading)
        control
      }
      .frame(height: ChartSlotMetrics.header)
      plot.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
      HStack(spacing: 6) { footer }
        .font(.caption).foregroundStyle(.secondary).lineLimit(1)
        .frame(maxWidth: .infinity, alignment: .leading)
        .frame(height: ChartSlotMetrics.footer)
    }
    .frame(minHeight: height, idealHeight: height, alignment: .top)
    .fixedSize(horizontal: false, vertical: true)
  }
}

struct ChartGeometry {
  let width, height, column: CGFloat
  let baseline: Int
  let scale: CGFloat

  func amount(_ value: Int?) -> CGFloat {
    CGFloat((value ?? baseline) - baseline) * scale
  }
}

struct ChartPlot<Marks: View>: View {
  let ticks: [Int]
  let count: Int
  @ViewBuilder let marks: (ChartGeometry) -> Marks

  var body: some View {
    GeometryReader { proxy in
      let axis: CGFloat = 40
      let width = proxy.size.width - axis
      let height = proxy.size.height - 20
      let baseline = ticks.first ?? 0
      let plot = ChartGeometry(width: width, height: height, column: width / CGFloat(max(count, 1)),
                               baseline: baseline, scale: height / CGFloat(max(1, (ticks.last ?? 1) - baseline)))
      ZStack(alignment: .topLeading) {
        ForEach(ticks, id: \.self) { tick in
          HStack(spacing: 6) {
            Text(ChartScale.short(tick)).font(.caption2).monospacedDigit()
              .foregroundStyle(.secondary)
              .frame(width: axis - 6, alignment: .trailing)
            Rectangle().fill(tick == baseline ? Ink.rule : Ink.rule.opacity(0.6)).frame(height: 1)
          }
          .frame(height: 12)
          .offset(y: height - plot.amount(tick) - 6)
          .accessibilityHidden(true)
        }
        marks(plot)
          .frame(width: width, height: height)
          .padding(.leading, axis)
      }
    }
    .frame(minHeight: 68)
  }
}

extension View {
  func chartLabel(_ label: String?, alignment: Alignment = .bottom) -> some View {
    overlay(alignment: alignment) {
      if let label {
        Text(label).font(.caption2).monospacedDigit().foregroundStyle(.secondary)
          .fixedSize().offset(y: 17)
      }
    }
  }
}

struct ChartBar: View {
  @Environment(\.chartReveal) private var reveal
  let amount: CGFloat
  let current: Bool
  let highlighted: Bool

  var body: some View {
    GeometryReader { proxy in
      let column = proxy.size.width
      let gap = min(column / 3, max(3, column / 6))
      let width = min(28, column - gap)
      UnevenRoundedRectangle(topLeadingRadius: 4, topTrailingRadius: 4, style: .continuous)
        .fill(Ember.vertical)
        .modifier(BarOpacity(highlighted: highlighted || current))
        .frame(width: width, height: amount > 0 ? max(2, amount) * reveal : 0)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
    }
  }
}

struct ChartRow<Figures: View>: View {
  @Environment(\.chartReveal) private var reveal
  let name: String
  let fraction: CGFloat
  var trackHeight: CGFloat = 6
  @ViewBuilder let figures: Figures

  var body: some View {
    HStack(spacing: 10) {
      Text(name).frame(width: 148, alignment: .leading).help(name)
      GeometryReader { proxy in
        Capsule().fill(Ink.track)
          .overlay(alignment: .leading) {
            Capsule().fill(Ember.horizontal)
              .frame(width: fraction > 0 ? max(3, proxy.size.width * fraction) * reveal : 0)
          }
      }
      .frame(height: trackHeight)
      figures.monospacedDigit()
    }
    .font(.callout).lineLimit(1)
    .accessibilityElement(children: .ignore)
  }
}

/// Only the filled marks scale during a cross-fade. Axes and labels stay put.
private struct ChartRevealKey: EnvironmentKey {
  static let defaultValue: CGFloat = 1
}

private extension EnvironmentValues {
  var chartReveal: CGFloat {
    get { self[ChartRevealKey.self] }
    set { self[ChartRevealKey.self] = newValue }
  }
}

private struct ChartReveal: ViewModifier {
  let fraction: CGFloat
  var trackHeight: CGFloat = 6

  func body(content: Content) -> some View {
    content.environment(\.chartReveal, fraction).opacity(fraction)
  }
}

extension AnyTransition {
  static var chart: AnyTransition {
    .modifier(active: ChartReveal(fraction: 0), identity: ChartReveal(fraction: 1))
  }
}
