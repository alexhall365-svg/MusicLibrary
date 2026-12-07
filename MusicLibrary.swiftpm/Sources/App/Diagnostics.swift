import Foundation
import MetricKit
import UIKit

/// Keeps what's needed to work out why the app froze or crashed, on this device
/// only (nothing is sent anywhere unless you share it from Settings):
///
/// - a short trail of recent actions ("Opened reader", "Turned to page 5"), kept
///   on disk so it survives the app being closed while frozen;
/// - a note whenever the app stops responding for more than a couple of seconds,
///   with that trail and how long it lasted;
/// - Apple's own hang and crash reports (MetricKit), which include where in the
///   code the app was stuck.
///
/// No score titles, names or other content are recorded.
final class Diagnostics: NSObject, MXMetricManagerSubscriber, @unchecked Sendable {
    static let shared = Diagnostics()

    private let queue = DispatchQueue(label: "Diagnostics", qos: .utility)
    private var trail: [String] = []                 // on `queue`
    private let maxTrail = 80
    private let maxReports = 30

    // Hang watchdog state, on `queue`.
    private var timer: DispatchSourceTimer?
    private var pingSentAt: Date?
    private var lastTick = Date()
    private var hangReported = false
    private var isActive = true

    /// Slow main-thread work longer than this is noted in the trail.
    static let slowThreshold: TimeInterval = 0.25
    /// The app counts as not responding after this long.
    static let hangThreshold: TimeInterval = 2

