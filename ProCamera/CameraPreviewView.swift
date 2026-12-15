import CoreImage
import MetalKit
import SwiftUI
import UIKit

/// ビデオフレーム（CIImage）を Metal で描画するプレビュー。
/// フォーカスピーキング加工後のフレームもそのまま表示できる。
/// タップ位置はキャプチャデバイス座標（0.0〜1.0）に変換して返す。
struct CameraPreviewView: UIViewRepresentable {
    let frameStore: FrameStore
    /// インカメのプレビューは鏡像表示のため、タップ座標の変換が変わる。
    var isFrontCamera: Bool = false
    var onTap: (CGPoint) -> Void

    func makeUIView(context: Context) -> PreviewMTKView {
        let view = PreviewMTKView(frame: .zero, device: MTLCreateSystemDefaultDevice())
        view.onTap = onTap
        view.isFrontCamera = isFrontCamera
        frameStore.onFrame = { [weak view] image in
            DispatchQueue.main.async {
                view?.display(image)
            }
        }
        return view
    }

    func updateUIView(_ uiView: PreviewMTKView, context: Context) {
        uiView.onTap = onTap
        uiView.isFrontCamera = isFrontCamera
    }

    final class PreviewMTKView: MTKView {
        var onTap: ((CGPoint) -> Void)?
        var isFrontCamera = false

        private var currentImage: CIImage?
        private lazy var ciContext: CIContext? = {
            guard let device else { return nil }
            return CIContext(mtlDevice: device)
        }()
        private lazy var commandQueue: MTLCommandQueue? = device?.makeCommandQueue()

        override init(frame frameRect: CGRect, device: MTLDevice?) {
            super.init(frame: frameRect, device: device)
            framebufferOnly = false
            isPaused = true
            enableSetNeedsDisplay = true
            backgroundColor = .black
            let tap = UITapGestureRecognizer(target: self, action: #selector(handleTap(_:)))
            addGestureRecognizer(tap)
        }

        @available(*, unavailable)
        required init(coder: NSCoder) {
            fatalError("init(coder:) has not been implemented")
        }

        func display(_ image: CIImage) {
            currentImage = image
            setNeedsDisplay()
        }

        override func draw(_ rect: CGRect) {
            guard let image = currentImage,
                  let ciContext,
                  let commandQueue,
                  let drawable = currentDrawable,
                  let commandBuffer = commandQueue.makeCommandBuffer() else { return }

            // aspectFill で中央を切り取る。
            let targetSize = drawable.texture.width > 0
                ? CGSize(width: drawable.texture.width, height: drawable.texture.height)
                : bounds.size
            let scale = max(targetSize.width / image.extent.width,
                            targetSize.height / image.extent.height)
            let scaledWidth = image.extent.width * scale
            let scaledHeight = image.extent.height * scale
            let transform = CGAffineTransform(
                a: scale, b: 0, c: 0, d: scale,
                tx: (targetSize.width - scaledWidth) / 2,
                ty: (targetSize.height - scaledHeight) / 2
            )
            let transformed = image.transformed(by: transform)

            ciContext.render(
                transformed,
                to: drawable.texture,
                commandBuffer: commandBuffer,
                bounds: CGRect(origin: .zero, size: targetSize),
                colorSpace: CGColorSpaceCreateDeviceRGB()
            )
            commandBuffer.present(drawable)
            commandBuffer.commit()
        }

        @objc private func handleTap(_ gesture: UITapGestureRecognizer) {
            let location = gesture.location(in: self)
            guard bounds.width > 0, bounds.height > 0 else { return }
            // 縦持ち: デバイス座標は横向きセンサー基準のため軸を入れ替える。
            // インカメは鏡像表示なので、横方向の反転が逆になる。
            let devicePoint = CGPoint(
                x: location.y / bounds.height,
                y: isFrontCamera
                    ? location.x / bounds.width
                    : 1.0 - location.x / bounds.width
            )
            onTap?(devicePoint)
        }
    }
}
