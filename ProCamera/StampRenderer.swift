import Photos
import SwiftUI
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
            let font = settings.font.uiFont(ofSize: fontSize)
            let attributes = textAttributes(style: settings.style, font: font,
                                            color: UIColor(settings.timestampColor))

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
                                       font: UIFont,
                                       color: UIColor) -> [NSAttributedString.Key: Any] {
        switch style {
        case .classic:
            // フィルムカメラのデート印字のような発光。色は設定で変更できる。
            let shadow = NSShadow()
            shadow.shadowColor = color.withAlphaComponent(0.9)
            shadow.shadowBlurRadius = font.pointSize * 0.35
            shadow.shadowOffset = .zero
            return [
                .font: font,
                .foregroundColor: color,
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
    static func normalized(_ image: UIImage) -> UIImage {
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

/// 撮影比率に合わせて中央クロップする。
enum ImageCropper {
    static func crop(_ image: UIImage, to ratio: PhotoAspectRatio) -> UIImage {
        guard let target = ratio.widthOverHeight else { return image }
        let base = StampRenderer.normalized(image)
        let size = base.size
        guard size.width > 0, size.height > 0 else { return image }
        let current = size.width / size.height
        let cropSize: CGSize
        if current > target {
            cropSize = CGSize(width: size.height * target, height: size.height)
        } else {
            cropSize = CGSize(width: size.width, height: size.width / target)
        }
        let rect = CGRect(x: (size.width - cropSize.width) / 2,
                          y: (size.height - cropSize.height) / 2,
                          width: cropSize.width, height: cropSize.height)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        let renderer = UIGraphicsImageRenderer(size: cropSize, format: format)
        return renderer.image { _ in
            base.draw(at: CGPoint(x: -rect.origin.x, y: -rect.origin.y))
        }
    }

    /// CIImage 版（無音・長時間露光フレーム用）。extent 原点は保持する。
    static func crop(_ image: CIImage, to ratio: PhotoAspectRatio) -> CIImage {
        guard let target = ratio.widthOverHeight else { return image }
        let extent = image.extent
        guard extent.width > 0, extent.height > 0 else { return image }
        let current = extent.width / extent.height
        let cropSize: CGSize
        if current > target {
            cropSize = CGSize(width: extent.height * target, height: extent.height)
        } else {
            cropSize = CGSize(width: extent.width, height: extent.width / target)
        }
        let rect = CGRect(x: extent.origin.x + (extent.width - cropSize.width) / 2,
                          y: extent.origin.y + (extent.height - cropSize.height) / 2,
                          width: cropSize.width, height: cropSize.height)
        return image.cropped(to: rect)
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

/// アプリ内に保存した写真の記録。
struct InAppPhoto: Identifiable, Codable {
    let id: UUID
    let date: Date
    let fileName: String
    let dngFileName: String?
    let shutterSpeedText: String
    let isoText: String
    let lensText: String
}

/// アプリ内保存（Documents/InAppPhotos）。カメラロールには出さない。
enum AppPhotoStore {
    private static var directory: URL {
        let documents = FileManager.default.urls(for: .documentDirectory,
                                                 in: .userDomainMask)[0]
        return documents.appendingPathComponent("InAppPhotos", isDirectory: true)
    }

    private static var indexURL: URL {
        directory.appendingPathComponent("index.json")
    }

    static func loadAll() -> [InAppPhoto] {
        guard let data = try? Data(contentsOf: indexURL),
              let photos = try? JSONDecoder().decode([InAppPhoto].self, from: data)
        else { return [] }
        return photos.sorted { $0.date > $1.date }
    }

    static func image(for photo: InAppPhoto) -> UIImage? {
        UIImage(contentsOfFile: directory.appendingPathComponent(photo.fileName).path)
    }

    static func latestImage() -> UIImage? {
        loadAll().first.flatMap(image(for:))
    }

    static func dngData(for photo: InAppPhoto) -> Data? {
        guard let dngFileName = photo.dngFileName else { return nil }
        return try? Data(contentsOf: directory.appendingPathComponent(dngFileName))
    }

    @discardableResult
    static func save(image: UIImage, dngData: Data?,
                     metadata: CapturedPhotoData) throws -> InAppPhoto {
        try FileManager.default.createDirectory(at: directory,
                                                withIntermediateDirectories: true)
        let id = UUID()
        let fileName = "\(id.uuidString).jpg"
        guard let jpeg = image.jpegData(compressionQuality: 0.95) else {
            throw PhotoLibrarySaver.SaveError.encodingFailed
        }
        try jpeg.write(to: directory.appendingPathComponent(fileName))

        var dngFileName: String?
        if let dngData {
            dngFileName = "\(id.uuidString).dng"
            try dngData.write(to: directory.appendingPathComponent(dngFileName!))
        }

        let record = InAppPhoto(
            id: id,
            date: metadata.timestamp,
            fileName: fileName,
            dngFileName: dngFileName,
            shutterSpeedText: metadata.shutterSpeedText,
            isoText: metadata.isoText,
            lensText: metadata.lensText
        )
        var photos = loadAll()
        photos.append(record)
        let data = try JSONEncoder().encode(photos)
        try data.write(to: indexURL, options: .atomic)
        return record
    }

    static func delete(_ photo: InAppPhoto) {
        try? FileManager.default.removeItem(
            at: directory.appendingPathComponent(photo.fileName))
        if let dngFileName = photo.dngFileName {
            try? FileManager.default.removeItem(
                at: directory.appendingPathComponent(dngFileName))
        }
        let photos = loadAll().filter { $0.id != photo.id }
        if let data = try? JSONEncoder().encode(photos) {
            try? data.write(to: indexURL, options: .atomic)
        }
    }
}

/// 保存先（カメラロール / アプリ内）に応じて写真を保存する共通処理。
enum PhotoSaveService {
    static func save(photo: CapturedPhotoData,
                     settings: StampSettings,
                     destination: SaveDestination) async throws {
        // スタンプOFFでも render を通す。render は向き（EXIF orientation）を
        // ピクセルに反映した画像を返すため、OFF保存で横倒しにならない。
        let image = StampRenderer.render(photo: photo, settings: settings)
        switch destination {
        case .cameraRoll:
            try await PhotoLibrarySaver.save(image, dngData: photo.dngData)
        case .inApp:
            try AppPhotoStore.save(image: image, dngData: photo.dngData,
                                   metadata: photo)
        }
    }
}
