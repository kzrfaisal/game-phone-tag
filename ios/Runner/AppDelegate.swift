import UIKit
import Flutter
import AVFoundation

@main
@objc class AppDelegate: FlutterAppDelegate {

    // MARK: - Camera
    var captureSession: AVCaptureSession?
    var videoOutput: AVCaptureVideoDataOutput?
    var cameraDevice: AVCaptureDevice?

    // MARK: - Fairness & Detection State
    var ambientBrightness: Float = 0
    var flashState = 0
    var lastFlashTime: CFTimeInterval = 0
    var flashStartTime: CFTimeInterval = 0
    var hitCooldown = false
    let hitCooldownTime: TimeInterval = 2
    var ignoreHitsUntil: CFTimeInterval = 0

    // MARK: - Detection Tuning (IMPORTANT)
    let minAbsoluteBrightness: Float = 80        // floor even in dark rooms
    let relativeJump: Float = 25                 // must exceed ambient
    let maxFlashDuration: CFTimeInterval = 0.35 // reject wall reflections

    override func application(
        _ application: UIApplication,
        didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
    ) -> Bool {

        GeneratedPluginRegistrant.register(with: self)

        let controller = window?.rootViewController as! FlutterViewController
        let channel = FlutterMethodChannel(
            name: "phone_tag/light",
            binaryMessenger: controller.binaryMessenger
        )

        channel.setMethodCallHandler { [weak self] call, result in
            switch call.method {
            case "startCamera":
                self?.startCamera()
                result(nil)

            case "shoot":
                self?.fireFlashOnce()
                result(nil)

            default:
                result(FlutterMethodNotImplemented)
            }
        }

        return super.application(application, didFinishLaunchingWithOptions: launchOptions)
    }

    // MARK: - Start Camera (BACK)
    func startCamera() {
        if captureSession != nil { return }

        let session = AVCaptureSession()
        session.sessionPreset = .medium

        guard
            let device = AVCaptureDevice.default(
                .builtInWideAngleCamera,
                for: .video,
                position: .back
            ),
            let input = try? AVCaptureDeviceInput(device: device)
        else {
            print("❌ Failed to access back camera")
            return
        }

        cameraDevice = device

        let output = AVCaptureVideoDataOutput()
        output.videoSettings = [
            kCVPixelBufferPixelFormatTypeKey as String:
                kCVPixelFormatType_420YpCbCr8BiPlanarFullRange
        ]

        output.setSampleBufferDelegate(
            self,
            queue: DispatchQueue(label: "cameraQueue")
        )

        if session.canAddInput(input) { session.addInput(input) }
        if session.canAddOutput(output) { session.addOutput(output) }

        captureSession = session
        videoOutput = output

        session.startRunning()
        print("✅ iOS camera started (BACK)")
    }

    // MARK: - Torch Pulse (ON–OFF–ON)
    func fireFlashOnce() {
        guard
            let device = cameraDevice,
            device.hasTorch,
            device.isTorchModeSupported(.on)
        else {
            print("❌ Torch not available")
            return
        }

        ignoreHitsUntil = CACurrentMediaTime() + 0.8

        func torchOn() {
            do {
                try device.lockForConfiguration()
                try device.setTorchModeOn(level: 1.0)
                device.unlockForConfiguration()
                print("🔦 FLASH ON")
            } catch {
                print("❌ Torch ON failed")
            }
        }

        func torchOff() {
            do {
                try device.lockForConfiguration()
                device.torchMode = .off
                device.unlockForConfiguration()
                print("🔦 FLASH OFF")
            } catch {
                print("❌ Torch OFF failed")
            }
        }

        torchOn()

        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { torchOff() }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.40) { torchOn() }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.65) { torchOff() }
    }
}

// MARK: - Frame Analysis
extension AppDelegate: AVCaptureVideoDataOutputSampleBufferDelegate {

    func captureOutput(
        _ output: AVCaptureOutput,
        didOutput sampleBuffer: CMSampleBuffer,
        from connection: AVCaptureConnection
    ) {

        guard let pixelBuffer = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }

        CVPixelBufferLockBaseAddress(pixelBuffer, .readOnly)

        let width = CVPixelBufferGetWidthOfPlane(pixelBuffer, 0)
        let height = CVPixelBufferGetHeightOfPlane(pixelBuffer, 0)
        let base = CVPixelBufferGetBaseAddressOfPlane(pixelBuffer, 0)!

        let buffer = base.assumingMemoryBound(to: UInt8.self)
        let count = width * height

        var sum = 0
        for i in stride(from: 0, to: count, by: 10) {
            sum += Int(buffer[i])
        }

        let brightness = Float(sum) / Float(count / 10)

        CVPixelBufferUnlockBaseAddress(pixelBuffer, .readOnly)

        DispatchQueue.main.async {
            self.processBrightness(brightness)
        }
    }

    // MARK: - Hit Detection (Robust & Fair)
    func processBrightness(_ brightness: Float) {

        // Log only meaningful values (keeps console readable)
        if brightness > 150 {
            print("Brightness=\(Int(brightness))")
        }

        let now = CACurrentMediaTime()

        if hitCooldown || now < ignoreHitsUntil { return }

        ambientBrightness = (ambientBrightness * 0.9) + (brightness * 0.1)

        switch flashState {

        // Waiting for first flash
        case 0:
            if brightness > minAbsoluteBrightness &&
               brightness > ambientBrightness + relativeJump {

                flashState = 1
                flashStartTime = now
                lastFlashTime = now
            }

        // Validate first flash duration (reject wall reflection)
        case 1:
            let duration = now - flashStartTime
            if duration > maxFlashDuration {
                flashState = 0
                return
            }

            let drop = (ambientBrightness + relativeJump) - brightness

            if brightness < ambientBrightness + 10 || drop > 40 {
                flashState = 2
                lastFlashTime = now
            }


        // Waiting for second flash
        case 2:
          let strongFirstPulse = lastFlashTime - flashStartTime < 0.35

          if (
              // Strong second pulse (normal case)
              (brightness > minAbsoluteBrightness &&
                brightness > ambientBrightness + relativeJump)
              ||
              // Weaker second pulse allowed if first was strong
              (strongFirstPulse &&
                brightness > ambientBrightness + 15)
              )
              && now - lastFlashTime < 0.7 {

              print("🔥 VALID FLASH HIT detected on iOS")

              hitCooldown = true
              flashState = 0

              let controller = window?.rootViewController as! FlutterViewController
              let channel = FlutterMethodChannel(
                  name: "phone_tag/light",
                  binaryMessenger: controller.binaryMessenger
              )
              channel.invokeMethod("onHit", arguments: nil)

              DispatchQueue.main.asyncAfter(deadline: .now() + hitCooldownTime) {
                  self.hitCooldown = false
              }

          } else if now - lastFlashTime > 0.7 {
              flashState = 0
          }


        default:
            flashState = 0
        }
    }
}
