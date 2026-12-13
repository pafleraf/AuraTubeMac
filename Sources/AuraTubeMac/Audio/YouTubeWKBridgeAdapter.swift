import AppKit
import Foundation
import SwiftUI
import WebKit
import AuraTubeCore

/// Hidden WKWebView adapter implementing `AudioPlaybackAdapter` via the official YouTube IFrame Player API.
@MainActor
final class YouTubeWKBridgeAdapter: NSObject, AudioPlaybackAdapter {
    let kind: PlaybackAdapterKind = .youtubeWebBridge
    private(set) var state: AdapterPlaybackState = .idle

    var onStateChange: ((AdapterPlaybackState) -> Void)?
    var onProgress: ((PlaybackProgress) -> Void)?
    var onQualityChange: ((AudioQualityEstimate) -> Void)?

    let webView: WKWebView

    private let offscreenHostWindow: NSWindow
    private let server: LocalLoopbackBridgeServer
    private var bridgeURL: URL?
    private var isBridgeLoaded = false
    private var isPlayerReady = false

    private var desiredVideoId: String = ""
    private var loadedVideoId: String = ""
    private var desiredPlaying: Bool = false
    private var pendingStartSeconds: TimeInterval = 0
    private var desiredRate: Double = 1.0
    private var desiredVolume: Double = 1.0
    private var desiredMuted: Bool = false

    override init() {
        self.server = LocalLoopbackBridgeServer(html: Self.bridgeHTML)

        let config = WKWebViewConfiguration()
        config.mediaTypesRequiringUserActionForPlayback = []
        config.allowsAirPlayForMediaPlayback = false

        let userContent = WKUserContentController()
        config.userContentController = userContent

        let webView = WKWebView(frame: NSRect(x: 0, y: 0, width: 1, height: 1), configuration: config)
        webView.setValue(false, forKey: "drawsBackground")
        self.webView = webView

        // Permanent offscreen host window keeps WKWebView alive even if the user closes the main window (⌘W)
        let hostWindow = NSWindow(
            contentRect: NSRect(x: -10_000, y: -10_000, width: 1, height: 1),
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )
        hostWindow.isReleasedWhenClosed = false
        hostWindow.alphaValue = 0.0
        hostWindow.ignoresMouseEvents = true
        hostWindow.collectionBehavior = [.transient, .ignoresCycle]
        hostWindow.contentView = webView
        self.offscreenHostWindow = hostWindow

        super.init()

        let proxy = WeakScriptMessageHandler(target: self)
        userContent.add(proxy, name: "auratubeBridge")
        webView.navigationDelegate = self
    }

    deinit {
        server.stop()
    }

    func prepareIfNeeded() async {
        guard !isBridgeLoaded else { return }
        do {
            let url = try await server.start()
            bridgeURL = url
            isBridgeLoaded = true
            webView.load(URLRequest(url: url))
        } catch {
            updateState(.failed("No se pudo iniciar el puente de YouTube: \(error.localizedDescription)"))
        }
    }

    func load(sourceIdentifier: String, startAt seconds: TimeInterval, autoPlay: Bool) async throws {
        await prepareIfNeeded()
        desiredVideoId = sourceIdentifier
        pendingStartSeconds = max(0, seconds)
        desiredPlaying = autoPlay
        updateState(.loading)

        if isPlayerReady {
            syncDesiredVideoToJS(forceReload: true)
        }
    }

    func play() async {
        await prepareIfNeeded()
        desiredPlaying = true
        guard isPlayerReady else { return }
        if loadedVideoId != desiredVideoId, !desiredVideoId.isEmpty {
            syncDesiredVideoToJS(forceReload: true)
        } else {
            evaluateJS("window.AuraTubeBridge && window.AuraTubeBridge.play();")
        }
    }

    func pause() async {
        desiredPlaying = false
        guard isPlayerReady else { return }
        evaluateJS("window.AuraTubeBridge && window.AuraTubeBridge.pause();")
    }

    func stop() async {
        desiredPlaying = false
        guard isPlayerReady else {
            updateState(.idle)
            return
        }
        evaluateJS("window.AuraTubeBridge && window.AuraTubeBridge.stop();")
        updateState(.idle)
    }

    func seek(to seconds: TimeInterval) async {
        let clamped = max(0, seconds)
        pendingStartSeconds = clamped
        guard isPlayerReady else { return }
        if loadedVideoId != desiredVideoId, !desiredVideoId.isEmpty {
            syncDesiredVideoToJS(forceReload: true)
        } else {
            evaluateJS("window.AuraTubeBridge && window.AuraTubeBridge.seekTo(\(clamped));")
        }
    }

    func setPlaybackRate(_ rate: Double) async {
        desiredRate = rate
        guard isPlayerReady else { return }
        evaluateJS("window.AuraTubeBridge && window.AuraTubeBridge.setRate(\(rate));")
    }

