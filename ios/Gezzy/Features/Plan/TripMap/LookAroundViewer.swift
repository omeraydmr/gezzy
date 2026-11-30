import MapKit
import UIKit

/// Tam ekran sokak görünümü; UIKit ile açılır. SwiftUI'ın `lookAroundViewer`'ı kapandıktan sonra açan ekranı koyu
/// stilde bırakıyor; gömülü denetleyici ise gezinilemeyen önizleme gösteriyor.
final class LookAroundViewer: MKLookAroundViewController {
    private var onClose: (() -> Void)?

    /// Etkin pencerenin en üstünde açar; açılamazsa false döner ve `onClose` çağrılmaz.
    @discardableResult
    static func present(_ scene: MKLookAroundScene, onClose: @escaping () -> Void) -> Bool {
        let window = UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .first { $0.activationState == .foregroundActive }?.keyWindow
        guard var top = window?.rootViewController else { return false }
        while let next = top.presentedViewController { top = next }
        // Çift dokunuş ya da kapanmakta olan ekran.
        guard !(top is MKLookAroundViewController), !top.isBeingDismissed else { return false }
        let viewer = LookAroundViewer(scene: scene)
        viewer.onClose = onClose
        viewer.modalPresentationStyle = .fullScreen
        top.present(viewer, animated: true)
        return true
    }

    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        // Kendi düğmesi ya da alttaki ekranın kapanması; üstüne başka ekran açıldıysa hâlâ açıktır.
        guard presentedViewController == nil else { return }
        onClose?()
        onClose = nil
    }
}
