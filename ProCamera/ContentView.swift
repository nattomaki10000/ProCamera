import AVFoundation
import SwiftUI
import UIKit

/// 撮影画面（メイン画面）。
struct ContentView: View {
    @StateObject private var camera = CameraManager()
    @StateObject private var level = LevelManager()
    @StateObject private var settingsStore = SettingsStore()
    @State private var gridMode: GridMode = .thirds
    @State private var showsStampPreview = true
    @State private var showsSettings = false
    @State private var showsAdjustmentPanel = false
    @State private var showsGallery = false
    @State private var lastPhotoImage: UIImage?
    @State private var toastMessage: String?

    private var accent: Color { settingsStore.accentColor }

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()

            if camera.authorizationStatus == .denied
                || camera.authorizationStatus == .restricted {
                permissionDeniedView
            } else {
                CameraPreviewView(frameStore: camera.frameStore,
                                  isFrontCamera: camera.cameraPosition == .front) { point in
                    camera.focus(at: point)
                }
                .ignoresSafeArea()
                // 上から下スワイプで調整パネル表示、下から上スワイプで消す。
                .simultaneousGesture(
                    DragGesture(minimumDistance: 40)
                        .onEnded { value in
                            withAnimation(.easeInOut(duration: 0.25)) {
                                if value.translation.height > 60 {
                                    showsAdjustmentPanel = true
                                } else if value.translation.height < -60 {
                                    showsAdjustmentPanel = false
                                }
                            }
                        }
                )

                aspectRatioGuide
                gridOverlay
                levelOverlay
                if let progress = camera.longExposureProgress {
                    longExposureOverlay(progress: progress)
                }
                if camera.isHistogramEnabled {
                    histogramOverlay
                }

                VStack(spacing: 0) {
                    topBar
                    if showsAdjustmentPanel {
                        adjustmentPanel
                            .transition(.move(edge: .top).combined(with: .opacity))
                    }
                    Spacer()
                    if showsStampPreview {
                        stampPreviewOverlay
                    }
                    lensRow
                    bottomBar
                }
                // 長時間露光中はレンズ・カメラ・設定・スライダーを
                // 触れないようにする（途中で変えると蓄積がずれる）。
                .disabled(camera.longExposureProgress != nil)

                if let toastMessage {
                    VStack {
                        Spacer()
                        Text(toastMessage)
                            .font(.subheadline.bold())
                            .lineLimit(1)
                            .minimumScaleFactor(0.7)
                            .foregroundStyle(.white)
                            .padding(.horizontal, 16)
                            .padding(.vertical, 10)
                            .background(Color.black.opacity(0.7), in: Capsule())
                            .padding(.bottom, 120)
                    }
                    .transition(.opacity)
                }
            }
        }
        .tint(accent)
        .onAppear {
            camera.isSilentShutterEnabled = settingsStore.isSilentShutterEnabled
            camera.aspectRatio = settingsStore.aspectRatio
            if lastPhotoImage == nil {
                lastPhotoImage = AppPhotoStore.latestImage()
            }
            camera.start()
            level.start()
        }
        .fullScreenCover(isPresented: $showsSettings) {
            SettingsView(store: settingsStore, camera: camera)
        }
        .fullScreenCover(isPresented: $showsGallery) {
            GalleryView(accent: accent)
        }
        .onChange(of: settingsStore.aspectRatio) { newValue in
            camera.aspectRatio = newValue
        }
        .onChange(of: camera.capturedPhoto?.id) { _ in
            handleCapturedPhoto()
        }
        .onDisappear {
            level.stop()
        }
        .fullScreenCover(item: previewBinding) { photo in
            PreviewExportView(photo: photo)
        }
        .alert("エラー", isPresented: errorBinding) {
            Button("OK", role: .cancel) { camera.errorMessage = nil }
        } message: {
            Text(camera.errorMessage ?? "")
        }
    }

    /// プレビュー設定がONのときだけプレビュー画面を出す。
    private var previewBinding: Binding<CapturedPhotoData?> {
        Binding(
            get: { settingsStore.previewAfterCapture ? camera.capturedPhoto : nil },
            set: { camera.capturedPhoto = $0 }
        )
    }

    private func handleCapturedPhoto() {
        guard let photo = camera.capturedPhoto else { return }
        lastPhotoImage = photo.rawImage
        guard !settingsStore.previewAfterCapture else { return }
        // プレビューなし: そのまま保存先へ書き出す。
        camera.capturedPhoto = nil
        var settings = StampSettings()
        settings.formatPattern = settingsStore.stampFormatPattern
        settings.timestampColor = settingsStore.timestampColor
        settings.font = settingsStore.timestampFont
        let destination = settingsStore.saveDestination
        Task {
            do {
                try await PhotoSaveService.save(photo: photo, settings: settings,
                                                destination: destination)
                showToast("\(destination.label)に保存しました")
            } catch {
                camera.errorMessage = error.localizedDescription
            }
        }
    }

    private func showToast(_ message: String) {
        withAnimation { toastMessage = message }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.8) {
            withAnimation { toastMessage = nil }
        }
    }

    private var errorBinding: Binding<Bool> {
        Binding(
            get: { camera.errorMessage != nil },
            set: { if !$0 { camera.errorMessage = nil } }
        )
    }

    // MARK: - 上部バー

    private var topBar: some View {
        HStack(spacing: 8) {
            // フラッシュ ON/OFF（左上）
            Button {
                camera.isFlashEnabled.toggle()
            } label: {
                Image(systemName: camera.isFlashEnabled ? "bolt.fill" : "bolt.slash.fill")
                    .font(.title3)
                    .foregroundStyle(camera.isFlashEnabled ? accent : .white)
                    .padding(8)
                    .background(Color.black.opacity(0.35), in: Circle())
            }
            .accessibilityLabel(camera.isFlashEnabled ? "フラッシュON" : "フラッシュOFF")

            Spacer()

            Text(camera.isManualExposure ? "M" : "AE")
                .font(.caption.bold())
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                .frame(width: 32, height: 22)
                .background(camera.isManualExposure ? accent : Color.green,
                            in: Capsule())
                .foregroundStyle(.black)
            Text("\(camera.currentShutterSpeedText)  \(camera.currentISOText)")
                .font(.system(.caption, design: .monospaced).bold())
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.6)
                .foregroundStyle(.white)
                .frame(width: 126, height: 22)
                .background(Color.black.opacity(0.35), in: Capsule())

            Spacer()

            Menu {
                ForEach(GridMode.allCases) { mode in
                    Button {
                        gridMode = mode
                    } label: {
                        if gridMode == mode {
                            Label(mode.label, systemImage: "checkmark")
                        } else {
                            Text(mode.label)
                        }
                    }
                }
                Divider()
                Toggle("スタンプ仮表示", isOn: $showsStampPreview)
            } label: {
                Image(systemName: "grid")
                    .font(.title3)
                    .foregroundStyle(.white)
                    .padding(8)
                    .background(Color.black.opacity(0.35), in: Circle())
            }

            // 設定（右上）
            Button {
                showsSettings = true
            } label: {
                Image(systemName: "gearshape.fill")
                    .font(.title3)
                    .foregroundStyle(.white)
                    .padding(8)
                    .background(Color.black.opacity(0.35), in: Circle())
            }
            .accessibilityLabel("設定")
        }
        .padding(.horizontal, 12)
        .padding(.top, 8)
        .padding(.bottom, 8)
        .frame(maxWidth: .infinity)
        .background(Color.black.opacity(0.25))
        .clipped()
    }

    /// レンズ切り替え（純正カメラのズームボタン風）。
    private var lensRow: some View {
        HStack(spacing: 6) {
            ForEach(camera.availableLenses) { lens in
                Button(lens.label) {
                    camera.selectLens(lens)
                }
                .font(.caption.bold())
                .lineLimit(1)
                .minimumScaleFactor(0.6)
                .frame(width: 40, height: 40)
                .background(
                    camera.selectedLensID == lens.id
                        ? accent : Color.black.opacity(0.45),
                    in: Circle()
                )
                .foregroundStyle(camera.selectedLensID == lens.id ? .black : .white)
            }
        }
        .padding(.bottom, 10)
    }

    /// 下部バー: 左下サムネイル、中央シャッター、右下インカメ切り替え。
    private var bottomBar: some View {
        HStack {
            Button {
                showsGallery = true
            } label: {
                Group {
                    if let lastPhotoImage {
                        Image(uiImage: lastPhotoImage)
                            .resizable()
                            .scaledToFill()
                    } else {
                        Color.white.opacity(0.15)
                            .overlay {
                                Image(systemName: "photo")
                                    .foregroundStyle(.white.opacity(0.7))
                            }
                    }
                }
                .frame(width: 48, height: 48)
                .clipShape(RoundedRectangle(cornerRadius: 8))
                .overlay {
                    RoundedRectangle(cornerRadius: 8)
                        .stroke(Color.white.opacity(0.6), lineWidth: 1)
                }
            }
            .accessibilityLabel("撮った写真")

            Spacer()

            Button {
                camera.capturePhoto()
            } label: {
                ZStack {
                    Circle()
                        .stroke(Color.white, lineWidth: 4)
                        .frame(width: 72, height: 72)
                    Circle()
                        .fill(camera.isSilentShutterEnabled ? accent : Color.white)
                        .frame(width: 58, height: 58)
                }
            }
            .accessibilityLabel(camera.isSilentShutterEnabled ? "無音シャッター" : "シャッター")

            Spacer()

            Button {
                camera.toggleCamera()
            } label: {
                Image(systemName: "arrow.triangle.2.circlepath")
                    .font(.title2)
                    .foregroundStyle(.white)
                    .frame(width: 48, height: 48)
                    .background(Color.black.opacity(0.45), in: Circle())
            }
            .accessibilityLabel("インカメ切り替え")
        }
        .padding(.horizontal, 24)
        .padding(.top, 12)
        .padding(.bottom, 20)
        .background(Color.black.opacity(0.55))
    }

    // MARK: - オーバーレイ

    /// 選択中の比率で切り取られる範囲を示すガイド（範囲外を暗くする）。
    private var aspectRatioGuide: some View {
        GeometryReader { geometry in
            guideContent(size: geometry.size)
        }
        .ignoresSafeArea()
        .allowsHitTesting(false)
    }

    @ViewBuilder
    private func guideContent(size: CGSize) -> some View {
        if let rect = guideRect(in: size) {
            ZStack {
                Path { path in
                    path.addRect(CGRect(origin: .zero, size: size))
                    path.addRect(rect)
                }
                .fill(Color.black.opacity(0.45), style: FillStyle(eoFill: true))
                Rectangle()
                    .stroke(Color.white.opacity(0.8), lineWidth: 1)
                    .frame(width: rect.width, height: rect.height)
                    .position(x: rect.midX, y: rect.midY)
            }
        }
    }

    private func guideRect(in size: CGSize) -> CGRect? {
        guard let target = settingsStore.aspectRatio.widthOverHeight,
              size.width > 0, size.height > 0 else { return nil }
        // プレビューはフレーム（多くは3:4）を画面いっぱいに aspect-fill
        // 表示しているため、画面の縦横比だけでガイドを描くと、実際に
        // クロップされる範囲とずれる。フレーム内のクロップ範囲を
        // aspect-fill の変換で画面座標へ写してガイドにする。
        let sourceAspect = camera.frameAspectRatio ?? Double(size.width / size.height)
        guard sourceAspect > 0 else { return nil }
        // フレームを高さ1に正規化した座標系での中央クロップ範囲。
        let cropWidth: Double
        let cropHeight: Double
        if sourceAspect > target {
            cropWidth = target
            cropHeight = 1
        } else {
            cropWidth = sourceAspect
            cropHeight = sourceAspect / target
        }
        let cropX = (sourceAspect - cropWidth) / 2
        let cropY = (1 - cropHeight) / 2
        // aspect-fill: フレーム全体が画面を覆う倍率で中央配置される。
        let scale = max(Double(size.width) / sourceAspect, Double(size.height))
        let originX = (Double(size.width) - sourceAspect * scale) / 2
        let originY = (Double(size.height) - scale) / 2
        let rect = CGRect(x: originX + cropX * scale,
                          y: originY + cropY * scale,
                          width: cropWidth * scale,
                          height: cropHeight * scale)
        let visible = rect.intersection(CGRect(origin: .zero, size: size))
        // クロップ範囲が画面全体を覆うなら暗くする部分はない。
        guard !visible.isEmpty,
              visible.width < size.width - 0.5 || visible.height < size.height - 0.5
        else { return nil }
        return visible
    }

    private func longExposureOverlay(progress: Double) -> some View {
        VStack(spacing: 12) {
            ProgressView(value: progress)
                .progressViewStyle(.circular)
                .tint(accent)
                .scaleEffect(1.6)
            Text("長時間露光中 \(camera.currentShutterSpeedText)")
                .font(.subheadline.bold())
                .foregroundStyle(.white)
                .lineLimit(1)
        }
        .padding(24)
        .background(Color.black.opacity(0.55), in: RoundedRectangle(cornerRadius: 16))
        .allowsHitTesting(false)
    }

    private var gridOverlay: some View {
        GeometryReader { geometry in
            Path { path in
                for fraction in gridMode.fractions {
                    let x = geometry.size.width * fraction
                    path.move(to: CGPoint(x: x, y: 0))
                    path.addLine(to: CGPoint(x: x, y: geometry.size.height))
                    let y = geometry.size.height * fraction
                    path.move(to: CGPoint(x: 0, y: y))
                    path.addLine(to: CGPoint(x: geometry.size.width, y: y))
                }
            }
            .stroke(Color.white.opacity(0.35), lineWidth: 0.5)
        }
        .ignoresSafeArea()
        .allowsHitTesting(false)
    }

    private var levelOverlay: some View {
        ZStack {
            // 固定の基準線
            HStack(spacing: 90) {
                Rectangle().frame(width: 24, height: 2)
                Rectangle().frame(width: 24, height: 2)
            }
            .foregroundStyle(Color.white.opacity(0.6))

            // 傾きに連動する線。水平になると緑になる。
            Rectangle()
                .frame(width: 64, height: 2)
                .foregroundStyle(level.isLevel ? Color.green : accent)
                .rotationEffect(.degrees(-level.rollDegrees))
        }
        .allowsHitTesting(false)
    }

    /// リアルタイム輝度ヒストグラム（右上）。
    private var histogramOverlay: some View {
        VStack {
            HStack {
                Spacer()
                Canvas { context, size in
                    let bins = camera.histogramBins
                    guard !bins.isEmpty else { return }
                    let barWidth = size.width / CGFloat(bins.count)
                    for (index, value) in bins.enumerated() {
                        let height = max(1, size.height * CGFloat(value))
                        let rect = CGRect(
                            x: CGFloat(index) * barWidth,
                            y: size.height - height,
                            width: max(barWidth - 0.5, 0.5),
                            height: height
                        )
                        context.fill(Path(rect), with: .color(.white.opacity(0.85)))
                    }
                }
                .frame(width: 128, height: 56)
                .padding(6)
                .background(Color.black.opacity(0.45), in: RoundedRectangle(cornerRadius: 8))
            }
            Spacer()
        }
        .padding(.horizontal, 16)
        .padding(.top, 56)
        .allowsHitTesting(false)
    }

    /// 撮影前に、印字される内容を仮表示する。
    private var stampPreviewOverlay: some View {
        TimelineView(.periodic(from: .now, by: 1)) { context in
            VStack(alignment: .trailing, spacing: 2) {
                Text(StampFormatFormatter.string(from: context.date,
                                         pattern: settingsStore.stampFormatPattern))
                Text("\(camera.currentShutterSpeedText)   \(camera.currentISOText)")
            }
            .font(.system(.footnote, design: settingsStore.timestampFont.swiftUIDesign).bold())
            .lineLimit(1)
            .minimumScaleFactor(0.6)
            .foregroundStyle(settingsStore.timestampColor)
            .shadow(color: settingsStore.timestampColor.opacity(0.8), radius: 4)
            .frame(maxWidth: .infinity, alignment: .trailing)
            .padding(.horizontal, 20)
            .padding(.bottom, 8)
        }
        .allowsHitTesting(false)
    }

    // MARK: - 操作パネル

    /// 調整パネル。上から下スワイプで表示、下から上スワイプで消える。
    private var adjustmentPanel: some View {
        VStack(spacing: 12) {
            // フェーズ3機能のトグル列（画面幅に収まるよう2段）
            VStack(spacing: 8) {
                HStack(spacing: 8) {
                    toggleChip("AE", isOn: !camera.isManualExposure) {
                        camera.applyAutoExposure()
                    }
                    toggleChip("MF", isOn: camera.isManualFocus) {
                        if camera.isManualFocus {
                            camera.applyAutoFocus()
                        } else {
                            camera.applyManualFocus()
                            camera.isFocusPeakingEnabled = true
                        }
                    }
                    toggleChip("WB", isOn: camera.isManualWhiteBalance) {
                        if camera.isManualWhiteBalance {
                            camera.applyAutoWhiteBalance()
                        } else {
                            camera.applyManualWhiteBalance()
                        }
                    }
                    toggleChip("ピーキング", isOn: camera.isFocusPeakingEnabled) {
                        camera.isFocusPeakingEnabled.toggle()
                    }
                    Spacer(minLength: 0)
                }
                HStack(spacing: 8) {
                    toggleChip("ヒストグラム", isOn: camera.isHistogramEnabled) {
                        camera.isHistogramEnabled.toggle()
                    }
                    formatMenu
                    aspectRatioMenu
                    Spacer(minLength: 0)
                }
            }
            .frame(maxWidth: .infinity)

            exposureSlider(
                title: "SS",
                valueText: camera.currentShutterSpeedText,
                index: $camera.shutterSpeedIndex,
                count: camera.availableShutterSpeeds.count
            )
            exposureSlider(
                title: "ISO",
                valueText: camera.currentISOText,
                index: $camera.isoIndex,
                count: camera.availableISOs.count
            )

            if camera.isManualFocus {
                manualSlider(
                    title: "MF",
                    valueText: camera.lensPosition < 0.5 ? "近" : "遠",
                    value: $camera.lensPosition,
                    range: 0...1
                ) {
                    camera.applyManualFocus()
                }
            }
            if camera.isManualWhiteBalance {
                manualSlider(
                    title: "WB",
                    valueText: camera.kelvinText,
                    value: $camera.kelvin,
                    range: 2500...8000
                ) {
                    camera.applyManualWhiteBalance()
                }
            }

            // 下から上スワイプ／タップで閉じるハンドル
            Capsule()
                .fill(Color.white.opacity(0.5))
                .frame(width: 44, height: 5)
                .frame(maxWidth: .infinity)
                .padding(.top, 2)
                .onTapGesture {
                    withAnimation(.easeInOut(duration: 0.25)) {
                        showsAdjustmentPanel = false
                    }
                }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 14)
        .frame(maxWidth: .infinity)
        .background(Color.black.opacity(0.65))
        .clipped()
        .gesture(
            DragGesture(minimumDistance: 40)
                .onEnded { value in
                    if value.translation.height < -60 {
                        withAnimation(.easeInOut(duration: 0.25)) {
                            showsAdjustmentPanel = false
                        }
                    }
                }
        )
    }

    private func toggleChip(_ title: String, isOn: Bool,
                            action: @escaping () -> Void) -> some View {
        Button(title, action: action)
            .font(.caption.bold())
            .lineLimit(1)
            .minimumScaleFactor(0.7)
            .padding(.horizontal, 12)
            .padding(.vertical, 7)
            .background(isOn ? accent : Color.white.opacity(0.18), in: Capsule())
            .foregroundStyle(isOn ? .black : .white)
    }

    private var aspectRatioMenu: some View {
        Menu {
            ForEach(PhotoAspectRatio.allCases) { ratio in
                Button {
                    settingsStore.aspectRatio = ratio
                } label: {
                    if settingsStore.aspectRatio == ratio {
                        Label(ratio.label, systemImage: "checkmark")
                    } else {
                        Text(ratio.label)
                    }
                }
            }
        } label: {
            Text("比率 \(settingsStore.aspectRatio.label)")
                .font(.caption.bold())
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                .padding(.horizontal, 12)
                .padding(.vertical, 7)
                .background(Color.white.opacity(0.18), in: Capsule())
                .foregroundStyle(.white)
        }
    }

    private var formatMenu: some View {
        Menu {
            ForEach(CaptureFormat.allCases) { format in
                Button {
                    camera.captureFormat = format
                } label: {
                    if camera.captureFormat == format {
                        Label(format.label, systemImage: "checkmark")
                    } else {
                        Text(format.label)
                    }
                }
                .disabled(!camera.isFormatAvailable(format))
            }
        } label: {
            Text(camera.isSilentShutterEnabled ? "JPEG（無音）" : camera.captureFormat.label)
                .font(.caption.bold())
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                .padding(.horizontal, 12)
                .padding(.vertical, 7)
                .background(Color.white.opacity(0.18), in: Capsule())
                .foregroundStyle(.white)
        }
    }

    private func manualSlider(title: String,
                              valueText: String,
                              value: Binding<Double>,
                              range: ClosedRange<Double>,
                              onChange: @escaping () -> Void) -> some View {
        HStack(spacing: 12) {
            Text(title)
                .font(.caption.bold())
                .foregroundStyle(.white)
                .frame(width: 34, alignment: .leading)
            Slider(
                value: Binding(
                    get: { value.wrappedValue },
                    set: { newValue in
                        value.wrappedValue = newValue
                        onChange()
                    }
                ),
                in: range
            )
            .tint(accent)
            Text(valueText)
                .font(.system(.subheadline, design: .monospaced).bold())
                .foregroundStyle(accent)
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.6)
                .frame(width: 80, height: 24, alignment: .trailing)
        }
    }

    private func exposureSlider(title: String,
                                valueText: String,
                                index: Binding<Double>,
                                count: Int) -> some View {
        HStack(spacing: 12) {
            Text(title)
                .font(.caption.bold())
                .foregroundStyle(.white)
                .frame(width: 34, alignment: .leading)

            Slider(
                value: Binding(
                    get: { index.wrappedValue },
                    set: { newValue in
                        index.wrappedValue = newValue
                        camera.applyManualExposure()
                    }
                ),
                in: 0...Double(max(count - 1, 1)),
                step: 1
            )
            .tint(accent)
            .disabled(count <= 1)

            Text(valueText)
                .font(.system(.subheadline, design: .monospaced).bold())
                .foregroundStyle(accent)
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.6)
                .frame(width: 80, height: 24, alignment: .trailing)
        }
    }

    private var permissionDeniedView: some View {
        VStack(spacing: 16) {
            Image(systemName: "camera.fill")
                .font(.largeTitle)
                .foregroundStyle(accent)
            Text("カメラへのアクセスが許可されていません")
                .font(.headline)
                .foregroundStyle(.white)
            Text("設定アプリから Pro Camera のカメラを許可してください。")
                .font(.subheadline)
                .foregroundStyle(.white.opacity(0.7))
                .multilineTextAlignment(.center)
            Button("設定を開く") {
                if let url = URL(string: UIApplication.openSettingsURLString) {
                    UIApplication.shared.open(url)
                }
            }
            .buttonStyle(.borderedProminent)
            .tint(accent)
        }
        .padding(32)
    }
}

