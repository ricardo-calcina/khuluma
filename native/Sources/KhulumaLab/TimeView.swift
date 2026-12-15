import KhulumaAudioLab
import SwiftUI

/// The original reading stays in the editor throughout these checks.
struct TimeView: View {
  @ObservedObject var lab: LabSession

  var body: some View {
    VStack(alignment: .leading, spacing: 14) {
      HStack {
        Text("Time after Stop").font(.headline)
        Spacer()
        Text(lab.timingModel?.name ?? "").font(.callout).foregroundStyle(.secondary)
      }
      if let result = lab.replay {
        if lab.timings.count > 1 {
          comparison
        } else {
          Text(LabSession.time(result.afterStopMs))
            .font(.system(size: 32, weight: .semibold, design: .rounded)).monospacedDigit()
        }
        VStack(alignment: .leading, spacing: 6) {
          if result.preparationMs >= 100 { row("Setup (excluded)", LabSession.time(result.preparationMs)) }
          if let loaded = result.draftModelLoaded {
            row("Private draft model", loaded ? "Loaded" : "Unavailable")
          }
          row("Preview passes", String(result.previewPasses))
          row("Total preview work", LabSession.time(result.previewWorkMs))
          row("Wait for unfinished work", LabSession.time(result.queuedMs))
          row("Final pass and cleanup", LabSession.time(result.afterStopMs - result.queuedMs))
        }
        Divider()
        if lab.timings.count == 1 {
          Label(result.matches ? "Matches the unedited prompt" : "Different wording on replay",
                systemImage: result.matches ? "checkmark.circle.fill" : "exclamationmark.circle.fill")
            .foregroundStyle(result.matches ? Color.primary : LabPalette.accent)
        }
        Text("Warm replay of the same recording. Setup, edits, delivery notes, paste and send are excluded.")
          .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
      } else if lab.phase == .measuring {
        if let model = lab.preparing {
          ProgressView().controlSize(.small)
          SetupStatus(model: model, canRecord: false, started: lab.setupStarted).id(model)
          Text("First setup can take a few minutes. It won’t count towards the result.")
            .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        } else {
          ProgressView(value: lab.replayProgress)
          Text("Simulating the recording locally. Your prompt stays as it is.")
            .fixedSize(horizontal: false, vertical: true)
        }
      } else {
        Text("Timing was interrupted. Your prompt is unchanged.")
      }
      HStack(spacing: 10) {
        if lab.phase == .measuring {
          Spacer()
          Button("Cancel", role: .cancel) { lab.showTiming = false }
        } else {
          if lab.choices.count > 1 && lab.draft?.canCompare == true {
            Menu("Time another") {
              ForEach(lab.choices.filter { $0 != lab.timingModel }, id: \.self) { model in
                Button(model.name) { lab.measure(model) }
              }
            }.fixedSize()
          }
          Spacer()
          Button("Run again") { lab.measure(lab.timingModel) }
          Button("Done") { lab.showTiming = false }.buttonStyle(.borderedProminent)
        }
      }
    }
    .padding(20).frame(width: 364, alignment: .leading)
    .onDisappear { lab.cancelMeasurement() }
  }

  private var comparison: some View {
    VStack(alignment: .leading, spacing: 9) {
      Text("Wording compared with the original \(lab.draft?.model.name ?? "") prompt")
        .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
      Grid(alignment: .leading, horizontalSpacing: 14, verticalSpacing: 9) {
        ForEach(lab.timings, id: \.model) { row in
          GridRow {
            Text(row.model.name)
            Text(row.matches ? "Same" : "Different")
              .foregroundStyle(row.matches ? Color.secondary : LabPalette.accent)
            Text(LabSession.time(row.afterStopMs)).monospacedDigit()
              .gridColumnAlignment(.trailing)
          }
          .fontWeight(row.model == lab.timingModel ? .semibold : .regular)
        }
      }
      Divider()
      Text("\(lab.timingModel?.name ?? "") breakdown").font(.headline)
    }
  }

  private func row(_ title: String, _ value: String) -> some View {
    HStack {
      Text(title).foregroundStyle(.secondary)
      Spacer()
      Text(value).monospacedDigit()
    }
  }
}
