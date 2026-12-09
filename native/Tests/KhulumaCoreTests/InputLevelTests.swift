import Testing
@testable import KhulumaCore

/// The microphone level mapping the indicator's styles feed from.
struct InputLevelTests {
  @Test func silenceIsZero() {
    #expect(InputLevel.normalized(rms: 0) == 0)
  }

  @Test func minus50dBIsTheFloor() {
    #expect(InputLevel.normalized(rms: 0.003162) < 0.001)
  }

  @Test func minus12dBIsFullScale() {
    #expect(InputLevel.normalized(rms: 0.2512) > 0.999)
  }

  @Test func minus31dBIsHalfway() {
    let level = InputLevel.normalized(rms: 0.02818)
    #expect(level > 0.49 && level < 0.51)
  }

  @Test func loudClampsToOne() {
    #expect(InputLevel.normalized(rms: 1) == 1)
  }
}
