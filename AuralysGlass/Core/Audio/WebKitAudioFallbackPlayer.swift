import Foundation
import UIKit
import WebKit

private final class WeakScriptMessageProxy: NSObject, WKScriptMessageHandler {
    weak var target: WKScriptMessageHandler?

    init(target: WKScriptMessageHandler) {
        self.target = target
    }

    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
        target?.userContentController(userContentController, didReceive: message)
    }
}

/// Last-resort hidden WKWebView audio bridge for strictly age-restricted or account-private
/// YouTube Music tracks that reject anonymous InnerTube clients.
/// Shares `WKWebsiteDataStore.default()` (the user's real Google cookies) and auto-skips ads.
@MainActor
final class WebKitAudioFallbackPlayer: NSObject, WKScriptMessageHandler, WKNavigationDelegate {
    var onTimeUpdate: ((Double, Double, Bool) -> Void)?
    var onEnded: (() -> Void)?
    var onReady: (() -> Void)?
    var onFailure: ((String) -> Void)?

    private var webView: WKWebView?
    private var activeVideoId: String?
    private var desiredRate: Float = 1.0
    private var hasReportedReady = false

    func play(videoId: String, playbackRate: Float) {
        let safeID = videoId.filter { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "_" || $0 == "-") }
        guard safeID.count >= 6 && safeID.count <= 24 else {
            onFailure?("ID lagu tidak valid.")
            return
        }

        stop()
        activeVideoId = safeID
        desiredRate = (playbackRate.isFinite && playbackRate > 0) ? min(max(playbackRate, 0.5), 2.0) : 1.0
        hasReportedReady = false

        let wv = makeWebView()
        attachHidden(wv)
        self.webView = wv

