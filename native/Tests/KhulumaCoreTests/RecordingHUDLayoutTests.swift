import Foundation
import Testing
@testable import KhulumaCore

/// The indicator's edge choice and its placement math: the four edges, Dock
/// and menu-bar insets on any screen, the shadow margin, and clamping.
@Suite struct RecordingHUDLayoutTests {
  /// A 1440 × 875 screen's visible frame with the Dock at the bottom.
  static let screen = CGRect(x: 0, y: 80, width: 1440, height: 795)
  /// A 30 pt capsule inside the 16 pt shadow margin.
  static let panel = CGSize(width: 77, height: 62)

  /// The capsule the panel draws: the panel inset by the shadow margin.
  static func capsule(_ origin: CGPoint, panel: CGSize = panel,
                      margin: CGFloat = HUDPlacement.margin) -> CGRect {
    CGRect(x: origin.x + margin, y: origin.y + margin,
           width: panel.width - 2 * margin, height: panel.height - 2 * margin)
  }

  @Test func positionCasesTitlesAndOrientation() {
    #expect(HUDPosition.allCases == [.bottom, .top, .left, .right])
    #expect(HUDPosition.allCases.map(\.rawValue) == ["bottom", "top", "left", "right"])
    #expect(HUDPosition.allCases.map(\.title) == ["Bottom", "Top", "Left", "Right"])
    #expect(HUDPosition.bottom.isVertical == false)
    #expect(HUDPosition.top.isVertical == false)
    #expect(HUDPosition.left.isVertical)
    #expect(HUDPosition.right.isVertical)
    #expect(HUDPosition(rawValue: "left") == .left)
    #expect(HUDPosition(rawValue: "Left") == nil)
  }

  @Test func bottomKeepsTheExistingPlacement() {
    let origin = HUDPlacement.origin(panelSize: Self.panel, visibleFrame: Self.screen, position: .bottom)
    // Centred, and 24 pt above the visible frame's bottom edge.
    #expect(origin.x == Self.screen.midX - Self.panel.width / 2)
    #expect(origin.y == Self.screen.minY + 24 - HUDPlacement.margin)
    let capsule = Self.capsule(origin)
    #expect(capsule.minY == Self.screen.minY + 24)
    #expect(capsule.midX == Self.screen.midX)
  }

  @Test func topSitsBelowTheMenuBar() {
    let origin = HUDPlacement.origin(panelSize: Self.panel, visibleFrame: Self.screen, position: .top)
    let capsule = Self.capsule(origin)
    #expect(capsule.maxY == Self.screen.maxY - 24)
    #expect(capsule.midX == Self.screen.midX)
    #expect(origin.y == Self.screen.maxY - 24 - Self.panel.height + HUDPlacement.margin)
  }

  @Test func sidesAreVerticallyCentred() {
    let left = HUDPlacement.origin(panelSize: Self.panel, visibleFrame: Self.screen, position: .left)
    #expect(left.x == Self.screen.minX + 24 - HUDPlacement.margin)
    #expect(left.y == Self.screen.midY - Self.panel.height / 2)
    #expect(Self.capsule(left).minX == Self.screen.minX + 24)

    let right = HUDPlacement.origin(panelSize: Self.panel, visibleFrame: Self.screen, position: .right)
    #expect(right.x == Self.screen.maxX - 24 - Self.panel.width + HUDPlacement.margin)
    #expect(right.y == Self.screen.midY - Self.panel.height / 2)
    #expect(Self.capsule(right).maxX == Self.screen.maxX - 24)
  }

  /// A second display below and right of the main one, with its own Dock inset.
  @Test func everyEdgeFollowsTheScreensOwnVisibleFrame() {
    let frame = CGRect(x: 1440 + 120, y: -900 + 60, width: 1920 - 240, height: 1080 - 120)
    for position in HUDPosition.allCases {
      let origin = HUDPlacement.origin(panelSize: Self.panel, visibleFrame: frame, position: position)
      let capsule = Self.capsule(origin)
      switch position {
      case .bottom:
        #expect(capsule.minY == frame.minY + 24)
        #expect(capsule.midX == frame.midX)
      case .top:
        #expect(capsule.maxY == frame.maxY - 24)
        #expect(capsule.midX == frame.midX)
      case .left:
        #expect(capsule.minX == frame.minX + 24)
        #expect(capsule.midY == frame.midY)
      case .right:
        #expect(capsule.maxX == frame.maxX - 24)
        #expect(capsule.midY == frame.midY)
      }
      // Nothing leaves the screen on any edge.
      #expect(frame.contains(capsule))
    }
  }

