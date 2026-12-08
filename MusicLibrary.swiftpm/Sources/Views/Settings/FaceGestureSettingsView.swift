import SwiftUI

/// Settings › Face Gestures: which face movement turns the page each way, how
/// to do it, how sensitive it is, and a place to try it out.
struct FaceGestureSettingsView: View {
    @AppStorage(ReaderSettings.faceGestureNextKey) private var nextRaw = FaceGesture.turnHeadRight.rawValue
    @AppStorage(ReaderSettings.faceGesturePreviousKey) private var previousRaw = FaceGesture.turnHeadLeft.rawValue
    @AppStorage(ReaderSettings.faceGestureSensitivityKey) private var sensitivity = 0.5
    @AppStorage(ReaderSettings.faceGestureReversedKey) private var swapped = false

    @State private var tester = FaceGestureController()
    @State private var cameraUnavailable = false

    private var next: FaceGesture { FaceGesture(rawValue: nextRaw) ?? .turnHeadRight }
    private var previous: FaceGesture? { FaceGesture(rawValue: previousRaw) }
    private var gestures: [FaceGesture] { FaceGestureController.availableGestures }
    private var hasSides: Bool { next.mirrored != next || previous.map { $0.mirrored != $0 } == true }

    var body: some View {
        Form {
            gestureSection
            instructionsSection
            sensitivitySection
            trySection
            Section {
            } footer: {
                Text("The front camera is used on this device only, to see how your face moves. Nothing is recorded, stored or sent anywhere, and the camera stops when you leave this page or close the score.")
            }
        }
        .navigationTitle("Face Gestures")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear {
            // Carry over gestures chosen in an earlier version.
            let defaults = UserDefaults.standard
            if defaults.object(forKey: ReaderSettings.faceGestureNextKey) == nil {
                nextRaw = ReaderSettings.faceGestureNext.rawValue
            }
            if defaults.object(forKey: ReaderSettings.faceGesturePreviousKey) == nil {
                previousRaw = ReaderSettings.faceGesturePrevious?.rawValue ?? ReaderSettings.noGesture
            }
            tester.showsLevels = true
        }
        .onDisappear { tester.stop() }
        .onChange(of: nextRaw) { tester.applySettings() }
        .onChange(of: previousRaw) { tester.applySettings() }
        .onChange(of: sensitivity) { tester.applySettings() }
        .onChange(of: swapped) { tester.applySettings() }
        .alert("Camera Not Available", isPresented: $cameraUnavailable) {
            Button("OK", role: .cancel) {}
        } message: {
            Text("Face gestures need the front camera. You can allow it in Settings > Privacy & Security > Camera > Quire.")
        }
    }

    // MARK: Sections

    private var gestureSection: some View {
        Section {
            Picker(selection: $nextRaw) {
                ForEach(gestures) { gesture in
                    Label(gesture.label, systemImage: gesture.systemImage).tag(gesture.rawValue)
                }
            } label: {
                Label("Next Page", systemImage: "arrow.right.circle")
            }
            Picker(selection: $previousRaw) {
                Text("None").tag(ReaderSettings.noGesture)
                ForEach(gestures) { gesture in
                    Label(gesture.label, systemImage: gesture.systemImage).tag(gesture.rawValue)
                }
            } label: {
                Label("Previous Page", systemImage: "arrow.left.circle")
            }
        } header: {
            Text("Gestures")
        } footer: {
            if previous == next {
                Text("Choose a different gesture for each way. With the same one for both, only Next Page works.")
                    .foregroundStyle(.orange)
            } else if FaceGestureController.hasFaceTracking {
                Text("Mix and match: for example, wink to go forward and move your mouth to go back. Switch face gestures on in the reader's \u{22EF} menu; they stay on for every score until you switch them off.")
            } else {
                Text("This device can turn and tilt the head. Expressions such as winks need face tracking, which needs an A12 chip or later. Switch face gestures on in the reader's \u{22EF} menu; they stay on for every score until you switch them off.")
            }
        }
    }

    private var instructionsSection: some View {
        Section {
            GestureHowTo(title: "Next Page", gesture: next)
            if let previous, previous != next {
                GestureHowTo(title: "Previous Page", gesture: previous)
            }
        } header: {
            Text("How to Do It")
        } footer: {
            Text("Works best with your face in view of the front camera, in reasonable light, from where you normally sit or stand to play. Make each gesture clearly, then relax: the page won't turn again until your face is back at rest.")
        }
    }

