import SwiftUI

/// プレビュー・書き出し画面。
/// 元画像は保持したまま、スタンプの有無とデザインを切り替えて保存できる。
struct PreviewExportView: View {
    let photo: CapturedPhotoData

    @Environment(\.dismiss) private var dismiss
    @StateObject private var settingsStore = SettingsStore()
    @State private var settings: StampSettings

    init(photo: CapturedPhotoData) {
        self.photo = photo
        var initial = StampSettings()
        // 設定画面で選んだ形式・カラー・フォントを初期値にする。
        let store = SettingsStore()
        initial.formatPattern = store.stampFormatPattern
        initial.timestampColor = store.timestampColor
        initial.font = store.timestampFont
        _settings = State(initialValue: initial)
    }
    @State private var isSaving = false
    @State private var didSave = false
    @State private var errorMessage: String?

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                photoPreview
                controls
            }
            .background(Color.black)
            .navigationTitle("プレビュー")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("撮り直し") { dismiss() }
                        .disabled(isSaving)
                }
            }
            .alert("保存しました", isPresented: $didSave) {
                Button("撮影に戻る") { dismiss() }
            } message: {
                Text(saveMessage)
            }
            .alert("保存できませんでした", isPresented: errorBinding) {
                Button("OK", role: .cancel) { errorMessage = nil }
            } message: {
                Text(errorMessage ?? "")
            }
        }
        .preferredColorScheme(.dark)
    }

    private var saveMessage: String {
        let destination = settingsStore.saveDestination.label
        var message = settings.isEnabled
            ? "タイムスタンプありで\(destination)へ保存しました。"
            : "タイムスタンプなしで\(destination)へ保存しました。"
        if photo.dngData != nil {
            message += "\n\(photo.format.label)（DNG）は無加工で一緒に保存されています。"
        }
        return message
    }

    private var errorBinding: Binding<Bool> {
        Binding(
            get: { errorMessage != nil },
            set: { if !$0 { errorMessage = nil } }
        )
    }

    // MARK: - 写真とスタンプのオーバーレイ

    private var photoPreview: some View {
        ZStack(alignment: settings.position == .bottomRight
               ? .bottomTrailing : .bottomLeading) {
            Image(uiImage: photo.rawImage)
                .resizable()
                .scaledToFit()
                .frame(maxWidth: .infinity, maxHeight: .infinity)

            if settings.isEnabled {
                VStack(
                    alignment: settings.position == .bottomRight ? .trailing : .leading,
                    spacing: 2
                ) {
                    ForEach(settings.lines(for: photo), id: \.self) { line in
                        Text(line)
                            .lineLimit(1)
                            .minimumScaleFactor(0.5)
                    }
                }
                .font(.system(.subheadline, design: settings.font.swiftUIDesign).bold())
                .foregroundStyle(settings.style == .classic ? settings.timestampColor : Color.white)
                .shadow(color: settings.style == .classic
                        ? settings.timestampColor.opacity(0.9) : .black.opacity(0.9),
                        radius: 4)
                .padding(16)
            }
        }
        .frame(maxHeight: .infinity)
    }

    // MARK: - 設定と保存

    private var controls: some View {
        Form {
            Section {
                Toggle("タイムスタンプ", isOn: $settings.isEnabled)
                    .tint(settingsStore.accentColor)
                if photo.dngData != nil {
                    Label("\(photo.format.label)（DNG）も無加工で保存されます",
                          systemImage: "doc.fill")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }

            if settings.isEnabled {
                Section("デザイン") {
                    Picker("スタイル", selection: $settings.style) {
                        ForEach(StampStyle.allCases) { style in
                            Text(style.label).tag(style)
                        }
                    }
                    .pickerStyle(.segmented)

                    Picker("位置", selection: $settings.position) {
                        ForEach(StampPosition.allCases) { position in
                            Text(position.label).tag(position)
                        }
                    }
                    .pickerStyle(.segmented)
                }

                Section("印字項目") {
                    Toggle("撮影日時", isOn: $settings.showsDate)
                    Toggle("シャッタースピード（\(photo.shutterSpeedText)）",
                           isOn: $settings.showsShutterSpeed)
                    Toggle("ISO感度（\(photo.isoText)）", isOn: $settings.showsISO)
                    Toggle("レンズ（\(photo.lensText)）", isOn: $settings.showsLens)
                }
            }

            Section {
                Button {
                    save()
                } label: {
                    HStack {
                        Spacer()
                        if isSaving {
                            ProgressView()
                        } else {
                            Label("\(settingsStore.saveDestination.label)へ保存",
                                  systemImage: "square.and.arrow.down")
                                .font(.headline)
                        }
                        Spacer()
                    }
                }
                .disabled(isSaving)
            }
        }
        .scrollContentBackground(.hidden)
    }

    private func save() {
        isSaving = true
        Task {
            do {
                try await PhotoSaveService.save(
                    photo: photo, settings: settings,
                    destination: settingsStore.saveDestination)
                didSave = true
            } catch {
                errorMessage = error.localizedDescription
            }
            isSaving = false
        }
    }
}