/// 設定画面（右上の歯車ボタンから開く）。
struct SettingsView: View {
    @ObservedObject var store: SettingsStore
    @ObservedObject var camera: CameraManager
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    ColorPicker("アクセントカラー", selection: $store.accentColor,
                                supportsOpacity: false)
                    accentSwatches
                } header: {
                    Text("外観")
                } footer: {
                    Text("ボタンやスライダーなど、アプリ全体の色が変わります。")
                }

                Section {
                    Toggle("無音シャッター", isOn: silentBinding)
                        .tint(store.accentColor)
                    Toggle("撮影後にプレビュー", isOn: $store.previewAfterCapture)
                        .tint(store.accentColor)
                    Picker("撮影比率", selection: $store.aspectRatio) {
                        ForEach(PhotoAspectRatio.allCases) { ratio in
                            Text(ratio.label).tag(ratio)
                        }
                    }
                    .pickerStyle(.segmented)
                    Picker("保存先", selection: $store.saveDestination) {
                        ForEach(SaveDestination.allCases) { destination in
                            Text(destination.label).tag(destination)
                        }
                    }
                    .pickerStyle(.segmented)
                } header: {
                    Text("撮影")
                } footer: {
                    Text("無音はデフォルトONです。無音時はビデオフレームから画像を作るため解像度が下がり、RAW / ProRAW は使えません。プレビューをOFFにすると、撮った写真はそのまま保存先へ書き出されます。アプリ内保存の写真は左下のサムネイルから見られます。")
                }

                Section {
                    TextField("YYYY/MM/DD hh:mm:ss", text: $store.stampFormatPattern)
                        .font(.system(.body, design: .monospaced))
                        .autocorrectionDisabled()
                        .textInputAutocapitalization(.never)
                        .keyboardType(.asciiCapable)
                    presetChips
                    ColorPicker("カラー", selection: $store.timestampColor,
                                supportsOpacity: false)
                    Picker("フォント", selection: $store.timestampFont) {
                        ForEach(StampFont.allCases) { font in
                            Text(font.label).tag(font)
                        }
                    }
                    LabeledContent("プレビュー") {
                        Text(StampFormatFormatter.string(
                            from: Date(), pattern: store.stampFormatPattern))
                            .font(.system(.body,
                                          design: store.timestampFont.swiftUIDesign).bold())
                            .foregroundStyle(store.timestampColor)
                            .lineLimit(1)
                            .minimumScaleFactor(0.6)
                    }
                } header: {
                    Text("タイムスタンプ")
                } footer: {
                    Text("形式は自由に入力できます。YYYY=年、MM=月、DD=日、HH=時（24時間）、hh=時（12時間）、mm=分、ss=秒。その他の文字はそのまま表示されます。撮影画面の仮表示と、保存時に焼き込むタイムスタンプの両方に反映されます。")
                }
            }
            .tint(store.accentColor)
            .navigationTitle("設定")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完了") { dismiss() }
                }
            }
        }
        .preferredColorScheme(.dark)
    }

    private var accentSwatches: some View {
        HStack(spacing: 12) {
            ForEach(["FF8C1A", "FF3B30", "FF2D92", "AF52DE",
                     "0A84FF", "64D2FF", "30D158", "FFD60A"], id: \.self) { hex in
                Button {
                    store.accentColor = Color(hex: hex)
                } label: {
                    Circle()
                        .fill(Color(hex: hex))
                        .frame(width: 30, height: 30)
                        .overlay {
                            if store.accentColor.hexString == hex {
                                Circle().stroke(Color.white, lineWidth: 2)
                            }
                        }
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.vertical, 4)
    }

    private var presetChips: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(StampFormatFormatter.presets, id: \.self) { preset in
                    Button(preset) {
                        store.stampFormatPattern = preset
                    }
                    .font(.system(.caption, design: .monospaced))
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(
                        store.stampFormatPattern == preset
                            ? store.accentColor : Color.white.opacity(0.15),
                        in: Capsule()
                    )
                    .foregroundStyle(store.stampFormatPattern == preset
                                     ? .black : .white)
                    .buttonStyle(.plain)
                }
            }
            .padding(.vertical, 4)
        }
    }

    private var silentBinding: Binding<Bool> {
        Binding(
            get: { store.isSilentShutterEnabled },
            set: { newValue in
                store.isSilentShutterEnabled = newValue
                camera.isSilentShutterEnabled = newValue
            }
        )
    }
}

