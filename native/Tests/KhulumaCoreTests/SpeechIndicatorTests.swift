import Testing
@testable import KhulumaCore

@Suite struct SpeechIndicatorTests {
  @Test func speakerFrames() {
    for style in [HUDTranscribingStyle.roundFace, .silhouette] {
      let a = style.frame(at: 0, position: .bottom)
      #expect(a.grid == HUDTranscribing.wideGrid)
      #expect(a.dots != style.frame(at: 0.65, position: .top).dots)
      #expect(style.frame(at: 0, position: .top, reduceMotion: true).dots ==
              style.frame(at: 1, position: .top, reduceMotion: true).dots)
      #expect(style.frame(at: 1, position: .left).dots == HUDTranscribing.frame(at: 1, position: .left).dots)
    }
    #expect(HUDTranscribingStyle.roundFace.frame(at: 0, position: .bottom).dots !=
            HUDTranscribingStyle.silhouette.frame(at: 0, position: .bottom).dots)
  }

  @Test func sentPaletteAndMotion() throws {
    for position in HUDPosition.allCases {
      let glyph = HUDOutcomeGlyph(kind: .sent, position: position, cancelStyle: .word, noSpeechStyle: .word)
      let frame = glyph.frame(at: 0)
      let tick = try #require(frame.dots.first { $0.intensity > 0.9 })
      let green = HUDPaletteRamp.paint(tick, in: .ember)
      let mono = HUDPaletteRamp.paint(tick, in: .monochrome)
      #expect(green.green > green.red && green.green > green.blue)
      #expect(mono.red == mono.green && mono.green == mono.blue)
      #expect(frame.dots != glyph.frame(at: 0.6).dots)
      #expect(glyph.frame(at: 0, reduceMotion: true).dots == glyph.frame(at: 0.6, reduceMotion: true).dots)
    }
  }

  @Test func pasteAloneIsNotASend() {
    var posts = DeliveryPosts()
    posts.record(.shortcut(character: "v", command: true, control: false), at: 0)
    #expect(!posts.didSend)
    posts.record(.key(code: DeliveryPlan.keyReturn, command: false, control: false), at: 300)
    #expect(posts.didSend)
  }
}
