import Foundation
import Testing
@testable import KhulumaCore

struct ModelPerformanceTests {
  @Test func mediansAndNearestRankArePerModelAndPerMetric() throws {
    var samples = (1...20).reversed().compactMap { i in
      ModelPerformance.Sample(model: "parakeet-v3", recordingMs: 1000 * i,
                              totalMs: 1101 * i, transcriptionMs: i == 20 ? nil : i * 50)
    }
    samples.append(try #require(ModelPerformance.Sample(model: "scribe-v2", recordingMs: 1000,
                                                       totalMs: 2300, transcriptionMs: 1400)))
    let delivery = ModelPerformance.summarize(samples, transcription: false)
    #expect(delivery.map(\.id) == ["Parakeet v3", "Scribe v2"])
    #expect(delivery.map(\.takes) == [20, 1])
    #expect(delivery.map(\.medianMs) == [1060.5, 1300])
    #expect(delivery.map(\.p95Ms) == [1919, nil])
    #expect(delivery.first?.medianRecordingMs == 10500)
    let transcription = ModelPerformance.summarize(samples, transcription: true)
    #expect(transcription.map(\.takes) == [19])
    #expect(transcription.first?.medianMs == 500)
    #expect(transcription.first?.medianRecordingMs == 10000)
    #expect(transcription.first?.p95Ms == nil)
  }

  @Test func omitsRevisionsFailuresAndUnreliableTimingsWithoutLosingActivity() throws {
    let fm = FileManager.default
    let directory = fm.temporaryDirectory.appendingPathComponent("khuluma-performance-\(UUID())")
    try fm.createDirectory(at: directory, withIntermediateDirectories: true)
    defer { try? fm.removeItem(at: directory) }
    let valid = #""model":"cohere","metrics":{"record_ms":2000,"total_ms":2600,"transcribe_ms":340}"#
    let records = [
      valid, valid + #","versions":[{"model":"scribe-v2"}]"#, valid + #","delivered":false"#,
      #""model":" ","metrics":{"record_ms":10,"total_ms":50}"#,
      #""model":"scribe","metrics":{"record_ms":10,"total_ms":10}"#,
      #""model":"scribe","metrics":{"record_ms":-1,"total_ms":100}"#,
      #""model":"scribe","metrics":{"record_ms":1000}"#,
      #""model":"scribe","metrics":{"record_ms":1000,"total_ms":1400,"transcribe_ms":"bad"}"#,
    ]
    for (index, fields) in records.enumerated() {
      let json = #"{"timestamp":"2026-10-01T20:15:00Z","processed":"sample",\#(fields)}"#
      try Data(json.utf8).write(to: directory.appendingPathComponent("\(index).json"))
    }
    let insights = try HistoryInsights.load(directory: directory, includeApps: false)
    #expect(insights.count == records.count - 1)
    #expect(insights.delivery.map(\.takes) == [1, 1])
    #expect(insights.delivery.map(\.medianMs) == [600, 400])
    #expect(insights.transcription.map(\.id) == ["Cohere 2.0 Nano"])
    #expect(insights.transcription.map(\.medianMs) == [340])
  }
}
