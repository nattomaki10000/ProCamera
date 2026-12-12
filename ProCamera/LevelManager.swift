import Combine
import CoreMotion
import Foundation

/// デジタル水準器。端末の傾き（roll）を度数で公開する。
final class LevelManager: ObservableObject {
    @Published private(set) var rollDegrees: Double = 0

    var isLevel: Bool { abs(rollDegrees) < 1.0 }

    private let motionManager = CMMotionManager()

    func start() {
        guard motionManager.isDeviceMotionAvailable,
              !motionManager.isDeviceMotionActive else { return }
        motionManager.deviceMotionUpdateInterval = 1.0 / 30.0
        motionManager.startDeviceMotionUpdates(to: .main) { [weak self] motion, _ in
            guard let self, let gravity = motion?.gravity else { return }
            // 縦持ちで水平なとき gravity は (0, -1, 0) 付近になる。
            self.rollDegrees = atan2(gravity.x, -gravity.y) * 180.0 / .pi
        }
    }

    func stop() {
        motionManager.stopDeviceMotionUpdates()
    }
}
