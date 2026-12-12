import Photos
import UIKit

/// タイムスタンプを画像へ焼き込む処理と、写真ライブラリへの保存。
enum StampRenderer {
    /// スタンプを合成した新しい画像を返す。元画像は変更しない。
    static func render(photo: CapturedPhotoData, settings: StampSettings) -> UIImage {
        let base = normalized(photo.rawImage)
        let lines = settings.lines(for: photo)
        guard settings.isEnabled, !lines.isEmpty else { return base }

        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        let renderer = UIGraphicsImageRenderer(size: base.size, format: format)

        return renderer.image { _ in
            base.draw(in: CGRect(origin: .zero, size: base.size))

            let fontSize = max(30, base.size.width * 0.030)
            let font = UIFont.monospacedSystemFont(ofSize: fontSize, weight: .semibold)
            let attributes = textAttributes(style: settings.style, font: font)

            let lineHeight = font.lineHeight * 1.15
            let marginX = base.size.width * 0.04
            let marginY = base.size.height * 0.035
            var y = base.size.height - marginY - lineHeight * CGFloat(lines.count)

            for line in lines {
                let text = NSAttributedString(string: line, attributes: attributes)
                let textSize = text.size()
                let x: CGFloat
                switch settings.position {
                case .bottomRight:
                    x = base.size.width - marginX - textSize.width
                case .bottomLeft:
                    x = marginX
                }
                text.draw(at: CGPoint(x: x, y: y))
                y += lineHeight
            }
        }
    }

    private static func textAttributes(style: StampStyle,
                                       font: UIFont) -> [NSAttributedString.Key: Any] {
        switch style {
        case .classic:
            // フィルムカメラのデート印字のようなオレンジ発光。
            let shadow = NSShadow()
            shadow.shadowColor = UIColor(red: 1.0, green: 0.35, blue: 0.0, alpha: 0.9)
            shadow.shadowBlurRadius = font.pointSize * 0.35
            shadow.shadowOffset = .zero
            return [
                .font: font,
                .foregroundColor: UIColor(red: 1.0, green: 0.55, blue: 0.10, alpha: 1.0),
                .shadow: shadow
            ]
        case .mono:
            // 白文字＋黒フチ。明るい写真でも読める。
            return [
                .font: font,
                .foregroundColor: UIColor.white,
                .strokeColor: UIColor.black.withAlphaComponent(0.85),
                .strokeWidth: -2.5
            ]
        }
    }

    /// EXIF の向きをピクセルに反映し、描画座標と見た目を一致させる。
    private static func normalized(_ image: UIImage) -> UIImage {
        guard image.imageOrientation != .up else { return image }
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        let renderer = UIGraphicsImageRenderer(size: image.size, format: format)
        return renderer.image { _ in
            image.draw(in: CGRect(origin: .zero, size: image.size))
        }
    }
}

enum PhotoLibrarySaver {
    enum SaveError: LocalizedError {
        case notAuthorized
        case encodingFailed

        var errorDescription: String? {
            switch self {
            case .notAuthorized:
                return "写真ライブラリへの保存が許可されていません。設定アプリから許可してください。"
            case .encodingFailed:
                return "画像データの生成に失敗しました。"
            }
        }
    }

    /// JPEG（スタンプ焼き込み済みの場合あり）を保存する。
    /// dngData がある場合は、DNG を本体・JPEG を代替リソースとして
    /// 1つのアセットにまとめて保存する（DNG にはスタンプを焼き込まない）。
    static func save(_ image: UIImage, dngData: Data? = nil) async throws {
        let status = await PHPhotoLibrary.requestAuthorization(for: .addOnly)
        guard status == .authorized || status == .limited else {
            throw SaveError.notAuthorized
        }
        guard let jpegData = image.jpegData(compressionQuality: 0.95) else {
            throw SaveError.encodingFailed
        }
        try await PHPhotoLibrary.shared().performChanges {
            let request = PHAssetCreationRequest.forAsset()
            if let dngData {
                let options = PHAssetResourceCreationOptions()
                options.originalFilename = "ProCamera.DNG"
                request.addResource(with: .photo, data: dngData, options: options)
                request.addResource(with: .alternatePhoto, data: jpegData, options: nil)
            } else {
                request.addResource(with: .photo, data: jpegData, options: nil)
            }
        }
    }
}