        if let url = URL(string: "https://music.youtube.com/watch?v=\(safeID)") {
            var request = URLRequest(url: url)
            request.setValue(InnerTubeClientProfile.webRemix.userAgent, forHTTPHeaderField: "User-Agent")
            wv.load(request)
        }
    }

    func pause() {
        webView?.evaluateJavaScript("window.__auroraBridge && window.__auroraBridge.pause();", completionHandler: nil)
    }

    func resume() {
        webView?.evaluateJavaScript("window.__auroraBridge && window.__auroraBridge.play(\(desiredRate));", completionHandler: nil)
    }

    func seek(to seconds: Double, resume: Bool = true) {
        guard seconds.isFinite && seconds >= 0 else { return }
        let resumeFlag = resume ? "true" : "false"
        webView?.evaluateJavaScript("window.__auroraBridge && window.__auroraBridge.seek(\(seconds), \(resumeFlag));", completionHandler: nil)
    }

    func setRate(_ rate: Float) {
        guard rate.isFinite && rate > 0 else { return }
        let clamped = min(max(rate, 0.5), 2.0)
        desiredRate = clamped
        webView?.evaluateJavaScript("window.__auroraBridge && window.__auroraBridge.setRate(\(clamped));", completionHandler: nil)
    }

    func stop() {
        activeVideoId = nil
        hasReportedReady = false
        if let wv = webView {
            wv.stopLoading()
            wv.configuration.userContentController.removeAllUserScripts()
            wv.configuration.userContentController.removeScriptMessageHandler(forName: "auroraAudio")
            wv.loadHTMLString("", baseURL: nil)
            wv.removeFromSuperview()
        }
        webView = nil
    }

    // MARK: - WKWebView Setup

    private func makeWebView() -> WKWebView {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .default()
        config.allowsInlineMediaPlayback = true
        config.mediaTypesRequiringUserActionForPlayback = []
        config.allowsAirPlayForMediaPlayback = true

        let controller = WKUserContentController()
        let proxy = WeakScriptMessageProxy(target: self)
        controller.add(proxy, name: "auroraAudio")

        let scriptSource = """
        (function() {
          if (window.__auroraInstalled) return;
          window.__auroraInstalled = true;
          var targetRate = \(desiredRate);
          var lastEnded = false;
          var userPaused = false;

          function mediaEl() {
            return document.querySelector('video') || document.querySelector('audio');
          }

          function skipAnyAd() {
            var skipBtn = document.querySelector('.ytp-ad-skip-button, .ytp-ad-skip-button-modern, .ytp-skip-ad-button');
            if (skipBtn) skipBtn.click();
            var adShowing = document.querySelector('.ad-showing, .ad-interrupting');
            var m = mediaEl();
            if (adShowing && m && isFinite(m.duration) && m.duration > 0) {
              m.muted = true;
              m.currentTime = Math.max(0, m.duration - 0.1);
            } else if (m && m.muted) {
              m.muted = false;
            }
          }

          window.__auroraBridge = {
            play: function(rate) {
              if (rate) targetRate = rate;
              lastEnded = false;
              userPaused = false;
              var m = mediaEl();
              if (m) {
                m.playbackRate = targetRate;
                m.play().catch(function(){});
              }
            },
            pause: function() {
              userPaused = true;
              var m = mediaEl();
              if (m) m.pause();
            },
            seek: function(sec, shouldResume) {
              lastEnded = false;
              userPaused = !shouldResume;
              var m = mediaEl();
              if (m && isFinite(sec)) {
                m.currentTime = sec;
                if (shouldResume) {
                  m.playbackRate = targetRate;
                  m.play().catch(function(){});
                }
              }
            },
            setRate: function(rate) {
              targetRate = rate || 1.0;
              var m = mediaEl();
              if (m) m.playbackRate = targetRate;
            }
          };

          setInterval(function() {
            skipAnyAd();
            var m = mediaEl();
            if (!m) return;
            if (!userPaused && m.paused && m.readyState >= 2 && m.currentTime === 0 && !lastEnded) {
              m.playbackRate = targetRate;
              m.play().catch(function(){});
            }
            var cur = isFinite(m.currentTime) ? m.currentTime : 0;
            var dur = isFinite(m.duration) ? m.duration : 0;
            var playing = !userPaused && !m.ended && !m.paused && m.readyState >= 2;
            if (window.webkit && window.webkit.messageHandlers && window.webkit.messageHandlers.auroraAudio) {
              window.webkit.messageHandlers.auroraAudio.postMessage({
                type: 'tick',
                currentTime: cur,
                duration: dur,
                playing: playing
              });
              if (m.ended && !lastEnded && dur > 5) {
                lastEnded = true;
                window.webkit.messageHandlers.auroraAudio.postMessage({ type: 'ended' });
              }
            }
          }, 450);
        })();
        """

        let userScript = WKUserScript(source: scriptSource, injectionTime: .atDocumentEnd, forMainFrameOnly: true)
        controller.addUserScript(userScript)
        config.userContentController = controller

        let wv = WKWebView(frame: CGRect(x: -4, y: -4, width: 2, height: 2), configuration: config)
        wv.isOpaque = false
        wv.alpha = 0.01
        wv.isUserInteractionEnabled = false
        wv.navigationDelegate = self
        wv.customUserAgent = InnerTubeClientProfile.webRemix.userAgent
        return wv
    }

    private func attachHidden(_ wv: WKWebView) {
        let keyWindow = UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .flatMap(\.windows)
            .first(where: \.isKeyWindow)
        keyWindow?.addSubview(wv)
    }

    // MARK: - WKScriptMessageHandler

    nonisolated func userContentController(
        _ userContentController: WKUserContentController,
        didReceive message: WKScriptMessage
    ) {
        MainActor.assumeIsolated {
            guard let dict = message.body as? [String: Any],
                  let type = dict["type"] as? String else { return }
            let cur = dict["currentTime"] as? Double ?? 0
            let dur = dict["duration"] as? Double ?? 0
            let playing = dict["playing"] as? Bool ?? false
            guard self.activeVideoId != nil else { return }
            if type == "ended" {
                self.onEnded?()
            } else if type == "tick" {
                if !self.hasReportedReady && (playing || dur > 0) {
                    self.hasReportedReady = true
                    self.onReady?()
                }
                self.onTimeUpdate?(cur, dur, playing)
            }
        }
    }

    nonisolated func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        let msg = error.localizedDescription
        Task { @MainActor [weak self] in
            guard let self, self.activeVideoId != nil, !self.hasReportedReady else { return }
            self.onFailure?(msg)
        }
    }

    nonisolated func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        let msg = error.localizedDescription
        Task { @MainActor [weak self] in
            guard let self, self.activeVideoId != nil, !self.hasReportedReady else { return }
            self.onFailure?(msg)
        }
    }
}
