import AVFoundation
import Combine
import CoreImage
import ImageIO
import UIKit

struct LensOption: Identifiable, Equatable {
    let id: String          // AVCaptureDevice.uniqueID
    let label: String       // 画面表示用（0.5x / 1x / 望遠）
    let stampText: String   // スタンプ印字用
}

extension AVCaptureConnection {
    /// 縦持ちに合わせる。videoRotationAngle は iOS 17 以降のため、
    /// iOS 16 では旧来の videoOrientation を使う。
    func applyPortraitRotation() {
        if #available(iOS 17.0, *) {
            if isVideoRotationAngleSupported(90) {
                videoRotationAngle = 90
            }
        } else if isVideoOrientationSupported {
            videoOrientation = .portrait
        }
    }
}

/// プレビューフレームの受け渡し口。
/// 毎フレーム SwiftUI の状態を更新すると重いため、ビューへ直接渡す。
final class FrameStore {
    var onFrame: ((CIImage) -> Void)?
}

/// カメラセッションと手動制御（露出・フォーカス・WB）を管理する。
///
/// プレビューは AVCaptureVideoDataOutput のフレームを加工して表示する。
/// これによりフォーカスピーキング、ヒストグラム、無音シャッター
/// （ビデオフレーム取得）が同じ基盤で実現できる。
final class CameraManager: NSObject, ObservableObject {
    let session = AVCaptureSession()
    let frameStore = FrameStore()

    @Published private(set) var authorizationStatus: AVAuthorizationStatus = .notDetermined
    @Published var capturedPhoto: CapturedPhotoData?
    @Published var errorMessage: String?

    // 露出
    @Published private(set) var isManualExposure = false
    @Published private(set) var availableShutterSpeeds: [Double] = []  // 秒
    @Published private(set) var availableISOs: [Float] = []
    @Published var shutterSpeedIndex: Double = 0
    @Published var isoIndex: Double = 0

    // レンズ
    @Published private(set) var availableLenses: [LensOption] = []
    @Published private(set) var selectedLensID: String?
    @Published private(set) var cameraPosition: AVCaptureDevice.Position = .back
    @Published var isFlashEnabled = false

    // フェーズ3: フォーカス / WB
    @Published private(set) var isManualFocus = false
    @Published var lensPosition: Double = 0.5   // 0.0（近）〜 1.0（遠）
    @Published private(set) var isManualWhiteBalance = false
    @Published var kelvin: Double = 5500

    // フェーズ3: 表示・撮影モード
    @Published var isFocusPeakingEnabled = false
    @Published var isHistogramEnabled = false
    @Published private(set) var histogramBins: [Float] = Array(repeating: 0, count: 64)
    /// デフォルトは無音。設定画面で変更でき、SettingsStore と同期される。
    @Published var isSilentShutterEnabled = true
    @Published var captureFormat: CaptureFormat = .jpeg
    /// 撮影比率。SettingsStore と同期される。
    @Published var aspectRatio: PhotoAspectRatio = .full
    /// 長時間露光（スタッキング）の進捗 0.0〜1.0。撮影中でなければ nil。
    @Published private(set) var longExposureProgress: Double?
    /// ビデオフレームの縦横比（幅/高さ）。比率ガイドの位置計算に使う。
    @Published private(set) var frameAspectRatio: Double?
    @Published private(set) var supportsRAW = false
    @Published private(set) var supportsProRAW = false

    private let sessionQueue = DispatchQueue(label: "com.procamera.camera.session")
    private let videoQueue = DispatchQueue(label: "com.procamera.camera.video")
    private let photoOutput = AVCapturePhotoOutput()
    private let videoOutput = AVCaptureVideoDataOutput()
    private let ciContext = CIContext()
    private var currentInput: AVCaptureDeviceInput?
    private var currentDevice: AVCaptureDevice?
    private var isConfigured = false

    /// 無音シャッター用に保持する最新フレーム（ピーキング加工前）。
    private var latestFrame: CIImage?
    private let latestFrameLock = NSLock()
    private var lastFrameAspectRatio: Double = 0
    private var lastHistogramDate = Date.distantPast

    private struct PendingCapture {
        let date: Date
        let shutter: String
        let iso: String
        let lens: String
        let format: CaptureFormat
        var processedImage: UIImage?
        var dngData: Data?
        /// RAW+JPEG のように複数回コールバックが来る場合の残り数。
        var remainingParts: Int
    }
    private var pendingCapture: PendingCapture?

    // 長時間露光スタッキングの状態（videoQueue 上でのみ触る）。
    private var longExposureAccumulator: CIImageAccumulator?
    private var longExposureFrameCount = 0
    private var longExposureStart: Date?
    private var longExposureDuration: Double = 0
    private var longExposureGainEV: Double = 0
    private var longExposureShutterText = ""
    private var longExposureISOText = ""
    // 撮影開始時点の比率とカメラ向き。途中で設定が変わっても
    // 蓄積したフレームに対しては開始時点の値で仕上げる。
    private var longExposureAspectRatio: PhotoAspectRatio = .full
    private var longExposureIsFrontCamera = false
    private var lastLongExposureProgress: Double = -1
    /// 見張りタイマーが古い撮影に対して働かないようにする世代番号。
    private var longExposureGeneration = 0

