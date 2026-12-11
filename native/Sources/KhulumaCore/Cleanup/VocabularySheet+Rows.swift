import Foundation

/// The editor's view of a sheet: one section at a time.
extension VocabularySheet {
  public enum Section: String, CaseIterable, Identifiable, Sendable {
    case fillers = "Fillers", brands = "Brands", words = "Other words", examples = "Examples"
    public var id: String { rawValue }
  }

  /// Rules have unique heard text. Examples may repeat even an identical
  /// pair, so identify them by position in the unfiltered draft, never on disk.
  public struct Row: Identifiable, Hashable, Sendable {
    public var heard: String
    public var write: String
    fileprivate var exampleIndex: Int?
    static func exampleID(_ index: Int) -> String { "\u{1}example:\(index)" }
    public var id: String { exampleIndex.map(Self.exampleID) ?? heard }
    public init(heard: String, write: String = "") { self.heard = heard; self.write = write }

    fileprivate init(_ example: Example, at index: Int) {
      self.init(heard: example.said, write: example.expect)
      exampleIndex = index
    }
  }

  public func rows(_ section: Section) -> [Row] {
    switch section {
    case .fillers: return fillers.map { Row(heard: $0) }
    case .brands: return brands.map { Row(heard: $0.heard, write: $0.write) }
    case .words: return words.map { Row(heard: $0.heard, write: $0.write) }
    case .examples: return (examples ?? []).enumerated().map { Row($0.element, at: $0.offset) }
    }
  }

  /// Replaces the row `original` names in place, or appends. Not validated.
  public func upserting(_ row: Row, in section: Section, replacing original: String?) -> Self {
    var next = self
    let correction = Correction(heard: row.heard, write: row.write)
    func put<T>(_ list: inout [T], _ value: T, at index: Int?) {
      if let index { list[index] = value } else { list.append(value) }
    }
    switch section {
    case .fillers: put(&next.fillers, row.heard, at: next.fillers.firstIndex { $0 == original })
    case .brands: put(&next.brands, correction, at: next.brands.firstIndex { $0.heard == original })
    case .words: put(&next.words, correction, at: next.words.firstIndex { $0.heard == original })
    case .examples:
      var examples = next.examples ?? []
      let index = original.flatMap { id in examples.indices.first { Row.exampleID($0) == id } }
      put(&examples, Example(said: row.heard, expect: row.write), at: index)
      next.examples = examples
    }
    return next
  }

  public func removing(_ ids: Set<String>, from section: Section) -> Self {
    var next = self
    switch section {
    case .fillers: next.fillers.removeAll { ids.contains($0) }
    case .brands: next.brands.removeAll { ids.contains($0.heard) }
    case .words: next.words.removeAll { ids.contains($0.heard) }
    case .examples:
      next.examples = examples?.enumerated().compactMap { index, example in
        ids.contains(Row.exampleID(index)) ? nil : example
      }
    }
    return next
  }

  /// After removing `ids`, the row a list selects next: the first one that
  /// followed the removed rows, else the one before them.
  public static func selectionAfterRemoving(_ ids: Set<String>, from rows: [Row]) -> String? {
    guard let first = rows.firstIndex(where: { ids.contains($0.id) }) else { return nil }
    guard let next = rows[first...].first(where: { !ids.contains($0.id) }) ?? rows[..<first].last else { return nil }
    guard let index = next.exampleIndex else { return next.id }
    // The table may be filtered. Shift only by deleted positions before this example.
    let removedBefore = (0..<index).filter { ids.contains(Row.exampleID($0)) }.count
    return Row.exampleID(index - removedBefore)
  }
}