    func setVolume(_ volume: Double) async {
        desiredVolume = max(0, min(1, volume))
        guard isPlayerReady else { return }
        let pct = Int((desiredVolume * 100.0).rounded())
        evaluateJS("window.AuraTubeBridge && window.AuraTubeBridge.setVolume(\(pct));")
    }

    func setMuted(_ muted: Bool) async {
        desiredMuted = muted
        guard isPlayerReady else { return }
        evaluateJS("window.AuraTubeBridge && window.AuraTubeBridge.setMuted(\(muted ? "true" : "false"));")
    }

    // MARK: - Bridge Sync

    private func syncDesiredVideoToJS(forceReload: Bool) {
        guard isPlayerReady, !desiredVideoId.isEmpty else { return }
        let escapedID = desiredVideoId.replacingOccurrences(of: "'", with: "")
        let needsSwitch = forceReload || loadedVideoId != desiredVideoId
        if needsSwitch {
            let startSec = pendingStartSeconds
            pendingStartSeconds = 0
            loadedVideoId = desiredVideoId
            let autoFlag = desiredPlaying ? "true" : "false"
            evaluateJS("window.AuraTubeBridge && window.AuraTubeBridge.loadVideo('\(escapedID)', \(startSec), \(autoFlag));")
            applyAudioParametersToJS()
        } else if desiredPlaying {
            evaluateJS("window.AuraTubeBridge && window.AuraTubeBridge.play();")
        } else {
            evaluateJS("window.AuraTubeBridge && window.AuraTubeBridge.pause();")
        }
    }

    private func applyAudioParametersToJS() {
        let pct = Int((desiredVolume * 100.0).rounded())
        evaluateJS("""
        if (window.AuraTubeBridge) {
          window.AuraTubeBridge.setVolume(\(pct));
          window.AuraTubeBridge.setMuted(\(desiredMuted ? "true" : "false"));
          window.AuraTubeBridge.setRate(\(desiredRate));
        }
        """)
    }

    private func evaluateJS(_ script: String) {
        webView.evaluateJavaScript(script, completionHandler: nil)
    }

    private func updateState(_ next: AdapterPlaybackState) {
        state = next
        onStateChange?(next)
    }

    fileprivate func handleBridgeMessage(_ body: Any) {
        guard let dict = body as? [String: Any],
              let type = dict["type"] as? String else {
            return
        }

        switch type {
        case "ready":
            isPlayerReady = true
            applyAudioParametersToJS()
            if !desiredVideoId.isEmpty {
                syncDesiredVideoToJS(forceReload: true)
            }

        case "stateChange":
            let code = (dict["state"] as? NSNumber)?.intValue ?? -1
            let current = (dict["currentTime"] as? NSNumber)?.doubleValue ?? 0
            let duration = (dict["duration"] as? NSNumber)?.doubleValue ?? 0
            if duration > 0 {
                onProgress?(PlaybackProgress(currentTime: current, duration: duration))
            }
            if let rawQ = dict["quality"] as? String, !rawQ.isEmpty {
                onQualityChange?(AudioQualityEstimate.fromYouTubeQuality(rawQ))
            }

            switch code {
            case 1: // PLAYING
                if !desiredPlaying {
                    evaluateJS("window.AuraTubeBridge && window.AuraTubeBridge.pause();")
                    return
                }
                updateState(.playing)
            case 2: // PAUSED
                updateState(.paused)
            case 3: // BUFFERING
                updateState(.loading)
            case 0: // ENDED
                desiredPlaying = false
                updateState(.ended)
            case 5: // CUED
                updateState(.paused)
            default:
                break
            }

        case "progress":
            let current = (dict["currentTime"] as? NSNumber)?.doubleValue ?? 0
            let duration = (dict["duration"] as? NSNumber)?.doubleValue ?? 0
            onProgress?(PlaybackProgress(currentTime: current, duration: duration))
            if let rawQ = dict["quality"] as? String, !rawQ.isEmpty {
                onQualityChange?(AudioQualityEstimate.fromYouTubeQuality(rawQ))
            }

        case "quality":
            if let rawQ = dict["quality"] as? String {
                onQualityChange?(AudioQualityEstimate.fromYouTubeQuality(rawQ))
            }

        case "error":
            let errorCode = (dict["code"] as? NSNumber)?.intValue ?? -1
            let message: String
            switch errorCode {
            case 101, 150, 152, 153:
                message = "El propietario de este vídeo no permite reproducción incrustada (código \(errorCode))."
            case 100:
                message = "Vídeo no encontrado o eliminado en YouTube (código 100)."
            case 2:
                message = "Identificador de vídeo de YouTube no válido (código 2)."
            default:
                message = "Error al reproducir el audio de YouTube (código \(errorCode))."
            }
            desiredPlaying = false
            updateState(.failed(message))

        default:
            break
        }
    }

