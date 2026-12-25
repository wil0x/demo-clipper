import Clear
import Foundation

/// Cleans a recording with Clear, on device.
///
/// The model is downloaded on first use and cached by the SDK. One is held in
/// memory and reused, so the wait happens once per launch rather than once per
/// video.
actor Enhancement {
    /// How far a clean-up has got. Loading runs to completion before enhancing
    /// starts, and the fraction restarts at 0 in each.
    enum Progress: Sendable, Equatable {
        case loading(fraction: Double)
        case enhancing(fraction: Double)
    }

    /// What one pass of Clear produced, and how fast it ran.
    struct Outcome: Sendable {
        /// The enhanced audio, 48 kHz mono WAV.
        let url: URL
        /// How long the recording is.
        let mediaSeconds: Double
        /// Wall clock spent cleaning it.
        let enhancingSeconds: Double
        /// Seconds of audio cleaned per second of wall clock.
        let realtimeFactor: Double
        /// Integrated loudness after mastering, when Clear measured it.
        let measuredLUFS: Double?
    }

    /// A folder holding the model files, or `nil` to let the SDK fetch and
    /// cache them itself.
    private let directory: URL?
    private var clear: Clear?

    init(directory: URL? = nil) {
        self.directory = directory
    }

    /// Whether the weights are already on this machine, so a warm-up can say
    /// whether it is fetching or getting them ready.
    func isDownloaded() -> Bool {
        if let directory {
            return ModelLocations.missing(ModelLocations.clearFiles, in: directory).isEmpty
        }
        return Clear.isDownloaded()
    }

    /// Loads the model without enhancing anything.
    func prepare(
        progress: @escaping @Sendable (Progress) -> Void = { _ in }
    ) async throws {
        _ = try await enhancer(progress: progress)
    }

    /// Writes a cleaned copy of `url` and returns where it landed.
    func enhance(
        _ url: URL,
        progress: @escaping @Sendable (Progress) -> Void = { _ in }
    ) async throws -> Outcome {
        let clear = try await enhancer(progress: progress)
        let output = URL.temporaryDirectory.appending(path: "clipper-clear-\(UUID().uuidString).wav")
        let result = try await clear.enhance(
            path: url.path(percentEncoded: false),
            to: output.path(percentEncoded: false)
        ) { update in
            progress(Progress(update))
        }
        return Outcome(
            url: output,
            mediaSeconds: result.durationSec,
            enhancingSeconds: result.processingSec,
            realtimeFactor: result.realtimeFactor,
            measuredLUFS: result.measuredLUFS
        )
    }

    private func enhancer(
        progress: @escaping @Sendable (Progress) -> Void
    ) async throws -> Clear {
        if let clear { return clear }
        // A directory of our own is adopted offline and prepared on first load.
        // Passing nil uses the SDK's managed cache.
        let clear = Clear(directory: directory?.path(percentEncoded: false))
        try await clear.load { update in
            switch update.phase {
            case .downloading:
                progress(.loading(fraction: update.fraction))
            case .preparing:
                progress(.loading(fraction: 1))
            }
        }
        self.clear = clear
        return clear
    }
}

extension Enhancement.Progress {
    init(_ progress: Clear.Progress) {
        self = switch progress.phase {
        case .loadingModel: .loading(fraction: progress.fraction)
        case .analyzing, .enhancing: .enhancing(fraction: progress.fraction)
        }
    }
}
