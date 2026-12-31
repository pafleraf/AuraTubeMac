import Foundation

/// Identifies which playback adapter handles a given audio source.
public enum PlaybackAdapterKind: String, Codable, Sendable, Equatable {
    case youtubeNativeAVPlayer = "youtube-native-avplayer"
    case youtubeWebBridge = "youtube-web-bridge"
    case directHTTPStream = "direct-http-stream"
    case localVgm = "local-vgm"
}

/// Real-time playback state emitted by any concrete playback adapter.
public enum AdapterPlaybackState: Sendable, Equatable {
    case idle
    case loading
    case playing
    case paused
    case ended
    case failed(String)
}

/// Progress snapshot reported by an active playback adapter.
public struct PlaybackProgress: Sendable, Equatable {
    public let currentTime: TimeInterval
    public let duration: TimeInterval

    public init(currentTime: TimeInterval, duration: TimeInterval) {
        self.currentTime = max(0, currentTime)
        self.duration = max(0, duration)
    }
}

/// Extensible seam separating playback orchestration from concrete audio backends
/// (e.g., WKWebView YouTube IFrame bridge, local VGM AVAudioEngine, or future AVPlayer adapters).
@MainActor
public protocol AudioPlaybackAdapter: AnyObject {
    var kind: PlaybackAdapterKind { get }
    var state: AdapterPlaybackState { get }
    var onStateChange: ((AdapterPlaybackState) -> Void)? { get set }
    var onProgress: ((PlaybackProgress) -> Void)? { get set }

    func load(sourceIdentifier: String, startAt seconds: TimeInterval, autoPlay: Bool) async throws
    func play() async
    func pause() async
    func stop() async
    func seek(to seconds: TimeInterval) async
    func setPlaybackRate(_ rate: Double) async
    func setVolume(_ volume: Double) async
    func setMuted(_ muted: Bool) async
}
