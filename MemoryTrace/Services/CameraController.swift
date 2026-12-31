import AVFoundation
import Combine
import UIKit

/// 相机控制：授权、会话配置、预览旋转、拍照（可选加水印）、切换镜头、手电筒
final class CameraController: NSObject, ObservableObject {
    enum AuthState: Equatable {
        case unknown
        case authorized
        case denied
    }

    let session = AVCaptureSession()
    private let sessionQueue = DispatchQueue(label: "local.memorytrace.camera.session")
    private let photoOutput = AVCapturePhotoOutput()
    private var currentInput: AVCaptureDeviceInput?
    private var isConfigured = false
    private var captureCompletion: ((UIImage?) -> Void)?

    @Published var authState: AuthState = .unknown
    @Published var isSessionRunning = false
    @Published var isCapturing = false
    @Published var isTorchOn = false

    private let stateLock = NSLock()
    private var watermarkFlag = false
    private var torchFlag = false

    /// 拍照后是否叠加时间水印（由调用方按设置赋值；加锁避免与拍照回调线程竞争）
    var watermarkEnabled: Bool {
        get {
            stateLock.lock()
            defer { stateLock.unlock() }
            return watermarkFlag
        }
        set {
            stateLock.lock()
            watermarkFlag = newValue
            stateLock.unlock()
        }
    }

    /// 供拍照线程安全读取当前是否开启闪光灯
    private func currentTorchState() -> Bool {
        stateLock.lock()
        defer { stateLock.unlock() }
        return torchFlag
    }

    /// 同步更新内部状态，并只在主线程刷新 @Published 属性
    private func publishTorchState(_ value: Bool) {
        stateLock.lock()
        torchFlag = value
        stateLock.unlock()
        if Thread.isMainThread {
            isTorchOn = value
        } else {
            DispatchQueue.main.async { self.isTorchOn = value }
        }
    }

    // MARK: - 授权

    func prepareAuthorization() {
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized:
            DispatchQueue.main.async { self.authState = .authorized }
        case .notDetermined:
            AVCaptureDevice.requestAccess(for: .video) { [weak self] granted in
                DispatchQueue.main.async {
                    self?.authState = granted ? .authorized : .denied
                }
            }
        default:
            DispatchQueue.main.async { self.authState = .denied }
        }
    }

    // MARK: - 会话生命周期

    func start() {
        guard authState == .authorized else { return }
        sessionQueue.async { [weak self] in
            guard let self else { return }
            self.configureIfNeeded()
            if !self.session.isRunning {
                self.session.startRunning()
            }
            let running = self.session.isRunning
            DispatchQueue.main.async { self.isSessionRunning = running }
        }
    }

    func stop() {
        sessionQueue.async { [weak self] in
            guard let self else { return }
            self.turnOffTorchIfNeeded()
            if self.session.isRunning {
                self.session.stopRunning()
            }
            self.publishTorchState(false)
            DispatchQueue.main.async {
                self.isSessionRunning = false
            }
        }
    }

    private func configureIfNeeded() {
        guard !isConfigured else { return }
        session.beginConfiguration()
        if session.canSetSessionPreset(.photo) {
            session.sessionPreset = .photo
        }
        if let device = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .back),
           let input = try? AVCaptureDeviceInput(device: device),
           session.canAddInput(input) {
            session.addInput(input)
            currentInput = input
        }
        if session.canAddOutput(photoOutput) {
            session.addOutput(photoOutput)
        }
        applyPortraitRotation()
        session.commitConfiguration()
        isConfigured = true
    }

    /// 竖屏应用：把输出连接旋转 90°，保证拍出来的照片是正向的
    private func applyPortraitRotation() {
        guard let connection = photoOutput.connection(with: .video) else { return }
        if connection.isVideoRotationAngleSupported(90) {
            connection.videoRotationAngle = 90
        }
    }

    // MARK: - 拍照

    func capture(completion: @escaping (UIImage?) -> Void) {
        DispatchQueue.main.async {
            self.isCapturing = true
            self.captureCompletion = completion
        }
        sessionQueue.async { [weak self] in
            guard let self, self.session.isRunning else {
                DispatchQueue.main.async {
                    self?.isCapturing = false
                    self?.captureCompletion?(nil)
                    self?.captureCompletion = nil
                }
                return
            }
            let settings = AVCapturePhotoSettings()
            if self.currentTorchState(), self.photoOutput.supportedFlashModes.contains(.on) {
                settings.flashMode = .on
            }
            self.photoOutput.capturePhoto(with: settings, delegate: self)
        }
    }

    // MARK: - 镜头与手电筒

    func switchCamera() {
        sessionQueue.async { [weak self] in
            guard let self, let current = self.currentInput else { return }
            self.turnOffTorchIfNeeded()
            let newPosition: AVCaptureDevice.Position = current.device.position == .back ? .front : .back
            guard let device = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: newPosition),
                  let newInput = try? AVCaptureDeviceInput(device: device) else { return }

            self.session.beginConfiguration()
            self.session.removeInput(current)
            if self.session.canAddInput(newInput) {
                self.session.addInput(newInput)
                self.currentInput = newInput
            } else {
                self.session.addInput(current)
            }
            self.applyPortraitRotation()
            self.session.commitConfiguration()
            self.publishTorchState(false)
        }
    }

    func toggleTorch() {
        guard let device = currentInput?.device, device.hasTorch, device.isTorchAvailable else { return }
        let newValue = !isTorchOn
        do {
            try device.lockForConfiguration()
            device.torchMode = newValue ? .on : .off
            device.unlockForConfiguration()
            publishTorchState(newValue)
        } catch {
            // 设备不支持时保持原状
        }
    }

    private func turnOffTorchIfNeeded() {
        guard let device = currentInput?.device, device.hasTorch, device.torchMode == .on else { return }
        try? device.lockForConfiguration()
        device.torchMode = .off
        device.unlockForConfiguration()
    }
}

// MARK: - AVCapturePhotoCaptureDelegate

extension CameraController: AVCapturePhotoCaptureDelegate {
    func photoOutput(_ output: AVCapturePhotoOutput, didFinishProcessingPhoto photo: AVCapturePhoto, error: Error?) {
        var result: UIImage?
        if error == nil, let data = photo.fileDataRepresentation(), let image = UIImage(data: data) {
            result = watermarkEnabled ? ImageUtils.addTimestamp(to: image, date: Date()) : image
        }
        DispatchQueue.main.async {
            self.isCapturing = false
            self.captureCompletion?(result)
            self.captureCompletion = nil
        }
    }
}
