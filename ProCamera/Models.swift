import Combine
import SwiftUI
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

/// タイムスタンプのフォント。設定画面で切り替える。
enum StampFont: String, CaseIterable, Identifiable {
    case monospaced
    case rounded
    case serif
    case sans

    var id: String { rawValue }

    var label: String {
        switch self {
        case .monospaced: return "等幅"
        case .rounded: return "丸ゴシック"
        case .serif: return "セリフ"
        case .sans: return "ゴシック"
        }
    }

    var swiftUIDesign: Font.Design {
        switch self {
        case .monospaced: return .monospaced
        case .rounded: return .rounded
        case .serif: return .serif
        case .sans: return .default
        }
    }

    func uiFont(ofSize size: CGFloat, weight: UIFont.Weight = .semibold) -> UIFont {
        let base = UIFont.systemFont(ofSize: size, weight: weight)
        let design: UIFontDescriptor.SystemDesign
        switch self {
        case .monospaced: design = .monospaced
        case .rounded: design = .rounded
        case .serif: design = .serif
        case .sans: design = .default
        }
        guard let descriptor = base.fontDescriptor.withDesign(design) else { return base }
        return UIFont(descriptor: descriptor, size: size)
    }
}

/// ユーザーが入力した形式（例: YYYY/MM/DD hh:mm:ss）で日時を整形する。
/// YYYY=年、MM=月、DD=日、HH=時(24時間)、hh=時(12時間)、mm=分、ss=秒。
enum StampFormatFormatter {
    static let defaultPattern = "YYYY/MM/DD HH:mm:ss"

    static let presets = [
        "YYYY/MM/DD HH:mm:ss",
        "YYYY-MM-DD HH:mm",
        "MM/DD/YYYY hh:mm:ss",
        "YYYY年M月D日 HH:mm",
        "YYYY/MM/DD",
        "HH:mm:ss"
    ]

    static func string(from date: Date, pattern: String) -> String {
        let trimmed = pattern.trimmingCharacters(in: .whitespacesAndNewlines)
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "ja_JP")
        formatter.dateFormat = dateFormatterPattern(
            from: trimmed.isEmpty ? defaultPattern : trimmed)
        return formatter.string(from: date)
    }

    /// YYYY / DD のような分かりやすい表記を DateFormatter の表記へ変換する。
    /// （DateFormatter で YYYY は週年、DD は年間通算日になってしまうため）
    private static func dateFormatterPattern(from pattern: String) -> String {
        let tokens: [(String, String)] = [
            ("YYYY", "yyyy"), ("yyyy", "yyyy"),
            ("YY", "yy"), ("yy", "yy"),
            ("MM", "MM"), ("M", "M"),
            ("DD", "dd"), ("dd", "dd"), ("D", "d"), ("d", "d"),
            ("HH", "HH"), ("H", "H"),
            ("hh", "hh"), ("h", "h"),
            ("mm", "mm"), ("m", "m"),
            ("ss", "ss"), ("s", "s")
        ]
        var result = ""
        var index = pattern.startIndex
        while index < pattern.endIndex {
            // '...' で囲まれた部分はそのまま文字として出す。
            if pattern[index] == "'" {
                if let closing = pattern[index...].dropFirst().firstIndex(of: "'") {
                    result += pattern[index...closing]
                    index = pattern.index(after: closing)
                    continue
                }
            }
            var matched = false
            for (token, replacement) in tokens {
                if pattern[index...].hasPrefix(token) {
                    result += replacement
                    index = pattern.index(index, offsetBy: token.count)
                    matched = true
                    break
                }
            }
            if !matched {
                result.append(pattern[index])
                index = pattern.index(after: index)
            }
        }
        return result
    }
}

extension Color {
    init(hex: String) {
        var value: UInt64 = 0
        Scanner(string: hex.trimmingCharacters(in: CharacterSet(charactersIn: "#")))
            .scanHexInt64(&value)
        self.init(
            red: Double((value >> 16) & 0xFF) / 255,
            green: Double((value >> 8) & 0xFF) / 255,
            blue: Double(value & 0xFF) / 255
        )
    }

    var hexString: String {
        var red: CGFloat = 0, green: CGFloat = 0, blue: CGFloat = 0, alpha: CGFloat = 0
        UIColor(self).getRed(&red, green: &green, blue: &blue, alpha: &alpha)
        return String(format: "%02X%02X%02X",
                      Int((red * 255).rounded()),
                      Int((green * 255).rounded()),
                      Int((blue * 255).rounded()))
    }
}

/// 写真の保存先。
enum SaveDestination: String, CaseIterable, Identifiable {
    case cameraRoll
    case inApp

    var id: String { rawValue }

    var label: String {
        switch self {
        case .cameraRoll: return "カメラロール"
        case .inApp: return "アプリ内"
        }
    }
}

/// 撮影比率（縦持ち基準の幅:高さ）。フルはセンサーそのまま。
enum PhotoAspectRatio: String, CaseIterable, Identifiable {
    case full
    case ratio3x4
    case square
    case ratio9x16

    var id: String { rawValue }

    var label: String {
        switch self {
        case .full: return "フル"
        case .ratio3x4: return "3:4"
        case .square: return "1:1"
        case .ratio9x16: return "9:16"
        }
    }

