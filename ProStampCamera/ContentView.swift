import AVFoundation
import SwiftUI
import UIKit

/// 撮影画面（メイン画面）。
struct ContentView: View {
    @StateObject private var camera = CameraManager()
    @StateObject private var level = LevelManager()
    @State private var gridMode: GridMode = .thirds
    @State private var showsStampPreview = true

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()

            if camera.authorizationStatus == .denied
                || camera.authorizationStatus == .restricted {
                permissionDeniedView
            } else {
                CameraPreviewView(frameStore: camera.frameStore) { point in
                    camera.focus(at: point)
                }
                .ignoresSafeArea()

                gridOverlay
                levelOverlay
                if camera.isHistogramEnabled {
                    histogramOverlay
                }

                VStack {
                    topBar
                    Spacer()
                    if showsStampPreview {
                        stampPreviewOverlay
                    }
                    controlPanel
                }
            }
        }
        .onAppear {
            camera.start()
            level.start()
        }
        .onDisappear {
            level.stop()
        }
        .fullScreenCover(item: $camera.capturedPhoto) { photo in
            PreviewExportView(photo: photo)
        }
        .alert("エラー", isPresented: errorBinding) {
            Button("OK", role: .cancel) { camera.errorMessage = nil }
        } message: {
            Text(camera.errorMessage ?? "")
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
        HStack(spacing: 12) {
            // レンズ切り替え
            HStack(spacing: 4) {
                ForEach(camera.availableLenses) { lens in
                    Button(lens.label) {
                        camera.selectLens(lens)
                    }
                    .font(.caption.bold())
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(
                        camera.selectedLensID == lens.id
                            ? Color.orange : Color.white.opacity(0.18),
                        in: Capsule()
                    )
                    .foregroundStyle(camera.selectedLensID == lens.id ? .black : .white)
                }
            }

            Spacer()

            Text(camera.isManualExposure ? "M" : "AE")
                .font(.caption.bold())
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(camera.isManualExposure ? Color.orange : Color.green,
                            in: Capsule())
                .foregroundStyle(.black)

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
                    .background(Color.white.opacity(0.18), in: Circle())
            }
        }
        .padding(.horizontal, 16)
        .padding(.top, 8)
    }

    // MARK: - オーバーレイ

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
                .foregroundStyle(level.isLevel ? Color.green : Color.orange)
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
                Text(context.date, format: .dateTime
                    .year().month().day().hour().minute().second())
                Text("\(camera.currentShutterSpeedText)   \(camera.currentISOText)")
            }
            .font(.system(.footnote, design: .monospaced).bold())
            .foregroundStyle(Color.orange)
            .shadow(color: .orange.opacity(0.8), radius: 4)
            .frame(maxWidth: .infinity, alignment: .trailing)
            .padding(.horizontal, 20)
            .padding(.bottom, 8)
        }
        .allowsHitTesting(false)
    }

    // MARK: - 操作パネル

    private var controlPanel: some View {
        VStack(spacing: 12) {
            // フェーズ3機能のトグル列
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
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
                    toggleChip("ヒストグラム", isOn: camera.isHistogramEnabled) {
                        camera.isHistogramEnabled.toggle()
                    }
                    toggleChip("無音", isOn: camera.isSilentShutterEnabled) {
                        camera.isSilentShutterEnabled.toggle()
                    }
                    formatMenu
                }
                .padding(.horizontal, 2)
            }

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

            HStack {
                Button("AE") {
                    camera.applyAutoExposure()
                }
                .font(.headline)
                .frame(width: 56, height: 44)
                .background(Color.white.opacity(0.18), in: RoundedRectangle(cornerRadius: 10))
                .foregroundStyle(.white)

                Spacer()

                Button {
                    camera.capturePhoto()
                } label: {
                    ZStack {
                        Circle()
                            .stroke(Color.white, lineWidth: 4)
                            .frame(width: 72, height: 72)
                        Circle()
                            .fill(camera.isSilentShutterEnabled ? Color.orange : Color.white)
                            .frame(width: 58, height: 58)
                    }
                }
                .accessibilityLabel(camera.isSilentShutterEnabled ? "無音シャッター" : "シャッター")

                Spacer()
                Color.clear.frame(width: 56, height: 44)
            }
        }
        .padding(16)
        .background(Color.black.opacity(0.55))
    }

    private func toggleChip(_ title: String, isOn: Bool,
                            action: @escaping () -> Void) -> some View {
        Button(title, action: action)
            .font(.caption.bold())
            .padding(.horizontal, 12)
            .padding(.vertical, 7)
            .background(isOn ? Color.orange : Color.white.opacity(0.18), in: Capsule())
            .foregroundStyle(isOn ? .black : .white)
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
            .tint(.orange)
            Text(valueText)
                .font(.system(.subheadline, design: .monospaced).bold())
                .foregroundStyle(.orange)
                .frame(width: 76, alignment: .trailing)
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
            .tint(.orange)
            .disabled(count <= 1)

            Text(valueText)
                .font(.system(.subheadline, design: .monospaced).bold())
                .foregroundStyle(.orange)
                .frame(width: 76, alignment: .trailing)
        }
    }

    private var permissionDeniedView: some View {
        VStack(spacing: 16) {
            Image(systemName: "camera.fill")
                .font(.largeTitle)
                .foregroundStyle(.orange)
            Text("カメラへのアクセスが許可されていません")
                .font(.headline)
                .foregroundStyle(.white)
            Text("設定アプリから ProStamp Camera のカメラを許可してください。")
                .font(.subheadline)
                .foregroundStyle(.white.opacity(0.7))
                .multilineTextAlignment(.center)
            Button("設定を開く") {
                if let url = URL(string: UIApplication.openSettingsURLString) {
                    UIApplication.shared.open(url)
                }
            }
            .buttonStyle(.borderedProminent)
            .tint(.orange)
        }
        .padding(32)
    }
}
