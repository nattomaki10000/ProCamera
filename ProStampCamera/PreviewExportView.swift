import SwiftUI

/// プレビュー・書き出し画面。
/// 元画像は保持したまま、スタンプの有無とデザインを切り替えて保存できる。
struct PreviewExportView: View {
    let photo: CapturedPhotoData

    @Environment(\.dismiss) private var dismiss
    @State private var settings = StampSettings()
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
        var message = settings.isEnabled
            ? "タイムスタンプありで写真アプリへ保存しました。"
            : "タイムスタンプなしで写真アプリへ保存しました。"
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
                    }
                }
                .font(.system(.subheadline, design: .monospaced).bold())
                .foregroundStyle(settings.style == .classic ? Color.orange : Color.white)
                .shadow(color: settings.style == .classic
                        ? .orange.opacity(0.9) : .black.opacity(0.9),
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
                    .tint(.orange)
                if photo.dngData != nil {
                    Label("\(photo.format.label)（DNG）も無加工で保存されます",
                          systemImage: "doc.badge.gearshape")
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
                            Label("写真アプリへ保存", systemImage: "square.and.arrow.down")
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
        let image = settings.isEnabled
            ? StampRenderer.render(photo: photo, settings: settings)
            : photo.rawImage
        Task {
            do {
                try await PhotoLibrarySaver.save(image, dngData: photo.dngData)
                didSave = true
            } catch {
                errorMessage = error.localizedDescription
            }
            isSaving = false
        }
    }
}