    var directory: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return base.appendingPathComponent("Diagnostics", isDirectory: true)
    }

    private var trailFile: URL { directory.appendingPathComponent("trail.txt") }

    // MARK: Starting

    func start() {
        queue.async { [self] in
            try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            // The last session's trail: if the app was closed while frozen, this is
            // what it was doing.
            if FileManager.default.fileExists(atPath: trailFile.path) {
                let previous = directory.appendingPathComponent("previous-session.txt")
                try? FileManager.default.removeItem(at: previous)
                try? FileManager.default.moveItem(at: trailFile, to: previous)
            }
            appendLocked("App started, version \(Self.version), \(Self.deviceDescription)")
        }
        MXMetricManager.shared.add(self)
        save(MXMetricManager.shared.pastDiagnosticPayloads)

        let center = NotificationCenter.default
        center.addObserver(forName: UIApplication.didEnterBackgroundNotification, object: nil, queue: nil) { [weak self] _ in
            self?.setActive(false)
        }
        center.addObserver(forName: UIApplication.willEnterForegroundNotification, object: nil, queue: nil) { [weak self] _ in
            self?.setActive(true)
        }
        center.addObserver(forName: UIApplication.didReceiveMemoryWarningNotification, object: nil, queue: nil) { _ in
            Diagnostics.note("Memory warning")
        }
        startWatchdog()
    }

    // MARK: Trail

    /// Adds a line to the trail of recent actions. Safe from any thread; cheap.
    static func note(_ text: String) {
        shared.queue.async { shared.appendLocked(text) }
    }

    /// Runs main-thread work and notes it in the trail if it was slow.
    @discardableResult
    static func measure<T>(_ label: String, _ work: () throws -> T) rethrows -> T {
        let start = CFAbsoluteTimeGetCurrent()
        defer {
            let elapsed = CFAbsoluteTimeGetCurrent() - start
            if elapsed > slowThreshold { note("Slow: \(label) took \(String(format: "%.2f", elapsed)) s") }
        }
        return try work()
    }

    private func appendLocked(_ text: String) {
        let line = "\(Self.timestamp(Date())) \(text)"
        trail.append(line)
        if trail.count > maxTrail { trail.removeFirst(trail.count - maxTrail) }
        try? (trail.joined(separator: "\n") + "\n").write(to: trailFile, atomically: true, encoding: .utf8)
    }

    // MARK: Hang watchdog

    private func setActive(_ active: Bool) {
        queue.async { [self] in
            isActive = active
            pingSentAt = nil
            hangReported = false
            lastTick = Date()
            appendLocked(active ? "Returned to the app" : "Left the app")
        }
    }

    /// Every half second, asks the main thread to answer. If it hasn't within
    /// `hangThreshold`, the app isn't responding: that's written down at once
    /// (in case it never recovers), and again when it does.
    private func startWatchdog() {
        let timer = DispatchSource.makeTimerSource(queue: queue)
        timer.schedule(deadline: .now() + 2, repeating: 0.5, leeway: .milliseconds(100))
        timer.setEventHandler { [weak self] in self?.tick() }
        timer.resume()
        self.timer = timer
    }

    private func tick() {
        let now = Date()
        // The timer itself was paused (app suspended): not a hang.
        if now.timeIntervalSince(lastTick) > 1.5 { pingSentAt = nil; hangReported = false }
        lastTick = now
        guard isActive else { return }

        if let sent = pingSentAt {
            let waited = now.timeIntervalSince(sent)
            if waited > Self.hangThreshold && !hangReported {
                hangReported = true
                appendLocked("NOT RESPONDING: main thread blocked for over \(Int(Self.hangThreshold)) s")
                writeReport(name: "freeze", text: "The app stopped responding at \(Self.timestamp(sent)).\n\nRecent actions:\n" + trail.joined(separator: "\n"))
            }
            return
        }
        pingSentAt = now
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.queue.async {
                guard let sent = self.pingSentAt else { return }
                let waited = Date().timeIntervalSince(sent)
                if self.hangReported {
                    self.appendLocked("Responding again after \(String(format: "%.1f", waited)) s")
                    self.writeReport(name: "freeze-recovered", text: "Recovered after \(String(format: "%.1f", waited)) s.\n\nRecent actions:\n" + self.trail.joined(separator: "\n"))
                } else if waited > 0.5 {
                    self.appendLocked("Slow to respond: \(String(format: "%.2f", waited)) s")
                }
                self.pingSentAt = nil
                self.hangReported = false
            }
        }
    }

    // MARK: Apple's reports

    func didReceive(_ payloads: [MXDiagnosticPayload]) {
        save(payloads)
    }

    private func save(_ payloads: [MXDiagnosticPayload]) {
        guard !payloads.isEmpty else { return }
        let items = payloads.map { ($0.timeStampEnd, $0.jsonRepresentation(), $0.hangDiagnostics?.count ?? 0, $0.crashDiagnostics?.count ?? 0) }
        queue.async { [self] in
            for (date, json, hangs, crashes) in items {
                let url = directory.appendingPathComponent("apple-\(Self.fileStamp(date)).json")
                guard !FileManager.default.fileExists(atPath: url.path) else { continue }
                try? json.write(to: url, options: .atomic)
                appendLocked("Apple report received: \(hangs) hang(s), \(crashes) crash(es)")
            }
            prune()
        }
    }

    private func writeReport(name: String, text: String) {
        let url = directory.appendingPathComponent("\(name)-\(Self.fileStamp(Date())).txt")
        let header = "Quire \(Self.version), \(Self.deviceDescription)\n\n"
        try? (header + text + "\n").write(to: url, atomically: true, encoding: .utf8)
        prune()
    }

    private func prune() {
        let files = reportFilesLocked().sorted { $0.lastPathComponent > $1.lastPathComponent }
        for url in files.dropFirst(maxReports) { try? FileManager.default.removeItem(at: url) }
    }

    // MARK: Sharing

    private func reportFilesLocked() -> [URL] {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: directory.path)) ?? []
        return names.filter { $0.hasPrefix("freeze") || $0.hasPrefix("apple-") }
            .map { directory.appendingPathComponent($0) }
    }

    /// Problem reports plus the recent trails, newest first, for sharing.
    func filesToShare() -> [URL] {
        queue.sync {
            let reports = reportFilesLocked().sorted { $0.lastPathComponent > $1.lastPathComponent }
            let trails = ["previous-session.txt", "trail.txt"].map { directory.appendingPathComponent($0) }
                .filter { FileManager.default.fileExists(atPath: $0.path) }
            return reports + trails
        }
    }

    /// How many freezes or crashes have been recorded.
    func problemCount() -> Int {
        queue.sync { reportFilesLocked().filter { !$0.lastPathComponent.hasPrefix("freeze-recovered") }.count }
    }

    func clear() {
        queue.async { [self] in
            for url in reportFilesLocked() { try? FileManager.default.removeItem(at: url) }
            try? FileManager.default.removeItem(at: directory.appendingPathComponent("previous-session.txt"))
            appendLocked("Problem reports cleared")
        }
    }

    // MARK: Formatting

    static var version: String {
        let info = Bundle.main.infoDictionary
        return "\(info?["CFBundleShortVersionString"] as? String ?? "?") (\(info?["CFBundleVersion"] as? String ?? "?"))"
    }

    static var deviceDescription: String {
        var system = utsname()
        uname(&system)
        let model = withUnsafeBytes(of: &system.machine) { raw in
            String(decoding: raw.prefix { $0 != 0 }, as: UTF8.self)
        }
        return "\(model), iOS \(ProcessInfo.processInfo.operatingSystemVersionString)"
    }

    private static func formatter(_ format: String) -> DateFormatter {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = format
        return formatter
    }

    private static let lineFormatter = formatter("yyyy-MM-dd HH:mm:ss.SSS")
    private static let fileFormatter = formatter("yyyyMMdd-HHmmss")

    private static func timestamp(_ date: Date) -> String { lineFormatter.string(from: date) }
    private static func fileStamp(_ date: Date) -> String { fileFormatter.string(from: date) }
}