/// アプリ内に保存した写真の一覧（左下サムネイルから開く）。
struct GalleryView: View {
    let accent: Color
    @Environment(\.dismiss) private var dismiss
    @State private var photos: [InAppPhoto] = []
    @State private var selected: InAppPhoto?

    private let columns = Array(repeating: GridItem(.flexible(), spacing: 2),
                                count: 3)

    var body: some View {
        NavigationStack {
            Group {
                if photos.isEmpty {
                    VStack(spacing: 12) {
                        Image(systemName: "photo.on.rectangle")
                            .font(.largeTitle)
                            .foregroundStyle(accent)
                        Text("アプリ内に保存された写真はありません")
                            .font(.headline)
                        Text("設定で保存先を「アプリ内」にすると、ここに保存されます。")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                    }
                    .padding(32)
                } else {
                    ScrollView {
                        LazyVGrid(columns: columns, spacing: 2) {
                            ForEach(photos) { photo in
                                Button {
                                    selected = photo
                                } label: {
                                    Color.clear
                                        .aspectRatio(1, contentMode: .fit)
                                        .overlay {
                                            if let image = AppPhotoStore.image(for: photo) {
                                                Image(uiImage: image)
                                                    .resizable()
                                                    .scaledToFill()
                                            } else {
                                                Color.white.opacity(0.1)
                                            }
                                        }
                                        .clipped()
                                        .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                }
            }
            .background(Color.black)
            .navigationTitle("アプリ内の写真")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完了") { dismiss() }
                }
            }
            .fullScreenCover(item: $selected) { photo in
                InAppPhotoDetailView(photos: photos, initialPhoto: photo,
                                     accent: accent) {
                    photos = AppPhotoStore.loadAll()
                }
            }
            .onAppear {
                photos = AppPhotoStore.loadAll()
            }
        }
        .preferredColorScheme(.dark)
    }
}

struct InAppPhotoDetailView: View {
    let accent: Color
    var onChange: () -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var photos: [InAppPhoto]
    @State private var index: Int
    @State private var message: String?

    init(photos: [InAppPhoto], initialPhoto: InAppPhoto,
         accent: Color, onChange: @escaping () -> Void) {
        self.accent = accent
        self.onChange = onChange
        _photos = State(initialValue: photos)
        _index = State(initialValue: photos.firstIndex(where: { $0.id == initialPhoto.id }) ?? 0)
    }

    private var currentPhoto: InAppPhoto? {
        photos.indices.contains(index) ? photos[index] : nil
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 12) {
                // 左右スワイプで前後の写真へ
                TabView(selection: $index) {
                    ForEach(Array(photos.enumerated()), id: \.element.id) { offset, photo in
                        VStack(spacing: 12) {
                            if let image = AppPhotoStore.image(for: photo) {
                                Image(uiImage: image)
                                    .resizable()
                                    .scaledToFit()
                                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                            } else {
                                Color.white.opacity(0.1)
                                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                            }
                            Text("\(photo.shutterSpeedText)   \(photo.isoText)   \(photo.lensText)")
                                .font(.system(.subheadline, design: .monospaced))
                                .lineLimit(1)
                                .minimumScaleFactor(0.6)
                                .foregroundStyle(.secondary)
                        }
                        .tag(offset)
                    }
                }
                .tabViewStyle(.page(indexDisplayMode: .never))

                Text("\(min(index + 1, photos.count)) / \(photos.count)")
                    .font(.system(.caption, design: .monospaced))
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
                if let message {
                    Text(message)
                        .font(.subheadline)
                        .foregroundStyle(accent)
                }
                HStack(spacing: 16) {
                    Button {
                        saveToCameraRoll()
                    } label: {
                        Label("カメラロールへ保存", systemImage: "square.and.arrow.down")
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(accent)

                    Button(role: .destructive) {
                        deleteCurrent()
                    } label: {
                        Label("削除", systemImage: "trash")
                    }
                    .buttonStyle(.bordered)
                }
                .padding(.bottom, 16)
            }
            .background(Color.black)
            .navigationTitle("写真")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完了") { dismiss() }
                }
            }
        }
        .preferredColorScheme(.dark)
    }

    private func deleteCurrent() {
        guard let photo = currentPhoto else { return }
        AppPhotoStore.delete(photo)
        photos.removeAll { $0.id == photo.id }
        onChange()
        message = nil
        if photos.isEmpty {
            dismiss()
        } else if index >= photos.count {
            index = photos.count - 1
        }
    }

    private func saveToCameraRoll() {
        guard let photo = currentPhoto,
              let image = AppPhotoStore.image(for: photo) else { return }
        Task {
            do {
                // RAW / ProRAW の DNG がある場合は一緒に保存する。
                try await PhotoLibrarySaver.save(image,
                                                 dngData: AppPhotoStore.dngData(for: photo))
                message = "カメラロールへ保存しました"
            } catch {
                message = error.localizedDescription
            }
        }
    }
}
