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
    @AppStorage(HeadGestureCamera.reverseKey) private var reverseHeadTurns = false

    private var isPad: Bool { UIDevice.current.userInterfaceIdiom == .pad }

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
                    Toggle("Swap Directions", isOn: $reverseHeadTurns)
                } header: {
                    Text("Turning Pages with Your Head")
                } footer: {
                    Text("Switch on in the reader's \u{22EF} menu; it stays on for every score until you switch it off. Turn your head to one side and back to turn the page; turn the other way to go back. Uses the front camera on the device only; nothing is recorded or sent anywhere. If turning right goes back a page, swap the directions.")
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