    private static let bridgeHTML = """
    <!DOCTYPE html>
    <html lang="es">
    <head>
      <meta charset="utf-8" />
      <meta name="viewport" content="width=device-width, initial-scale=1" />
      <title>AuraTube Audio Bridge</title>
      <style>
        html, body, #player { margin: 0; padding: 0; width: 1px; height: 1px; overflow: hidden; background: transparent; }
      </style>
    </head>
    <body>
      <div id="player"></div>
      <script>
        (function() {
          var player = null;
          var ready = false;
          var pollTimer = null;

          function post(payload) {
            try {
              if (window.webkit && window.webkit.messageHandlers && window.webkit.messageHandlers.auratubeBridge) {
                window.webkit.messageHandlers.auratubeBridge.postMessage(payload);
              }
            } catch (e) {}
          }

          function startPolling() {
            if (pollTimer) return;
            pollTimer = setInterval(function() {
              if (!player || !ready) return;
              try {
                if (player.getPlayerState && player.getPlayerState() === 1) {
                  post({
                    type: 'progress',
                    currentTime: player.getCurrentTime ? player.getCurrentTime() : 0,
                    duration: player.getDuration ? player.getDuration() : 0,
                    quality: player.getPlaybackQuality ? player.getPlaybackQuality() : ''
                  });
                }
              } catch (e) {}
            }, 500);
          }

          window.AuraTubeBridge = {
            loadVideo: function(videoId, startSeconds, autoPlay) {
              if (!player || !ready) return;
              try {
                if (autoPlay) {
                  player.loadVideoById({ videoId: videoId, startSeconds: startSeconds || 0 });
                } else {
                  player.cueVideoById({ videoId: videoId, startSeconds: startSeconds || 0 });
                }
              } catch (e) {}
            },
            play: function() {
              if (player && ready) { try { player.playVideo(); } catch (e) {} }
            },
            pause: function() {
              if (player && ready) { try { player.pauseVideo(); } catch (e) {} }
            },
            stop: function() {
              if (player && ready) { try { player.stopVideo(); } catch (e) {} }
            },
            seekTo: function(sec) {
              if (player && ready) { try { player.seekTo(sec, true); } catch (e) {} }
            },
            setRate: function(rate) {
              if (player && ready) { try { player.setPlaybackRate(rate); } catch (e) {} }
            },
            setVolume: function(pct) {
              if (player && ready) { try { player.setVolume(pct); } catch (e) {} }
            },
            setMuted: function(muted) {
              if (!player || !ready) return;
              try {
                if (muted) player.mute();
                else player.unMute();
              } catch (e) {}
            }
          };

          window.onYouTubeIframeAPIReady = function() {
            player = new YT.Player('player', {
              width: 1,
              height: 1,
              playerVars: {
                autoplay: 0,
                controls: 0,
                disablekb: 1,
                fs: 0,
                modestbranding: 1,
                playsinline: 1,
                rel: 0,
                origin: window.location.origin
              },
              events: {
                onReady: function() {
                  ready = true;
                  startPolling();
                  post({ type: 'ready' });
                },
                onStateChange: function(e) {
                  post({
                    type: 'stateChange',
                    state: e.data,
                    currentTime: (e.target && e.target.getCurrentTime) ? e.target.getCurrentTime() : 0,
                    duration: (e.target && e.target.getDuration) ? e.target.getDuration() : 0,
                    quality: (e.target && e.target.getPlaybackQuality) ? e.target.getPlaybackQuality() : ''
                  });
                },
                onPlaybackQualityChange: function(e) {
                  post({ type: 'quality', quality: e.data || '' });
                },
                onError: function(e) {
                  post({ type: 'error', code: e.data });
                }
              }
            });
          };

          var tag = document.createElement('script');
          tag.src = 'https://www.youtube.com/iframe_api';
          tag.async = true;
          document.head.appendChild(tag);
        })();
      </script>
    </body>
    </html>
    """
}

extension YouTubeWKBridgeAdapter: WKNavigationDelegate {}

private final class WeakScriptMessageHandler: NSObject, WKScriptMessageHandler {
    weak var target: YouTubeWKBridgeAdapter?

    init(target: YouTubeWKBridgeAdapter) {
        self.target = target
    }

    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
        target?.handleBridgeMessage(message.body)
    }
}

/// Invisible 1x1 SwiftUI host that keeps the WKWebView attached to the macOS window hierarchy
/// so WebKit audio playback continues uninterrupted in the background.
struct YouTubeBridgeHostView: NSViewRepresentable {
    let adapter: YouTubeWKBridgeAdapter

    func makeNSView(context: Context) -> WKWebView {
        adapter.webView
    }

    func updateNSView(_ nsView: WKWebView, context: Context) {}
}
