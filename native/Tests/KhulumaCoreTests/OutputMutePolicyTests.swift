import Testing
@testable import KhulumaCore

/// The mute-while-recording decisions behind `OutputMuter`.
struct OutputMutePolicyTests {
  @Test func anAlreadyMutedDeviceIsLeftAlone() {
    let plan = OutputMutePolicy.plan(muteSettable: true, currentlyMuted: true,
                                     volumeSettable: true, currentVolume: 0.5)
    guard case .none = plan else { Issue.record("planned a change on a muted device"); return }
  }

  @Test func aSettableMuteIsUsed() {
    #expect(OutputMutePolicy.plan(muteSettable: true, currentlyMuted: false,
                                  volumeSettable: true, currentVolume: 0.5) == .setMute)
  }

  @Test func onlyVolumeSettableZeroesItAndRemembers() {
    #expect(OutputMutePolicy.plan(muteSettable: false, currentlyMuted: false,
                                  volumeSettable: true, currentVolume: 0.42) == .zeroVolume(restore: 0.42))
  }

  @Test func nothingSettableDoesNothing() {
    guard case .none = OutputMutePolicy.plan(muteSettable: false, currentlyMuted: false,
                                             volumeSettable: false, currentVolume: 0.4) else {
      Issue.record("planned a change with nothing settable"); return
    }
    // No way back from zeroed volume: an already-silent device is left alone.
    guard case .none = OutputMutePolicy.plan(muteSettable: false, currentlyMuted: false,
                                             volumeSettable: true, currentVolume: 0) else {
      Issue.record("planned to zero an already-zero volume"); return
    }
  }

  @Test func restoreWhileTheDeviceIsStillAsLeft() {
    #expect(OutputMutePolicy.shouldRestore(applied: .setMute, nowMuted: true, nowVolume: 0.5))
    #expect(OutputMutePolicy.shouldRestore(applied: .zeroVolume(restore: 0.4), nowMuted: false, nowVolume: 0))
  }

  @Test func aUserChangeIsNotUndone() {
    // They unmuted, or raised the volume: leave it.
    #expect(!OutputMutePolicy.shouldRestore(applied: .setMute, nowMuted: false, nowVolume: 0.5))
    #expect(!OutputMutePolicy.shouldRestore(applied: .zeroVolume(restore: 0.4), nowMuted: false, nowVolume: 0.3))
    // Nothing applied: nothing to restore.
    #expect(!OutputMutePolicy.shouldRestore(applied: .none(reason: "x"), nowMuted: true, nowVolume: 0))
  }

  // MARK: Ducking

  @Test func duckingLowersToAFifthAndRemembers() {
    let plan = OutputMutePolicy.duckPlan(volumeSettable: true, currentlyMuted: false, currentVolume: 0.5)
    guard case .lowerVolume(let to, let restore) = plan else {
      Issue.record("did not duck a settable output"); return
    }
    #expect(abs(to - 0.1) < 0.001)
    #expect(restore == 0.5)
  }

  @Test func duckingDoesNothingWhenThereIsNothingToLower() {
    guard case .none = OutputMutePolicy.duckPlan(volumeSettable: true, currentlyMuted: true, currentVolume: 0.5) else {
      Issue.record("ducked a muted output"); return
    }
    guard case .none = OutputMutePolicy.duckPlan(volumeSettable: true, currentlyMuted: false, currentVolume: 0) else {
      Issue.record("ducked an already-silent output"); return
    }
    guard case .none = OutputMutePolicy.duckPlan(volumeSettable: false, currentlyMuted: false, currentVolume: 0.5) else {
      Issue.record("ducked an output with no volume control"); return
    }
  }

  @Test func duckedVolumeIsRestoredOnlyIfItIsStillDucked() {
    let applied = OutputMutePolicy.Plan.lowerVolume(to: 0.2, restore: 0.8)
    #expect(OutputMutePolicy.shouldRestore(applied: applied, nowMuted: false, nowVolume: 0.2))
    // Small drift is tolerated.
    #expect(OutputMutePolicy.shouldRestore(applied: applied, nowMuted: false, nowVolume: 0.21))
    #expect(OutputMutePolicy.shouldRestore(applied: applied, nowMuted: false, nowVolume: 0.181))
    // The user turned it up, or muted it: leave it alone.
    #expect(!OutputMutePolicy.shouldRestore(applied: applied, nowMuted: false, nowVolume: 0.5))
    #expect(!OutputMutePolicy.shouldRestore(applied: applied, nowMuted: true, nowVolume: 0.2))
  }

  @Test func theStoredChoiceWinsOverTheLegacyBool() {
    #expect(AudioDucking.stored("duck", legacyMute: true) == .duck)
    #expect(AudioDucking.stored("off", legacyMute: true) == .off)
    #expect(AudioDucking.stored("mute", legacyMute: false) == .mute)
    // No setting yet: the old Bool decides.
    #expect(AudioDucking.stored(nil, legacyMute: true) == .mute)
    #expect(AudioDucking.stored(nil, legacyMute: false) == .off)
    // An unreadable value is treated as unset.
    #expect(AudioDucking.stored("banana", legacyMute: true) == .mute)
    #expect(AudioDucking.stored("", legacyMute: false) == .off)
  }

  @Test func duckingChoicesHaveTitlesAndAFactor() {
    #expect(AudioDucking.allCases.map(\.title) == ["Off", "Duck to 20%", "Mute"])
    #expect(AudioDucking.allCases.map(\.rawValue) == ["off", "duck", "mute"])
    #expect(AudioDucking.duckFactor == 0.2)
  }
}
