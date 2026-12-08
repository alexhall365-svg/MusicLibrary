import SwiftUI

/// App settings: how the reader looks and behaves.
struct ReaderSettingsView: View {
    /// Shown as a page in the sidebar's detail column rather than a sheet.
    var isPage = false
    @AppStorage(ReaderSettings.animateTurnsKey) private var animateTurns = true
    @AppStorage(ReaderSettings.trimMarginsKey) private var trimMargins = true
    @AppStorage(ReaderSettings.halfTurnsKey) private var halfTurns = false
    @AppStorage(ReaderSettings.stackWidePagesKey) private var stackWidePages = true
    @AppStorage(ReaderSettings.pencilWritesKey) private var pencilWrites = true
    @AppStorage(ReaderSettings.appearanceKey) private var appearance = PageAppearance.normal.rawValue
    @AppStorage(ReaderSettings.faceGestureReversedKey) private var reverseHeadTurns = false
    @AppStorage(ReaderSettings.faceGestureKey) private var faceGesture = FaceGesture.headTurn.rawValue
    @AppStorage(ReaderSettings.faceGestureSensitivityKey) private var gestureSensitivity = 0.5

    private var isPad: Bool { UIDevice.current.userInterfaceIdiom == .pad }

    private var faceGestureFooter: String {
        var text = "Switch on in the reader's \u{22EF} menu; it stays on for every score until you switch it off. "
        if FaceTrackingCamera.isSupported {
            text += "Turn your head, move your mouth to one side, or wink, to turn the page; the other side goes back. Mouth and wink leave you free to look round at the stops or the conductor. "
        } else {
            text += "Turn your head to one side and back to turn the page; turn the other way to go back. "
        }
        text += "Less sensitive needs a bigger, more deliberate movement; more sensitive reacts to a smaller one. If the right side goes back a page, swap the directions. The camera is used on the device only."
        return text
    }

    var body: some View {
        content.pageOrSheet(isPage)
    }

    @ViewBuilder private var content: some View {
        Group {
            Form {
                Section {
                    Toggle("Fill the Screen", isOn: $trimMargins)
                    Toggle("Page-Turn Animation", isOn: $animateTurns)
                    Toggle("Half-Page Turns", isOn: $halfTurns)
                    Toggle("Stack Wide Pages When Upright", isOn: $stackWidePages)
                    Picker("Page Colour", selection: $appearance) {
                        ForEach(PageAppearance.allCases) { option in
                            Label(option.label, systemImage: option.systemImage).tag(option.rawValue)
                        }
                    }
                } header: {
                    Text("Reading")
                } footer: {
                    Text("Fill the Screen trims the white margins so the music is as large as possible. A single page on a landscape screen is always shown whole. Half-Page Turns show the top of the next page first, so you can read ahead. Stack Wide Pages shows two landscape pages (such as piano duets) one above the other when your device is upright. To pair different pages, choose Shift Pairs by One Page in the reader's \u{22EF} menu. Page Colour and these options are also in the reader's \u{22EF} menu.")
                }

                if isPad {
                    Section {
                        Toggle("Write with Apple Pencil Straight Away", isOn: $pencilWrites)
                    } header: {
                        Text("Apple Pencil")
                    } footer: {
                        Text("Pick up your Pencil and write on the page, without tapping the pencil button first. Fingers still turn pages. The pencil button is still there for choosing pens and writing with a finger. Performance mode locks the page, so nothing is written by accident. Double-tap or squeeze the Pencil to switch to the eraser (or to your previous pen, depending on Settings > Apple Pencil).")
                    }
                }

                Section {
                    if FaceTrackingCamera.isSupported {
                        Picker("Gesture", selection: $faceGesture) {
                            ForEach(FaceGesture.allCases) { gesture in
                                Label(gesture.label, systemImage: gesture.systemImage).tag(gesture.rawValue)
                            }
                        }
                    }
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Sensitivity")
                        Slider(value: $gestureSensitivity, in: 0...1) {
                            Text("Sensitivity")
                        } minimumValueLabel: {
                            Text("Less").font(.caption).foregroundStyle(.secondary)
                        } maximumValueLabel: {
                            Text("More").font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    Toggle("Swap Directions", isOn: $reverseHeadTurns)
                } header: {
                    Text("Face Gestures")
                } footer: {
                    Text(faceGestureFooter)
                }

                Section {
                    LabeledContent("Next Page", value: "→  ↓  Space  Page Down")
                    LabeledContent("Previous Page", value: "←  ↑  Page Up")
                } header: {
                    Text("Keyboards and Pedals")
                } footer: {
                    Text("Bluetooth page-turner pedals work when set to send arrow or page keys (most do by default).")
                }

                ProblemReportsSection()
            }
            .navigationTitle("Settings")
            .navigationBarTitleDisplayMode(.inline)
        }
    }
}

/// Share what the app recorded about freezes and crashes, to help fix them.
private struct ProblemReportsSection: View {
    @State private var files: [URL] = []
    @State private var problems = 0

    var body: some View {
        Section {
            if files.isEmpty {
                Text("Nothing recorded")
                    .foregroundStyle(.secondary)
            } else {
                ShareLink(items: files) {
                    Label(problems == 0 ? "Share Recent Activity" : "Share \(problems) Problem Report\(problems == 1 ? "" : "s")",
                          systemImage: "square.and.arrow.up")
                }
                if problems > 0 {
                    Button("Clear Problem Reports", role: .destructive) {
                        Diagnostics.shared.clear()
                        Task {
                            try? await Task.sleep(for: .milliseconds(300))
                            refresh()
                        }
                    }
                }
            }
        } header: {
            Text("Problem Reports")
        } footer: {
            Text("If the app stops responding or closes unexpectedly, it notes what it was doing (never your music or names) on this device. Share the reports with the developer to help fix it.")
        }
        .task { refresh() }
    }

    private func refresh() {
        files = Diagnostics.shared.filesToShare()
        problems = Diagnostics.shared.problemCount()
    }
}