    private static let standardShutterSpeeds: [Double] = [
        1.0 / 4000, 1.0 / 2000, 1.0 / 1000, 1.0 / 500, 1.0 / 250,
        1.0 / 125, 1.0 / 60, 1.0 / 30, 1.0 / 15, 1.0 / 8,
        1.0 / 4, 1.0 / 2, 1.0, 2.0, 3.0, 5.0
    ]

    private static let standardISOs: [Float] = [
        50, 64, 80, 100, 125, 160, 200, 250, 320, 400,
        500, 640, 800, 1000, 1250, 1600, 2000, 2500, 3200
    ]

    var currentShutterSpeedText: String {
        guard let seconds = selectedShutterSpeed else { return "--" }
        return ExposureFormat.shutterSpeedText(seconds: seconds)
    }

    var currentISOText: String {
        guard let iso = selectedISO else { return "--" }
        return ExposureFormat.isoText(iso)
    }

    var kelvinText: String { "\(Int(kelvin.rounded()))K" }

    private var selectedShutterSpeed: Double? {
        guard !availableShutterSpeeds.isEmpty else { return nil }
        let index = min(max(Int(shutterSpeedIndex.rounded()), 0), availableShutterSpeeds.count - 1)
        return availableShutterSpeeds[index]
    }

    private var selectedISO: Float? {
        guard !availableISOs.isEmpty else { return nil }
        let index = min(max(Int(isoIndex.rounded()), 0), availableISOs.count - 1)
        return availableISOs[index]
    }

    private var selectedLens: LensOption? {
        availableLenses.first { $0.id == selectedLensID }
    }

    func isFormatAvailable(_ format: CaptureFormat) -> Bool {
        switch format {
        case .jpeg: return true
        case .raw: return supportsRAW
        case .proRaw: return supportsProRAW
        }
    }

    // MARK: - 起動

    func start() {
        let status = AVCaptureDevice.authorizationStatus(for: .video)
        authorizationStatus = status
        switch status {
        case .authorized:
            configureAndRun()
        case .notDetermined:
            AVCaptureDevice.requestAccess(for: .video) { [weak self] granted in
                DispatchQueue.main.async {
                    guard let self else { return }
                    self.authorizationStatus = granted ? .authorized : .denied
                    if granted { self.configureAndRun() }
                }
            }
        default:
            break
        }
    }

    func stop() {
        sessionQueue.async { [session] in
            if session.isRunning { session.stopRunning() }
        }
    }

    private func configureAndRun() {
        sessionQueue.async { [weak self] in
            guard let self else { return }
            if !self.isConfigured {
                self.configureSession()
            }
            if !self.session.isRunning {
                self.session.startRunning()
            }
        }
    }

    /// 着信などでセッションが中断されたら、終わったときに再開する。
    /// 中断中はフレームが来ないため、長時間露光は見張りタイマー側で
    /// 打ち切って操作不能のまま残らないようにする。
    private func observeSessionInterruptions() {
        NotificationCenter.default.addObserver(
            forName: AVCaptureSession.interruptionEndedNotification,
            object: session, queue: nil
        ) { [weak self] _ in
            guard let self else { return }
            self.sessionQueue.async {
                if !self.session.isRunning {
                    self.session.startRunning()
                }
            }
        }
    }

