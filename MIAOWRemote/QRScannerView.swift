// 相机扫二维码（AVFoundation，iOS 16 的所有 iPhone / iPad 都能用）。扫到一个就停，交给 onCode。
import SwiftUI
import AVFoundation

struct QRScanSheet: View {
    let onCode: (String) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var denied = false
    @State private var failed = false

    var body: some View {
        NavigationStack {
            ZStack {
                Color.black.ignoresSafeArea()
                if denied {
                    NoteView(icon: "camera", text: L("没有相机权限。请到 设置 → MIAOW → 相机 打开，或者回去手填地址。"))
                } else if failed {
                    NoteView(icon: "camera", text: L("这台设备打不开相机（模拟器上没有相机）。请手填地址。"))
                } else {
                    QRCameraView(onCode: { s in dismiss(); onCode(s) }, onFail: { failed = true })
                        .ignoresSafeArea()
                    RoundedRectangle(cornerRadius: 18)
                        .stroke(Theme.accent, lineWidth: 3)
                        .frame(width: 240, height: 240)
                    VStack {
                        Spacer()
                        Text("对准电脑上 设置 → 手机 / 平板遥控 里的二维码")
                            .font(.footnote)
                            .padding(10)
                            .background(.ultraThinMaterial, in: Capsule())
                            .padding(.bottom, 40)
                    }
                }
            }
            .navigationTitle("扫码连接")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } } }
            .task { await checkPermission() }
        }
    }

    private func checkPermission() async {
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized: break
        case .notDetermined: denied = !(await AVCaptureDevice.requestAccess(for: .video))
        default: denied = true
        }
    }
}

struct QRCameraView: UIViewControllerRepresentable {
    let onCode: (String) -> Void
    let onFail: () -> Void

    func makeUIViewController(context: Context) -> ScannerController {
        let c = ScannerController()
        c.onCode = onCode
        c.onFail = onFail
        return c
    }
    func updateUIViewController(_ c: ScannerController, context: Context) {}

    final class ScannerController: UIViewController, AVCaptureMetadataOutputObjectsDelegate {
        var onCode: ((String) -> Void)?
        var onFail: (() -> Void)?
        private let session = AVCaptureSession()
        private var preview: AVCaptureVideoPreviewLayer?
        private var done = false

        override func viewDidLoad() {
            super.viewDidLoad()
            view.backgroundColor = .black
            guard let dev = AVCaptureDevice.default(for: .video),
                  let input = try? AVCaptureDeviceInput(device: dev),
                  session.canAddInput(input) else {
                DispatchQueue.main.async { self.onFail?() }
                return
            }
            session.addInput(input)
            let out = AVCaptureMetadataOutput()
            guard session.canAddOutput(out) else { DispatchQueue.main.async { self.onFail?() }; return }
            session.addOutput(out)
            out.setMetadataObjectsDelegate(self, queue: .main)
            out.metadataObjectTypes = [.qr]
            let p = AVCaptureVideoPreviewLayer(session: session)
            p.videoGravity = .resizeAspectFill
            view.layer.addSublayer(p)
            preview = p
        }

        override func viewDidLayoutSubviews() {
            super.viewDidLayoutSubviews()
            preview?.frame = view.bounds
            if let conn = preview?.connection, conn.isVideoOrientationSupported {
                switch view.window?.windowScene?.interfaceOrientation {
                case .landscapeLeft: conn.videoOrientation = .landscapeLeft
                case .landscapeRight: conn.videoOrientation = .landscapeRight
                case .portraitUpsideDown: conn.videoOrientation = .portraitUpsideDown
                default: conn.videoOrientation = .portrait
                }
            }
        }

        override func viewWillAppear(_ animated: Bool) {
            super.viewWillAppear(animated)
            let s = session
            DispatchQueue.global(qos: .userInitiated).async { if !s.isRunning && !s.inputs.isEmpty { s.startRunning() } }
        }

        override func viewWillDisappear(_ animated: Bool) {
            super.viewWillDisappear(animated)
            let s = session
            DispatchQueue.global(qos: .userInitiated).async { if s.isRunning { s.stopRunning() } }
        }

        func metadataOutput(_ output: AVCaptureMetadataOutput, didOutput objects: [AVMetadataObject], from connection: AVCaptureConnection) {
            guard !done, let o = objects.first as? AVMetadataMachineReadableCodeObject, let s = o.stringValue else { return }
            done = true
            UINotificationFeedbackGenerator().notificationOccurred(.success)
            onCode?(s)
        }
    }
}
