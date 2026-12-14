import Foundation
import Testing
@testable import KhulumaCore

struct DeliveryProfileTests {
  private let example = """
    {"version":1,"takes":40,"centre":[-31,2,0.06,6],"weights":[0.6,0.4,-3,-0.3],"intercept":0}
    """
  private func voice(_ pitch: Double, _ db: Double, seconds: Double) -> [Float] {
    let amplitude = Float(pow(10, db / 20) * sqrt(2.0))
    let angular = 2 * Double.pi * pitch / 16000
    return (0..<Int(16000 * seconds)).map { amplitude * Float(sin(Double($0) * angular)) }
  }

  @Test func profileRejectsUnknownOrBrokenCalibration() {
    for data in ["{}", "[]", example.replacingOccurrences(of: "1,", with: "2,"),
                 example.replacingOccurrences(of: "40", with: "1"),
                 example.replacingOccurrences(of: "0.6,", with: ""),
                 example.replacingOccurrences(of: "0.6,", with: "1e30,")] {
      #expect(DeliveryProfile(data: Data(data.utf8)) == nil)
    }
  }

  @Test func aLouderMicOrAHighPitchAloneDoesNotDecideHowItWasSaid() throws {
    let profile = try #require(DeliveryProfile(data: Data(example.utf8)))
    #expect(profile.takes == 40)
    let flat = voice(112, -31, seconds: 3)
    let louder = voice(112, -15, seconds: 3)
    let raised = voice(155, -31, seconds: 3)
    for x in [flat, louder, raised, [Float](repeating: 0, count: 32000)] {
      let analysis = DeliveryCues.analyzeWithDiagnostics(samples: x, collectWindows: true)
      #expect(profile.highlight(analysis) == nil)
    }
  }

  @Test func anExpressiveMomentCanBeAuditionedEvenWithoutWordTimings() throws {
    let profile = try #require(DeliveryProfile(data: Data(example.utf8)))
    let strong = voice(150, -22, seconds: 2.4)
    let brief = DeliveryCues.analyzeWithDiagnostics(samples: strong, collectWindows: true)
    #expect(profile.highlight(brief)?.startMs == 0)
    #expect(profile.highlight(brief)?.endMs == 2400)
    #expect(DeliveryCues.analyzeWithDiagnostics(samples: strong).windows.isEmpty)
    let normal = voice(112, -31, seconds: 4)
    let take = normal + strong + normal
    let long = DeliveryCues.analyzeWithDiagnostics(samples: take, collectWindows: true)
    let highlight = try #require(profile.highlight(long))
    #expect(highlight.startMs < 6400 && highlight.endMs > 4000)
    #expect(long.windows.allSatisfy { $0.endMs <= 10400 && $0.startMs >= 0 })
    #expect(long.windows.last?.endMs == 10400)
    #expect(profile.highlight(DeliveryCues.analyzeWithDiagnostics(
      samples: strong + strong + strong, collectWindows: true)) == nil)
    #expect(profile.highlight(DeliveryCues.analyzeWithDiagnostics(
      samples: [1] + strong, collectWindows: true)) == nil)
  }
}