    /// sessionQueue 上で実行すること。
    private func configureSession() {
        session.beginConfiguration()
        session.sessionPreset = .photo

        let devices = Self.backCameras()
        guard let defaultDevice = devices.first(where: { $0.deviceType == .builtInWideAngleCamera })
                ?? devices.first else {
            session.commitConfiguration()
            publishError("利用できるカメラが見つかりませんでした。実機でお試しください。")
            return
        }

        do {
            let input = try AVCaptureDeviceInput(device: defaultDevice)
            if session.canAddInput(input) {
                session.addInput(input)
                currentInput = input
                currentDevice = defaultDevice
            }
            if session.canAddOutput(photoOutput) {
                session.addOutput(photoOutput)
                photoOutput.maxPhotoQualityPrioritization = .quality
            }
            videoOutput.videoSettings = [
                kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA
            ]
            videoOutput.alwaysDiscardsLateVideoFrames = true
            videoOutput.setSampleBufferDelegate(self, queue: videoQueue)
            if session.canAddOutput(videoOutput) {
                session.addOutput(videoOutput)
            }
            videoOutput.connection(with: .video)?.applyPortraitRotation()
        } catch {
            publishError("カメラの初期化に失敗しました: \(error.localizedDescription)")
        }

        session.commitConfiguration()
        isConfigured = true
        observeSessionInterruptions()

        let lenses = devices.map(Self.lensOption(for:))
        let (rawSupported, proRawSupported) = refreshRawSupport()
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.availableLenses = lenses
            self.selectedLensID = defaultDevice.uniqueID
            self.supportsRAW = rawSupported
            self.supportsProRAW = proRawSupported
            self.refreshExposureRanges(from: defaultDevice)
        }
    }

    /// RAW / ProRAW の対応状況を確認する。
    /// ProRAW はコーデックではなくピクセルフォーマットとして扱われ、
    /// isAppleProRAWEnabled を有効化して初めて
    /// availableRawPhotoPixelFormatTypes に現れる。
    private func refreshRawSupport() -> (raw: Bool, proRaw: Bool) {
        photoOutput.isAppleProRAWEnabled = photoOutput.isAppleProRAWSupported
        let formats = photoOutput.availableRawPhotoPixelFormatTypes
        let raw = formats.contains(where: AVCapturePhotoOutput.isBayerRAWPixelFormat)
        let proRaw = photoOutput.isAppleProRAWSupported
            && formats.contains(where: AVCapturePhotoOutput.isAppleProRAWPixelFormat)
        return (raw, proRaw)
    }

    private static func backCameras() -> [AVCaptureDevice] {
        let discovery = AVCaptureDevice.DiscoverySession(
            deviceTypes: [.builtInUltraWideCamera, .builtInWideAngleCamera, .builtInTelephotoCamera],
            mediaType: .video,
            position: .back
        )
        let order: [AVCaptureDevice.DeviceType] = [
            .builtInUltraWideCamera, .builtInWideAngleCamera, .builtInTelephotoCamera
        ]
        return discovery.devices.sorted {
            (order.firstIndex(of: $0.deviceType) ?? 99) < (order.firstIndex(of: $1.deviceType) ?? 99)
        }
    }

    private static func lensOption(for device: AVCaptureDevice) -> LensOption {
        if device.position == .front {
            return LensOption(id: device.uniqueID, label: "1x", stampText: "Front")
        }
        switch device.deviceType {
        case .builtInUltraWideCamera:
            return LensOption(id: device.uniqueID, label: "0.5x", stampText: "13mm")
        case .builtInTelephotoCamera:
            // 望遠の換算焦点距離は機種で異なるため、誤った数値を印字しない。
            return LensOption(id: device.uniqueID, label: "望遠", stampText: "Tele")
        default:
            return LensOption(id: device.uniqueID, label: "1x", stampText: "24mm")
        }
    }

    // MARK: - レンズ切り替え

    func selectLens(_ lens: LensOption) {
        guard lens.id != selectedLensID,
              let device = AVCaptureDevice(uniqueID: lens.id) else { return }
        switchToDevice(device, lenses: availableLenses)
    }

    /// インカメ／アウトカメ切り替え。
    func toggleCamera() {
        let targetPosition: AVCaptureDevice.Position =
            cameraPosition == .back ? .front : .back
        let devices: [AVCaptureDevice]
        if targetPosition == .front {
            let discovery = AVCaptureDevice.DiscoverySession(
                deviceTypes: [.builtInWideAngleCamera],
                mediaType: .video,
                position: .front
            )
            devices = discovery.devices
        } else {
            devices = Self.backCameras()
        }
        guard let device = devices.first(where: {
            $0.deviceType == .builtInWideAngleCamera
        }) ?? devices.first else {
            publishError("切り替え先のカメラが見つかりませんでした。")
            return
        }
        switchToDevice(device, lenses: devices.map(Self.lensOption(for:)))
    }

    private func switchToDevice(_ device: AVCaptureDevice, lenses: [LensOption]) {
        sessionQueue.async { [weak self] in
            guard let self else { return }
            do {
                let newInput = try AVCaptureDeviceInput(device: device)
                self.session.beginConfiguration()
                if let oldInput = self.currentInput {
                    self.session.removeInput(oldInput)
                }
                if self.session.canAddInput(newInput) {
                    self.session.addInput(newInput)
                    self.currentInput = newInput
                    self.currentDevice = device
                } else if let oldInput = self.currentInput {
                    self.session.addInput(oldInput)
                }
                if let connection = self.videoOutput.connection(with: .video) {
                    connection.applyPortraitRotation()
                    // インカメのプレビューは鏡像表示（純正カメラと同じ）。
                    if connection.isVideoMirroringSupported {
                        connection.isVideoMirrored = device.position == .front
                    }
                }
                self.session.commitConfiguration()
            } catch {
                self.publishError("カメラの切り替えに失敗しました: \(error.localizedDescription)")
                return
            }

            let (rawSupported, proRawSupported) = self.refreshRawSupport()
            DispatchQueue.main.async {
                self.availableLenses = lenses
                self.selectedLensID = device.uniqueID
                self.cameraPosition = device.position
                self.supportsRAW = rawSupported
                self.supportsProRAW = proRawSupported
                if !self.isFormatAvailable(self.captureFormat) {
                    self.captureFormat = .jpeg
                }
                self.refreshExposureRanges(from: device)
                if self.isManualExposure { self.applyManualExposure() }
                if self.isManualFocus { self.applyManualFocus() }
                if self.isManualWhiteBalance { self.applyManualWhiteBalance() }
            }
        }
    }

    // MARK: - 露出

    private func refreshExposureRanges(from device: AVCaptureDevice) {
        let format = device.activeFormat
        let minDuration = CMTimeGetSeconds(format.minExposureDuration)
        let maxDuration = CMTimeGetSeconds(format.maxExposureDuration)

        // 機種の最大露出時間（多くは1秒前後）を超えるSSは、
        // フレームを重ねる長時間露光スタッキングで実現するため残す。
        _ = maxDuration
        availableShutterSpeeds = Self.standardShutterSpeeds.filter {
            $0 >= minDuration * 0.99
        }
        if availableShutterSpeeds.isEmpty {
            availableShutterSpeeds = [min(max(1.0 / 125, minDuration), maxDuration)]
        }

        availableISOs = Self.standardISOs.filter {
            $0 >= format.minISO * 0.99 && $0 <= format.maxISO * 1.01
        }
        if availableISOs.isEmpty {
            availableISOs = [min(max(100, format.minISO), format.maxISO)]
        }

        syncIndicesToDevice(device)
    }

    private func syncIndicesToDevice(_ device: AVCaptureDevice) {
        let currentSeconds = CMTimeGetSeconds(device.exposureDuration)
        if currentSeconds > 0,
           let index = availableShutterSpeeds.indices.min(by: {
               abs(log(availableShutterSpeeds[$0] / currentSeconds)) <
               abs(log(availableShutterSpeeds[$1] / currentSeconds))
           }) {
            shutterSpeedIndex = Double(index)
        }
        if let index = availableISOs.indices.min(by: {
            abs(availableISOs[$0] - device.iso) < abs(availableISOs[$1] - device.iso)
        }) {
            isoIndex = Double(index)
        }
    }

    /// スライダー操作時に呼ぶ。SS と ISO は常にペアで適用される。
    func applyManualExposure() {
        guard let device = currentDevice,
              let seconds = selectedShutterSpeed,
              let iso = selectedISO,
              device.isExposureModeSupported(.custom) else { return }
        // 標準値リストは機種範囲で絞っているが、境界の丸めで
        // わずかに範囲外になる場合に備えてクランプする。
        let format = device.activeFormat
        let clampedSeconds = min(max(seconds, CMTimeGetSeconds(format.minExposureDuration)),
                                 CMTimeGetSeconds(format.maxExposureDuration))
        let clampedISO = min(max(iso, format.minISO), format.maxISO)
        do {
            try device.lockForConfiguration()
            let duration = CMTimeMakeWithSeconds(clampedSeconds, preferredTimescale: 1_000_000)
            device.setExposureModeCustom(duration: duration, iso: clampedISO, completionHandler: nil)
            device.unlockForConfiguration()
            isManualExposure = true
        } catch {
            publishError("露出の設定に失敗しました: \(error.localizedDescription)")
        }
    }

    func applyAutoExposure() {
        guard let device = currentDevice else { return }
        do {
            try device.lockForConfiguration()
            if device.isExposureModeSupported(.continuousAutoExposure) {
                device.exposureMode = .continuousAutoExposure
            }
            device.unlockForConfiguration()
            isManualExposure = false
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in
                guard let self, !self.isManualExposure else { return }
                self.syncIndicesToDevice(device)
            }
        } catch {
            publishError("自動露出への復帰に失敗しました: \(error.localizedDescription)")
        }
    }

    // MARK: - フォーカス（MF）

    func applyManualFocus() {
        guard let device = currentDevice else { return }
        // 超広角やインカメなど固定焦点のレンズでは MF が使えない。
        guard device.isFocusModeSupported(.locked) else {
            isManualFocus = false
            publishError("このレンズはマニュアルフォーカスに対応していません。")
            return
        }
        do {
            try device.lockForConfiguration()
            device.setFocusModeLocked(lensPosition: Float(lensPosition),
                                      completionHandler: nil)
            device.unlockForConfiguration()
            isManualFocus = true
        } catch {
            publishError("フォーカスの設定に失敗しました: \(error.localizedDescription)")
        }
    }

    func applyAutoFocus() {
        guard let device = currentDevice else { return }
        do {
            try device.lockForConfiguration()
            if device.isFocusModeSupported(.continuousAutoFocus) {
                device.focusMode = .continuousAutoFocus
            }
            device.unlockForConfiguration()
            isManualFocus = false
        } catch {
            publishError("自動フォーカスへの復帰に失敗しました: \(error.localizedDescription)")
        }
    }

    /// point はキャプチャデバイス座標（0.0〜1.0）。MF 中はタップで AF に戻さない。
    func focus(at point: CGPoint) {
        guard !isManualFocus, let device = currentDevice else { return }
        do {
            try device.lockForConfiguration()
            if device.isFocusPointOfInterestSupported {
                device.focusPointOfInterest = point
                if device.isFocusModeSupported(.autoFocus) {
                    device.focusMode = .autoFocus
                }
            }
            if !isManualExposure, device.isExposurePointOfInterestSupported {
                device.exposurePointOfInterest = point
            }
            device.unlockForConfiguration()
        } catch {
            // フォーカス失敗は撮影を止めるほどではないので通知しない。
        }
    }

    // MARK: - ホワイトバランス（ケルビン）

    func applyManualWhiteBalance() {
        guard let device = currentDevice,
              device.isWhiteBalanceModeSupported(.locked) else { return }
        let temperatureAndTint = AVCaptureDevice.WhiteBalanceTemperatureAndTintValues(
            temperature: Float(kelvin), tint: 0)
        var gains = device.deviceWhiteBalanceGains(for: temperatureAndTint)
        // ゲインは 1.0〜maxWhiteBalanceGain の範囲でなければならない。
        // まず最小ゲインで割って下限を 1.0 に揃え、次に上限を超えたら縮小する。
        let smallest = min(gains.redGain, gains.greenGain, gains.blueGain)
        if smallest > 0 {
            gains.redGain /= smallest
            gains.greenGain /= smallest
            gains.blueGain /= smallest
        }
        let maxGain = device.maxWhiteBalanceGain
        let largest = max(gains.redGain, gains.greenGain, gains.blueGain)
        if largest > maxGain {
            let scale = maxGain / largest
            gains.redGain *= scale
            gains.greenGain *= scale
            gains.blueGain *= scale
        }
        // 縮小で最小ゲインが 1.0 未満になることがあるため、許容範囲に収める。
        gains.redGain = min(max(gains.redGain, 1.0), maxGain)
        gains.greenGain = min(max(gains.greenGain, 1.0), maxGain)
        gains.blueGain = min(max(gains.blueGain, 1.0), maxGain)

        do {
            try device.lockForConfiguration()
            device.setWhiteBalanceModeLocked(with: gains, completionHandler: nil)
            device.unlockForConfiguration()
            isManualWhiteBalance = true
        } catch {
            publishError("ホワイトバランスの設定に失敗しました: \(error.localizedDescription)")
        }
    }

    func applyAutoWhiteBalance() {
        guard let device = currentDevice else { return }
        do {
            try device.lockForConfiguration()
            if device.isWhiteBalanceModeSupported(.continuousAutoWhiteBalance) {
                device.whiteBalanceMode = .continuousAutoWhiteBalance
            }
            device.unlockForConfiguration()
            isManualWhiteBalance = false
        } catch {
            publishError("自動ホワイトバランスへの復帰に失敗しました: \(error.localizedDescription)")
        }
    }

    // MARK: - 撮影

    func capturePhoto() {
        guard longExposureProgress == nil else { return }
        guard session.isRunning else {
            publishError("カメラがまだ起動していません。少し待ってからもう一度お試しください。")
            return
        }
        if let seconds = selectedShutterSpeed, isManualExposure,
           let device = currentDevice,
           seconds > CMTimeGetSeconds(device.activeFormat.maxExposureDuration) + 0.05 {
            // 機種の最大露出時間を超えるSSはスタッキングで撮る（無音・RAW不可）。
            startLongExposure(seconds: seconds, device: device)
        } else if isSilentShutterEnabled {
            if isFlashEnabled, let device = currentDevice, device.hasTorch {
                setTorch(on: true, device: device)
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { [weak self] in
                    guard let self else { return }
                    self.captureSilentFrame()
                    self.setTorch(on: false, device: device)
                }
            } else {
                captureSilentFrame()
            }
        } else {
            captureStillPhoto()
        }
    }

    private func makePendingCapture(format: CaptureFormat, parts: Int) -> PendingCapture {
        if let device = currentDevice {
            return PendingCapture(
                date: Date(),
                shutter: ExposureFormat.shutterSpeedText(
                    seconds: CMTimeGetSeconds(device.exposureDuration)),
                iso: ExposureFormat.isoText(device.iso),
                lens: selectedLens?.stampText ?? "",
                format: format,
                remainingParts: parts
            )
        }
        return PendingCapture(
            date: Date(),
            shutter: currentShutterSpeedText,
            iso: currentISOText,
            lens: selectedLens?.stampText ?? "",
            format: format,
            remainingParts: parts
        )
    }

    private func captureStillPhoto() {
        // 前の撮影が完了する前の連打で pendingCapture を上書きしない。
        guard pendingCapture == nil else { return }
        photoOutput.connection(with: .video)?.applyPortraitRotation()

        let format = isFormatAvailable(captureFormat) ? captureFormat : .jpeg
        let settings: AVCapturePhotoSettings
        let parts: Int

        switch format {
        case .jpeg:
            if photoOutput.availablePhotoCodecTypes.contains(.jpeg) {
                settings = AVCapturePhotoSettings(format: [AVVideoCodecKey: AVVideoCodecType.jpeg])
            } else {
                settings = AVCapturePhotoSettings()
            }
            parts = 1
        case .raw:
            // Bayer RAW の DNG と JPEG の両方を受け取る。
            // スタンプは JPEG 側にだけ焼き込み、DNG は無加工で保存する。
            let rawType = photoOutput.availableRawPhotoPixelFormatTypes
                .first(where: AVCapturePhotoOutput.isBayerRAWPixelFormat) ?? 0
            settings = AVCapturePhotoSettings(
                rawPixelFormatType: rawType,
                processedFormat: [AVVideoCodecKey: AVVideoCodecType.jpeg]
            )
            parts = 2
        case .proRaw:
            // ProRAW もピクセルフォーマット指定で、JPEG を併せて受け取る。
            let rawType = photoOutput.availableRawPhotoPixelFormatTypes
                .first(where: AVCapturePhotoOutput.isAppleProRAWPixelFormat) ?? 0
            settings = AVCapturePhotoSettings(
                rawPixelFormatType: rawType,
                processedFormat: [AVVideoCodecKey: AVVideoCodecType.jpeg]
            )
            parts = 2
        }

        settings.flashMode = isFlashEnabled
            && photoOutput.supportedFlashModes.contains(.on) ? .on : .off
        settings.photoQualityPrioritization = .quality
        pendingCapture = makePendingCapture(format: format, parts: parts)
        photoOutput.capturePhoto(with: settings, delegate: self)
    }

    private func setTorch(on: Bool, device: AVCaptureDevice) {
        do {
            try device.lockForConfiguration()
            if on {
                try device.setTorchModeOn(level: 1.0)
            } else {
                device.torchMode = .off
            }
            device.unlockForConfiguration()
        } catch {
            // トーチが使えなくても撮影自体は続行する。
        }
    }

    // MARK: - 長時間露光スタッキング

    private func startLongExposure(seconds: Double, device: AVCaptureDevice) {
        let deviceMax = CMTimeGetSeconds(device.activeFormat.maxExposureDuration)
        longExposureShutterText = ExposureFormat.shutterSpeedText(seconds: seconds)
        longExposureISOText = currentISOText
        longExposureAspectRatio = aspectRatio
        longExposureIsFrontCamera = cameraPosition == .front
        // 1フレームの露出は機種上限まで。不足分は最後にEV補正で持ち上げる。
        longExposureGainEV = deviceMax > 0 ? log2(seconds / deviceMax) : 0
        longExposureDuration = seconds
        longExposureFrameCount = 0
        longExposureAccumulator = nil
        lastLongExposureProgress = -1
        longExposureProgress = 0
        longExposureGeneration += 1
        let generation = longExposureGeneration
        videoQueue.async { [weak self] in
            self?.longExposureStart = Date()
        }
        // 着信やバックグラウンド移行でフレームが止まると、完了判定が
        // 走らず進捗表示と操作ロックが残り続ける。予定時間を過ぎても
        // 終わっていなければ、ここで仕上げてロックを解く。
        videoQueue.asyncAfter(deadline: .now() + seconds + 2.0) { [weak self] in
            guard let self,
                  self.longExposureGeneration == generation,
                  self.longExposureStart != nil else { return }
            self.finishLongExposure()
        }
    }

    /// videoQueue 上で呼ばれる。フレームを平均化して蓄積し、時間経過で完了する。
    private func accumulateLongExposureFrame(_ frame: CIImage) {
        guard let start = longExposureStart else { return }
        let elapsed = Date().timeIntervalSince(start)
        let progress = min(elapsed / longExposureDuration, 1.0)
        if progress - lastLongExposureProgress > 0.02 || progress >= 1.0 {
            lastLongExposureProgress = progress
            DispatchQueue.main.async { [weak self] in
                self?.longExposureProgress = progress
            }
        }

        if longExposureAccumulator == nil {
            longExposureAccumulator = CIImageAccumulator(
                extent: frame.extent, format: .RGBAf)
        }
        guard let accumulator = longExposureAccumulator else { return }
        // 途中でフレームサイズが変わった場合はそのフレームを捨てる。
        guard frame.extent == accumulator.extent else {
            if elapsed >= longExposureDuration {
                finishLongExposure()
            }
            return
        }
        let count = longExposureFrameCount
        if count == 0 {
            accumulator.setImage(frame)
        } else {
            let keep = Double(count) / Double(count + 1)
            let add = 1.0 / Double(count + 1)
            let scaledAccumulator = Self.scaled(accumulator.image(), by: keep)
            let scaledFrame = Self.scaled(frame, by: add)
            let sum = scaledFrame.applyingFilter("CIAdditionCompositing", parameters: [
                kCIInputBackgroundImageKey: scaledAccumulator
            ])
            accumulator.setImage(sum.cropped(to: frame.extent))
        }
        longExposureFrameCount += 1

        if elapsed >= longExposureDuration {
            finishLongExposure()
        }
    }

    private static func scaled(_ image: CIImage, by factor: Double) -> CIImage {
        let f = CGFloat(factor)
        return image.applyingFilter("CIColorMatrix", parameters: [
            "inputRVector": CIVector(x: f, y: 0, z: 0, w: 0),
            "inputGVector": CIVector(x: 0, y: f, z: 0, w: 0),
            "inputBVector": CIVector(x: 0, y: 0, z: f, w: 0),
            "inputAVector": CIVector(x: 0, y: 0, z: 0, w: 1)
        ])
    }

    private func finishLongExposure() {
        let accumulator = longExposureAccumulator
        let gainEV = longExposureGainEV
        let shutterText = longExposureShutterText
        let isoText = longExposureISOText
        let aspectRatio = longExposureAspectRatio
        let isFrontCamera = longExposureIsFrontCamera
        longExposureAccumulator = nil
        longExposureStart = nil
        longExposureFrameCount = 0

        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.longExposureProgress = nil
            guard let result = accumulator?.image() else {
                self.publishError("長時間露光のフレームを取得できませんでした。")
                return
            }
            var image = result
            if gainEV > 0.01 {
                image = image.applyingFilter("CIExposureAdjust", parameters: [
                    kCIInputEVKey: gainEV
                ])
            }
            if isFrontCamera {
                image = image.transformed(by: CGAffineTransform(
                    a: -1, b: 0, c: 0, d: 1, tx: image.extent.width, ty: 0))
            }
            image = ImageCropper.crop(image, to: aspectRatio)
            guard let cgImage = self.ciContext.createCGImage(image, from: image.extent) else {
                self.publishError("長時間露光の画像化に失敗しました。")
                return
            }
            self.capturedPhoto = CapturedPhotoData(
                rawImage: UIImage(cgImage: cgImage),
                dngData: nil,
                format: .jpeg,
                timestamp: Date(),
                shutterSpeedText: shutterText,
                isoText: isoText,
                lensText: self.selectedLens?.stampText ?? ""
            )
        }
    }

    /// 無音シャッター: 写真撮影を行わず、最新ビデオフレームを画像化する。
    /// シャッター音は鳴らないが、解像度はビデオフレーム相当になる。
    private func captureSilentFrame() {
        latestFrameLock.lock()
        let frame = latestFrame
        latestFrameLock.unlock()

        // インカメのプレビューは鏡像のため、保存画像は反転を戻す。
        let unmirrored = cameraPosition == .front
            ? frame?.transformed(by: CGAffineTransform(
                a: -1, b: 0, c: 0, d: 1, tx: frame?.extent.width ?? 0, ty: 0))
            : frame
        let cropped = unmirrored.map { ImageCropper.crop($0, to: aspectRatio) }
        guard let frame = cropped,
              let cgImage = ciContext.createCGImage(frame, from: frame.extent) else {
            publishError("フレームを取得できませんでした。少し待ってからもう一度お試しください。")
            return
        }
        let pending = makePendingCapture(format: .jpeg, parts: 1)
        capturedPhoto = CapturedPhotoData(
            rawImage: UIImage(cgImage: cgImage),
            dngData: nil,
            format: .jpeg,
            timestamp: pending.date,
            shutterSpeedText: pending.shutter,
            isoText: pending.iso,
            lensText: pending.lens
        )
    }

    private func publishError(_ message: String) {
        DispatchQueue.main.async { [weak self] in
            self?.errorMessage = message
        }
    }

    /// DNG からプレビュー用画像を取り出す（埋め込みプレビュー優先）。
    private static func previewImage(fromDNG data: Data) -> UIImage? {
        if let source = CGImageSourceCreateWithData(data as CFData, nil) {
            let options: [CFString: Any] = [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceThumbnailMaxPixelSize: 2048,
                kCGImageSourceCreateThumbnailWithTransform: true
            ]
            if let thumbnail = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) {
                return UIImage(cgImage: thumbnail)
            }
        }
        return UIImage(data: data)
    }
}

