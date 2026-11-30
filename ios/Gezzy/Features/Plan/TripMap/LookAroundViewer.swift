import MapKit
import SwiftUI

/// Tam ekran sokak görünümü. SwiftUI'ın `lookAroundViewer`'ı kapandıktan sonra açan ekranı koyu stilde bırakıyor;
/// burada denetleyici kendi kapağının içinde durur, stil değişikliği açan ekrana taşmaz.
struct LookAroundViewer: View {
    struct Item: Identifiable {
        let id = UUID()
        let scene: MKLookAroundScene
    }

    let scene: MKLookAroundScene
    let onClose: () -> Void

    var body: some View {
        Controller(scene: scene, onClose: onClose)
            .ignoresSafeArea()
            .background(Color.black.ignoresSafeArea())
            .overlay(alignment: .topLeading) {
                Button(action: onClose) {
                    Image(systemName: "xmark")
                        .font(.system(size: 15, weight: .bold))
                        .foregroundStyle(Color.ink)
                        .frame(width: 44, height: 44)
                        .background(.regularMaterial, in: Circle())
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .padding(12)
                .accessibilityLabel("Kapat")
            }
    }

    private struct Controller: UIViewControllerRepresentable {
        let scene: MKLookAroundScene
        let onClose: () -> Void

        func makeUIViewController(context: Context) -> Container {
            Container(scene: scene, onClose: onClose)
        }

        func updateUIViewController(_ controller: Container, context: Context) {
            controller.onClose = onClose
        }
    }

    final class Container: UIViewController, MKLookAroundViewControllerDelegate {
        var onClose: () -> Void
        private let viewer: MKLookAroundViewController

        init(scene: MKLookAroundScene, onClose: @escaping () -> Void) {
            self.onClose = onClose
            viewer = MKLookAroundViewController(scene: scene)
            super.init(nibName: nil, bundle: nil)
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) { fatalError("init(coder:) kullanılmaz") }

        override func viewDidLoad() {
            super.viewDidLoad()
            viewer.delegate = self
        // Sol üstte kapat düğmesi var.
        viewer.badgePosition = .bottomTrailing
            addChild(viewer)
            viewer.view.frame = view.bounds
            viewer.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
            view.addSubview(viewer.view)
            viewer.didMove(toParent: self)
        }

        override func viewDidDisappear(_ animated: Bool) {
            super.viewDidDisappear(animated)
            // Denetleyicinin kendi düğmesi kapağı kapattıysa durum eşitlenir; üstüne tam ekran açıldıysa kapanmaz.
            if presentedViewController == nil { onClose() }
        }

        func lookAroundViewControllerDidDismissFullScreen(_ viewController: MKLookAroundViewController) {
            onClose()
        }
    }
}
