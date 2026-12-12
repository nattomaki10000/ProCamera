import UIKit

enum CaptureFormat: String, CaseIterable, Identifiable {
    case jpeg
    case raw
    case proRaw

    var id: String { rawValue }

    var label: String {
        switch self {
        case .jpeg: return "JPEG"
        case .raw: return "RAW"
        case .proRaw: return "ProRAW"
        }
    }
}

/// 撮影直後のデータ。スタンプは焼き込まず、元画像とメタデータを分けて保持する。
struct CapturedPhotoData: Identifiable {
    let id = UUID()
    /// プレビューとスタンプ焼き込みに使う画像（JPEG または DNG のプレビュー）。
    let rawImage: UIImage
    /// RAW / ProRAW 撮影時の DNG データ。JPEG 撮影時は nil。
    var dngData: Data? = nil
    var format: CaptureFormat = .jpeg
    let timestamp: Date
    let shutterSpeedText: String
    let isoText: String
    let lensText: String
}

enum StampStyle: String, CaseIterable, Identifiable {
    case classic
    case mono

    var id: String { rawValue }

    var label: String {
        switch self {
        case .classic: return "クラシック"
        case .mono: return "モノ"
        }
    }
}

enum StampPosition: String, CaseIterable, Identifiable {
    case bottomRight
    case bottomLeft

    var id: String { rawValue }

    var label: String {
        switch self {
        case .bottomRight: return "右下"
        case .bottomLeft: return "左下"
        }
    }
}

struct StampSettings {
    var isEnabled = true
    var style: StampStyle = .classic
    var position: StampPosition = .bottomRight
    var showsDate = true
    var showsShutterSpeed = true
    var showsISO = true
    var showsLens = false

    /// プレビューのオーバーレイと、書き出し時の焼き込みで共通に使う行データ。
    func lines(for photo: CapturedPhotoData) -> [String] {
        var result: [String] = []

        if showsDate {
            let formatter = DateFormatter()
            formatter.locale = Locale(identifier: "ja_JP")
            formatter.dateFormat = "yyyy/MM/dd  HH:mm:ss"
            result.append(formatter.string(from: photo.timestamp))
        }

        var details: [String] = []
        if showsShutterSpeed { details.append(photo.shutterSpeedText) }
        if showsISO { details.append(photo.isoText) }
        if showsLens { details.append(photo.lensText) }
        if !details.isEmpty {
            result.append(details.joined(separator: "   "))
        }

        return result
    }
}

enum GridMode: String, CaseIterable, Identifiable {
    case off
    case thirds
    case golden

    var id: String { rawValue }

    var label: String {
        switch self {
        case .off: return "グリッドなし"
        case .thirds: return "三分割"
        case .golden: return "黄金比"
        }
    }

    /// 画面を分割する位置（0.0〜1.0）。
    var fractions: [CGFloat] {
        switch self {
        case .off: return []
        case .thirds: return [1.0 / 3.0, 2.0 / 3.0]
        case .golden: return [0.382, 0.618]
        }
    }
}

enum ExposureFormat {
    static func shutterSpeedText(seconds: Double) -> String {
        if seconds >= 0.95 {
            return seconds >= 1.95 ? String(format: "%.0fs", seconds) : "1s"
        }
        if seconds >= 0.45 { return "1/2s" }
        if seconds >= 0.22 { return "1/4s" }
        let denominator = Int((1.0 / seconds).rounded())
        return "1/\(denominator)s"
    }

    static func isoText(_ iso: Float) -> String {
        "ISO \(Int(iso.rounded()))"
    }
}