// MARK: - 写真キャプチャ結果

extension CameraManager: AVCapturePhotoCaptureDelegate {
    func photoOutput(_ output: AVCapturePhotoOutput,
                     didFinishProcessingPhoto photo: AVCapturePhoto,
                     error: Error?) {
        if let error {
            publishError("撮影に失敗しました: \(error.localizedDescription)")
            DispatchQueue.main.async { [weak self] in self?.pendingCapture = nil }
            return
        }
        guard let data = photo.fileDataRepresentation() else {
            publishError("撮影データの読み取りに失敗しました。")
            DispatchQueue.main.async { [weak self] in self?.pendingCapture = nil }
            return
        }

        let isRaw = photo.isRawPhoto
        DispatchQueue.main.async { [weak self] in
            guard let self, var pending = self.pendingCapture else { return }

            if isRaw {
                pending.dngData = data
                if pending.processedImage == nil {
                    pending.processedImage = Self.previewImage(fromDNG: data)
                }
            } else {
                pending.processedImage = UIImage(data: data)
            }
            pending.remainingParts -= 1

            if pending.remainingParts > 0 {
                self.pendingCapture = pending
                return
            }

            self.pendingCapture = nil
            guard let image = pending.processedImage else {
                self.publishError("撮影データの読み取りに失敗しました。")
                return
            }
            self.capturedPhoto = CapturedPhotoData(
                rawImage: ImageCropper.crop(image, to: self.aspectRatio),
                dngData: pending.dngData,
                format: pending.format,
                timestamp: pending.date,
                shutterSpeedText: pending.shutter,
                isoText: pending.iso,
                lensText: pending.lens
            )
        }
    }
}