    /// 幅/高さ。フルは nil（クロップしない）。
    var widthOverHeight: CGFloat? {
        switch self {
        case .full: return nil
        case .ratio3x4: return 3.0 / 4.0
        case .square: return 1.0
        case .ratio9x16: return 9.0 / 16.0
        }
    }
}

/// アプリ設定。UserDefaults に保存され、次回起動時も保持される。
final class SettingsStore: ObservableObject {
    private enum Key {
        static let silentShutter = "procamera.silentShutter"
        static let previewAfterCapture = "procamera.previewAfterCapture"
        static let saveDestination = "procamera.saveDestination"
        static let stampDateFormat = "procamera.stampDateFormat"  // 旧プリセット形式
        static let stampFormatPattern = "procamera.stampFormatPattern"
        static let accentColor = "procamera.accentColor"
        static let timestampColor = "procamera.timestampColor"
        static let timestampFont = "procamera.timestampFont"
        static let aspectRatio = "procamera.aspectRatio"
    }

    static let defaultColorHex = "FF8C1A"  // クラシックなオレンジ

    /// 無音シャッター。デフォルトは ON。
    @Published var isSilentShutterEnabled: Bool {
        didSet { UserDefaults.standard.set(isSilentShutterEnabled, forKey: Key.silentShutter) }
    }

    /// 撮影後にプレビュー画面を表示するか。デフォルトは ON。
    @Published var previewAfterCapture: Bool {
        didSet { UserDefaults.standard.set(previewAfterCapture, forKey: Key.previewAfterCapture) }
    }

    /// 写真の保存先（カメラロール / アプリ内）。
    @Published var saveDestination: SaveDestination {
        didSet { UserDefaults.standard.set(saveDestination.rawValue, forKey: Key.saveDestination) }
    }

    /// 撮影比率。デフォルトはフル。
    @Published var aspectRatio: PhotoAspectRatio {
        didSet { UserDefaults.standard.set(aspectRatio.rawValue, forKey: Key.aspectRatio) }
    }

    /// アプリ全体のアクセントカラー。
    @Published var accentColor: Color {
        didSet { UserDefaults.standard.set(accentColor.hexString, forKey: Key.accentColor) }
    }

    /// タイムスタンプのカラー。
    @Published var timestampColor: Color {
        didSet { UserDefaults.standard.set(timestampColor.hexString, forKey: Key.timestampColor) }
    }

    /// タイムスタンプのフォント。
    @Published var timestampFont: StampFont {
        didSet { UserDefaults.standard.set(timestampFont.rawValue, forKey: Key.timestampFont) }
    }

    /// タイムスタンプの形式（自由入力。例: YYYY/MM/DD hh:mm:ss）。
    @Published var stampFormatPattern: String {
        didSet { UserDefaults.standard.set(stampFormatPattern, forKey: Key.stampFormatPattern) }
    }

    init() {
        let defaults = UserDefaults.standard
        // 未設定（初回起動）なら無音 ON。
        isSilentShutterEnabled = defaults.object(forKey: Key.silentShutter) == nil
            ? true
            : defaults.bool(forKey: Key.silentShutter)
        previewAfterCapture = defaults.object(forKey: Key.previewAfterCapture) == nil
            ? true
            : defaults.bool(forKey: Key.previewAfterCapture)
        saveDestination = defaults.string(forKey: Key.saveDestination)
            .flatMap(SaveDestination.init(rawValue:)) ?? .cameraRoll
        aspectRatio = defaults.string(forKey: Key.aspectRatio)
            .flatMap(PhotoAspectRatio.init(rawValue:)) ?? .full
        accentColor = Color(hex: defaults.string(forKey: Key.accentColor)
                            ?? Self.defaultColorHex)
        timestampColor = Color(hex: defaults.string(forKey: Key.timestampColor)
                               ?? Self.defaultColorHex)
        timestampFont = defaults.string(forKey: Key.timestampFont)
            .flatMap(StampFont.init(rawValue:)) ?? .monospaced
        if let pattern = defaults.string(forKey: Key.stampFormatPattern) {
            stampFormatPattern = pattern
        } else if let legacy = defaults.string(forKey: Key.stampDateFormat) {
            // 旧プリセット形式からの移行。
            stampFormatPattern = legacy
                .replacingOccurrences(of: "yyyy", with: "YYYY")
                .replacingOccurrences(of: "dd", with: "DD")
                + " HH:mm:ss"
        } else {
            stampFormatPattern = StampFormatFormatter.defaultPattern
        }
    }
}

struct StampSettings {
    var isEnabled = true
    var style: StampStyle = .classic
    var position: StampPosition = .bottomRight
    var formatPattern: String = StampFormatFormatter.defaultPattern
    var timestampColor: Color = Color(hex: SettingsStore.defaultColorHex)
    var font: StampFont = .monospaced
    var showsDate = true
    var showsShutterSpeed = true
    var showsISO = true
    var showsLens = false

    /// プレビューのオーバーレイと、書き出し時の焼き込みで共通に使う行データ。
    func lines(for photo: CapturedPhotoData) -> [String] {
        var result: [String] = []

        if showsDate {
            result.append(StampFormatFormatter.string(from: photo.timestamp,
                                                  pattern: formatPattern))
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