    private var sensitivitySection: some View {
        Section {
            Slider(value: $sensitivity, in: 0...1) {
                Text("Sensitivity")
            } minimumValueLabel: {
                Text("Less").font(.caption).foregroundStyle(.secondary)
            } maximumValueLabel: {
                Text("More").font(.caption).foregroundStyle(.secondary)
            }
            .accessibilityValue(Text("\(Int((sensitivity * 100).rounded())) percent"))
        } header: {
            Text("Sensitivity")
        } footer: {
            Text("Less needs a bigger, more deliberate movement, so the page won't turn by accident. More reacts to a smaller one. Try it below as you move the slider.")
        }
    }

    private var trySection: some View {
        Section {
            Button {
                if tester.isRunning {
                    tester.stop()
                } else {
                    tester.resetCounts()
                    Task {
                        if !(await tester.start()) { cameraUnavailable = true }
                    }
                }
            } label: {
                Label(tester.isRunning ? "Stop Testing" : "Start Testing",
                      systemImage: tester.isRunning ? "stop.circle" : "play.circle")
            }
            if tester.isRunning {
                Text(tester.faceInView ? "Face found. Try each gesture a few times." : "Looking for your face…")
                    .font(.footnote)
                    .foregroundStyle(tester.faceInView ? Color.secondary : Color.orange)
                GestureMeter(title: "Next Page", gesture: next, level: tester.nextLevel, count: tester.nextCount)
                if let previous, previous != next {
                    GestureMeter(title: "Previous Page", gesture: previous, level: tester.previousLevel, count: tester.previousCount)
                }
            }
            if hasSides {
                Toggle("Swap Left and Right", isOn: $swapped)
            }
        } header: {
            Text("Try It")
        } footer: {
            Text("Each bar fills as you make the gesture. Reaching the line turns the page, and the count goes up. If it goes up when you didn't mean it to, move the slider towards Less; if it doesn't go up, towards More." + (hasSides ? " If the left and right gestures come out the wrong way round, switch on Swap Left and Right." : ""))
        }
    }
}

/// One gesture's instructions, with a warning where it might go off by accident.
private struct GestureHowTo: View {
    let title: String
    let gesture: FaceGesture

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Label {
                Text("\(title): \(gesture.label)").font(.headline)
            } icon: {
                Image(systemName: gesture.systemImage)
            }
            Text(gesture.instructions)
                .font(.subheadline)
            if let caution = gesture.caution {
                Label(caution, systemImage: "exclamationmark.triangle")
                    .font(.footnote)
                    .foregroundStyle(.orange)
            }
        }
        .padding(.vertical, 4)
    }
}

/// A live bar showing how close a gesture is to turning the page.
private struct GestureMeter: View {
    let title: String
    let gesture: FaceGesture
    /// 1 or more turns the page.
    let level: Double
    let count: Int

    /// The bar runs to half as far again as the line, so overshoot shows.
    private let scale = 1.5
    @State private var flash = false

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("\(title): \(gesture.label)").font(.subheadline)
                Spacer()
                Text(count == 1 ? "Turned once" : count == 0 ? "Not yet" : "Turned \(count) times")
                    .font(.subheadline.monospacedDigit())
                    .foregroundStyle(flash ? Color.accentColor : Color.secondary)
            }
            GeometryReader { geometry in
                let width = geometry.size.width
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.secondary.opacity(0.2))
                    Capsule()
                        .fill(level >= 1 ? Color.accentColor : Color.secondary)
                        .frame(width: max(0, min(level / scale, 1)) * width)
                    Rectangle()
                        .fill(Color.primary)
                        .frame(width: 2, height: 16)
                        .offset(x: width / scale - 1)
                }
            }
            .frame(height: 12)
            .animation(.linear(duration: 0.07), value: level)
        }
        .padding(.vertical, 4)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(title): \(gesture.label)")
        .accessibilityValue(count == 0 ? "Not yet turned" : "Turned \(count) times")
        .onChange(of: count) {
            flash = true
            Task {
                try? await Task.sleep(for: .milliseconds(600))
                flash = false
            }
        }
    }
}