// MARK: - ビデオフレーム（プレビュー・ピーキング・ヒストグラム）

extension CameraManager: AVCaptureVideoDataOutputSampleBufferDelegate {
    func captureOutput(_ output: AVCaptureOutput,
                       didOutput sampleBuffer: CMSampleBuffer,
                       from connection: AVCaptureConnection) {
        guard let pixelBuffer = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }
        let rawImage = CIImage(cvPixelBuffer: pixelBuffer)

        latestFrameLock.lock()
        latestFrame = rawImage
        latestFrameLock.unlock()

        if rawImage.extent.height > 0 {
            let aspect = Double(rawImage.extent.width / rawImage.extent.height)
            if abs(aspect - lastFrameAspectRatio) > 0.001 {
                lastFrameAspectRatio = aspect
                DispatchQueue.main.async { [weak self] in
                    self?.frameAspectRatio = aspect
                }
            }
        }

        if longExposureStart != nil {
            accumulateLongExposureFrame(rawImage)
        }

        if isHistogramEnabled {
            updateHistogram(from: pixelBuffer)
        }

        let displayImage = isFocusPeakingEnabled
            ? Self.applyFocusPeaking(to: rawImage)
            : rawImage
        frameStore.onFrame?(displayImage)
    }

    /// 輪郭を検出して赤く重ねるフォーカスピーキング。
    private static func applyFocusPeaking(to image: CIImage) -> CIImage {
        let edges = image.applyingFilter("CIEdges", parameters: [
            kCIInputIntensityKey: 6.0
        ])
        let thresholded = edges.applyingFilter("CIColorThreshold", parameters: [
            "inputThreshold": 0.18
        ])
        let mask = thresholded.applyingFilter("CIMaskToAlpha")
        let red = CIImage(color: CIColor(red: 1, green: 0.15, blue: 0.15))
            .cropped(to: image.extent)
        return red.applyingFilter("CIBlendWithAlphaMask", parameters: [
            kCIInputBackgroundImageKey: image,
            kCIInputMaskImageKey: mask
        ])
    }

    /// 輝度ヒストグラム（64ビン）。負荷を抑えるため間引きサンプリング＋4fps更新。
    private func updateHistogram(from pixelBuffer: CVPixelBuffer) {
        let now = Date()
        guard now.timeIntervalSince(lastHistogramDate) > 0.25 else { return }
        lastHistogramDate = now

        CVPixelBufferLockBaseAddress(pixelBuffer, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(pixelBuffer, .readOnly) }
        guard let baseAddress = CVPixelBufferGetBaseAddress(pixelBuffer) else { return }

        let width = CVPixelBufferGetWidth(pixelBuffer)
        let height = CVPixelBufferGetHeight(pixelBuffer)
        let bytesPerRow = CVPixelBufferGetBytesPerRow(pixelBuffer)
        let pixels = baseAddress.assumingMemoryBound(to: UInt8.self)

        var bins = [Float](repeating: 0, count: 64)
        var samples = 0
        let step = 12
        var y = 0
        while y < height {
            var x = 0
            let rowOffset = y * bytesPerRow
            while x < width {
                let offset = rowOffset + x * 4  // BGRA
                let b = Float(pixels[offset])
                let g = Float(pixels[offset + 1])
                let r = Float(pixels[offset + 2])
                let luminance = 0.2126 * r + 0.7152 * g + 0.0722 * b
                let bin = min(63, Int(luminance / 4))
                bins[bin] += 1
                samples += 1
                x += step
            }
            y += step
        }
        guard samples > 0 else { return }
        let maxBin = max(bins.max() ?? 1, 1)
        let normalized = bins.map { $0 / maxBin }

        DispatchQueue.main.async { [weak self] in
            self?.histogramBins = normalized
        }
    }
}
