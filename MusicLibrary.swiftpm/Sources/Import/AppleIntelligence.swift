import Foundation
import UIKit
#if canImport(FoundationModels)
import FoundationModels
#endif

enum AppleIntelligenceStatus: Equatable {
    case available
    case unavailable(String)

    var isAvailable: Bool { self == .available }

    var message: String {
        switch self {
        case .available: return "Ready"
        case .unavailable(let reason): return reason
        }
    }
}

/// Entry point for Apple's on-device language model (Foundation Models, iOS 26+).
/// Everything here degrades gracefully on older systems or builds made with an
/// older SDK.
enum AppleIntelligence {
    /// Which devices can use Apple Intelligence, in plain words for the Pro screen.
    static let supportedDevices = "iPhone 15 Pro or later, or iPad with an M1 chip or later (or iPad mini with A17 Pro), on iOS or iPadOS 26 or later"

    enum DeviceSupport: Equatable {
        /// Ready to use now.
        case ready
        /// The device can, but Apple Intelligence needs turning on or is still downloading.
        case needsSetup(String)
        /// This device or system can't run Apple Intelligence.
        case unsupported(String)
    }

    /// Whether this device can use Apple Intelligence labelling at all, for
    /// deciding whether buying Pro for it makes sense.
    @MainActor
    static var deviceSupport: DeviceSupport {
        #if canImport(FoundationModels)
        if #available(iOS 26.0, *) {
            switch SystemLanguageModel.default.availability {
            case .available:
                return .ready
            case .unavailable(let reason):
                switch reason {
                case .deviceNotEligible:
                    return .unsupported("This \(deviceName) doesn't support Apple Intelligence, so automatic labelling won't be available on it.")
                case .appleIntelligenceNotEnabled:
                    return .needsSetup("This \(deviceName) supports Apple Intelligence. Turn it on in Settings → Apple Intelligence & Siri to use automatic labelling.")
                case .modelNotReady:
                    return .needsSetup("This \(deviceName) supports Apple Intelligence. It's still getting ready (downloading); labelling works once it's done.")
                @unknown default:
                    return .needsSetup("Apple Intelligence isn't available on this \(deviceName) right now.")
                }
            @unknown default:
                return .needsSetup("Apple Intelligence isn't available on this \(deviceName) right now.")
            }
        }
        return .unsupported("Automatic labelling needs iOS or iPadOS 26 or later. If this \(deviceName) supports Apple Intelligence, update it first.")
        #else
        return .unsupported("This copy of the app was built without Apple Intelligence support.")
        #endif
    }

    @MainActor
    private static var deviceName: String { UIDevice.current.model }

    static var status: AppleIntelligenceStatus {
        #if canImport(FoundationModels)
        if #available(iOS 26.0, *) {
            switch SystemLanguageModel.default.availability {
            case .available:
                return .available
            case .unavailable(let reason):
                switch reason {
                case .deviceNotEligible:
                    return .unavailable("This device doesn't support Apple Intelligence.")
                case .appleIntelligenceNotEnabled:
                    return .unavailable("Turn on Apple Intelligence in Settings → Apple Intelligence & Siri, then come back.")
                case .modelNotReady:
                    return .unavailable("Apple Intelligence is still getting ready (downloading). Try again a little later.")
                @unknown default:
                    return .unavailable("Apple Intelligence isn't available right now.")
                }
            @unknown default:
                return .unavailable("Apple Intelligence isn't available right now.")
            }
        }
        return .unavailable("Apple Intelligence needs iPadOS 26 or later.")
        #else
        return .unavailable("This copy of the app was built without Apple Intelligence support. Update Swift Playgrounds, then download and run the app again.")
        #endif
    }

    /// A suggester backed by the on-device model, or nil when it can't be used.
    static func makeSuggester() -> (any MetadataSuggester)? {
        #if canImport(FoundationModels)
        if #available(iOS 26.0, *), status.isAvailable {
            return AppleIntelligenceSuggester()
        }
        #endif
        return nil
    }

    /// Reads piece headings when scanning a collection, or nil when unavailable.
    static func makeHeadingReader() -> (any CollectionHeadingReader)? {
        #if canImport(FoundationModels)
        if #available(iOS 26.0, *), status.isAvailable {
            return AppleIntelligenceHeadingReader()
        }
        #endif
        return nil
    }

    static let autoLabelOnImportKey = "appleIntelligence.autoLabelOnImport"

    /// Whether new imports are labelled automatically (on by default).
    static var autoLabelOnImport: Bool {
        UserDefaults.standard.object(forKey: autoLabelOnImportKey) as? Bool ?? true
    }
}
