import Foundation

enum InnerTubeClientProfile: Sendable {
    case webRemix
    case visionOS01
    case visionOS102
    case iosProducer
    case ios
    case androidVR

    var clientId: String {
        switch self {
        case .webRemix: return "67"
        case .visionOS01, .visionOS102: return "101"
        case .iosProducer: return "92"
        case .ios: return "5"
        case .androidVR: return "28"
        }
    }

    var clientVersion: String {
        switch self {
        case .webRemix: return "1.20260707.12.00"
        case .visionOS01: return "0.1"
        case .visionOS102: return "1.02"
        case .iosProducer: return "0.10"
        case .ios: return "21.26.4"
        case .androidVR: return "1.60.19"
        }
    }

    /// Metrolist 2026 playback rule: VISIONOS, IOS, ANDROID_VR & IOS_PRODUCER must be unauthenticated (no Cookie/SAPISID)
    /// so YouTube serves full-speed, tokenless, non-throttled audio streams.
    var loginSupported: Bool {
        switch self {
        case .webRemix: return true
        case .visionOS01, .visionOS102, .iosProducer, .ios, .androidVR: return false
        }
    }

    var requiresVisitorData: Bool {
        switch self {
        case .visionOS01, .visionOS102: return true
        case .webRemix, .iosProducer, .ios, .androidVR: return false
        }
    }

    var baseURL: String {
        switch self {
        case .webRemix, .visionOS01, .visionOS102:
            return "https://music.youtube.com/youtubei/v1"
        case .iosProducer, .ios, .androidVR:
            return "https://www.youtube.com/youtubei/v1"
        }
    }

    var origin: String {
        switch self {
        case .webRemix, .visionOS01, .visionOS102:
            return "https://music.youtube.com"
        case .iosProducer, .ios, .androidVR:
            return "https://www.youtube.com"
        }
    }

    var userAgent: String {
        switch self {
        case .webRemix:
            return "Mozilla/5.0 (Windows NT 10.0; Win64; x64; rv:140.0) Gecko/20100101 Firefox/140.0"
        case .visionOS01:
            return "Mozilla/5.0 (Macintosh; Intel Mac OS X 14_6) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.5 Safari/605.1.15"
        case .visionOS102:
            return "Mozilla/5.0 (Macintosh; Intel Mac OS X 15_7_3) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/26.0 Safari/605.1.15"
        case .iosProducer:
            return "com.google.ios.youtubeproducer/0.10 (iPhone16,2; U; CPU iOS 18_6_2 like Mac OS X;)"
        case .ios:
            return "com.google.ios.youtube/21.26.4 (iPhone16,2; U; CPU iOS 18_3_2 like Mac OS X;)"
        case .androidVR:
            return "com.google.android.apps.youtube.vr.oculus/1.60.19 (Linux; U; Android 12L; eureka-user Build/SQ3A.220605.009.A1) gzip"
        }
    }

    func clientContext(
        hl: String = "id",
        gl: String = Locale.current.region?.identifier ?? "ID",
        visitorData: String? = nil
    ) -> [String: Any] {
        var dict: [String: Any]
        switch self {
        case .webRemix:
            dict = [
                "clientName": "WEB_REMIX",
                "clientVersion": clientVersion,
                "hl": hl,
                "gl": gl
            ]
        case .visionOS01:
            dict = [
                "clientName": "VISIONOS",
                "clientVersion": clientVersion,
                "osName": "VISION_OS",
                "osVersion": "1.3",
                "deviceMake": "Apple",
                "deviceModel": "RealityDevice14,1",
                "platform": "MOBILE",
                "hl": hl,
                "gl": gl
            ]
        case .visionOS102:
            dict = [
                "clientName": "VISIONOS",
                "clientVersion": clientVersion,
                "osName": "visionOS",
                "osVersion": "26.5.23O471",
                "deviceMake": "Apple",
                "deviceModel": "RealityDevice17,1",
                "hl": hl,
                "gl": gl
            ]
        case .iosProducer:
            dict = [
                "clientName": "IOS_PRODUCER",
                "clientVersion": clientVersion,
                "osName": "iPhone",
                "osVersion": "18.6.2.22G100",
                "deviceMake": "Apple",
                "deviceModel": "iPhone16,2",
                "hl": hl,
                "gl": gl
            ]
        case .ios:
            dict = [
                "clientName": "IOS",
                "clientVersion": clientVersion,
                "deviceMake": "Apple",
                "deviceModel": "iPhone16,2",
                "osName": "iPhone",
                "osVersion": "18.3.2.22D82",
                "hl": hl,
                "gl": gl
            ]
        case .androidVR:
            dict = [
                "clientName": "ANDROID_VR",
                "clientVersion": clientVersion,
                "deviceMake": "Oculus",
                "deviceModel": "Quest 3",
                "osName": "Android",
                "osVersion": "12L",
                "hl": hl,
                "gl": gl
            ]
        }
        if let visitorData, !visitorData.isEmpty {
            dict["visitorData"] = visitorData
        }
        return dict
    }

    func defaultHeaders(session: YTMusicSession?, visitorData: String? = nil) -> [String: String] {
        var headers: [String: String] = [
            "Content-Type": "application/json",
            "User-Agent": userAgent,
            "X-YouTube-Client-Name": clientId,
            "X-YouTube-Client-Version": clientVersion,
            "Accept-Language": "id-ID,id;q=0.9,en-US;q=0.8,en;q=0.7"
        ]

        if self == .webRemix {
            headers["Origin"] = origin
            headers["Referer"] = "\(origin)/"
        }

        if let visitorData, !visitorData.isEmpty {
            headers["X-Goog-Visitor-Id"] = visitorData
        }

        if loginSupported, let session, let sapisid = session.sapisid {
            headers["Authorization"] = SAPISIDHasher.authorizationHeader(
                sapisid: sapisid,
                origin: origin
            )
            headers["Cookie"] = session.cookieHeaderValue
            headers["X-Goog-AuthUser"] = "0"
            headers["X-Origin"] = origin
        }

        return headers
    }
}