  /// The panel origin moves with the margin; the capsule stays put, because
  /// the margin is only the shadow's room.
  @Test func marginOnlyMovesThePanel() {
    for position in HUDPosition.allCases {
      let tight = HUDPlacement.origin(panelSize: Self.panel, visibleFrame: Self.screen, position: position,
                                      margin: 0)
      let roomy = HUDPlacement.origin(panelSize: Self.panel, visibleFrame: Self.screen, position: position,
                                      margin: 20)
      let tightCapsule = Self.capsule(tight, margin: 0)
      let roomyCapsule = Self.capsule(roomy, margin: 20)
      switch position {
      case .bottom:
        #expect(tightCapsule.minY == Self.screen.minY + 24)
        #expect(roomyCapsule.minY == tightCapsule.minY)
      case .top:
        #expect(tightCapsule.maxY == Self.screen.maxY - 24)
        #expect(roomyCapsule.maxY == tightCapsule.maxY)
      case .left:
        #expect(tightCapsule.minX == Self.screen.minX + 24)
        #expect(roomyCapsule.minX == tightCapsule.minX)
      case .right:
        #expect(tightCapsule.maxX == Self.screen.maxX - 24)
        #expect(roomyCapsule.maxX == tightCapsule.maxX)
      }
      // The margin is only the shadow's room: the capsule's anchored edge
      // never moves with it.
      #expect(Self.screen.contains(roomyCapsule))
    }
  }

  /// A display left of and below the main one (negative origin), with its own
  /// Dock inset: the maths follows the visible frame, never the main screen.
  @Test func aDisplayLeftOfTheMainOneKeepsItsOwnEdges() {
    let frame = CGRect(x: -1512, y: -120, width: 1512, height: 900)
    for position in HUDPosition.allCases {
      let origin = HUDPlacement.origin(panelSize: Self.panel, visibleFrame: frame, position: position)
      let capsule = Self.capsule(origin)
      switch position {
      case .bottom: #expect(capsule.minY == frame.minY + 24)
      case .top: #expect(capsule.maxY == frame.maxY - 24)
      case .left: #expect(capsule.minX == frame.minX + 24)
      case .right: #expect(capsule.maxX == frame.maxX - 24)
      }
      #expect(frame.contains(capsule), "\(position) put the capsule at \(capsule)")
    }
  }

  /// A capsule bigger than the room the inset leaves is pulled back inside.
  @Test func anOversizedInsetClampsInsideTheScreen() {
    let frame = CGRect(x: 0, y: 0, width: 1440, height: 100)
    for position in HUDPosition.allCases {
      let origin = HUDPlacement.origin(panelSize: Self.panel, visibleFrame: frame, position: position,
                                       edgeInset: 90)
      let capsule = Self.capsule(origin)
      #expect(frame.contains(capsule), "\(position) put the capsule at \(capsule)")
    }
  }

  /// A screen smaller than the capsule: it is centred, never pushed off one
  /// side by the clamp.
  @Test func aTinyScreenCentresTheCapsule() {
    let frame = CGRect(x: 0, y: 0, width: 40, height: 20)
    for position in HUDPosition.allCases {
      let origin = HUDPlacement.origin(panelSize: Self.panel, visibleFrame: frame, position: position)
      let capsule = Self.capsule(origin)
      #expect(capsule.midX == frame.midX, "\(position)")
      #expect(capsule.midY == frame.midY, "\(position)")
    }
  }

  /// A narrower capsule (no timer) stays anchored where the wider one was.
  @Test func repointingAfterAResizeKeepsTheEdge() {
    let wide = CGSize(width: 97, height: 62)
    let narrow = CGSize(width: 54, height: 62)
    let wideOrigin = HUDPlacement.origin(panelSize: wide, visibleFrame: Self.screen, position: .right)
    let narrowOrigin = HUDPlacement.origin(panelSize: narrow, visibleFrame: Self.screen, position: .right)
    #expect(Self.capsule(wideOrigin, panel: wide).maxX == Self.capsule(narrowOrigin, panel: narrow).maxX)
    // A tall upright capsule stays centred against a short one.
    let tall = CGSize(width: 55, height: 140)
    let short = CGSize(width: 54, height: 92)
    let tallOrigin = HUDPlacement.origin(panelSize: tall, visibleFrame: Self.screen, position: .left)
    let shortOrigin = HUDPlacement.origin(panelSize: short, visibleFrame: Self.screen, position: .left)
    #expect(Self.capsule(tallOrigin, panel: tall).minX == Self.capsule(shortOrigin, panel: short).minX)
    #expect(Self.capsule(tallOrigin, panel: tall).midY == Self.capsule(shortOrigin, panel: short).midY)
  }
}
