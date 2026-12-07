import SwiftUI
import UIKit
import ObjectiveC.runtime

@MainActor
private final class InteractivePopGestureDelegate: NSObject, UIGestureRecognizerDelegate {
    weak var navigationController: UINavigationController?

    init(navigationController: UINavigationController) {
        self.navigationController = navigationController
        super.init()
    }

    private var canPopInteractively: Bool {
        guard let nav = navigationController else { return false }
        return nav.viewControllers.count > 1
            && nav.transitionCoordinator == nil
            && nav.presentedViewController == nil
            && nav.topViewController?.presentedViewController == nil
    }

    func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        canPopInteractively
    }

    func gestureRecognizer(
        _ gestureRecognizer: UIGestureRecognizer,
        shouldBeRequiredToFailBy otherGestureRecognizer: UIGestureRecognizer
    ) -> Bool {
        guard canPopInteractively else { return false }
        guard otherGestureRecognizer !== gestureRecognizer else { return false }
        guard gestureRecognizer is UIScreenEdgePanGestureRecognizer else { return false }
        return otherGestureRecognizer is UIPanGestureRecognizer
            || otherGestureRecognizer is UISwipeGestureRecognizer
    }
}

@MainActor
private enum InteractivePopAssociatedKeys {
    static var delegateKey: UInt8 = 0
}

private final class InteractivePopEnablerViewController: UIViewController {
    override func didMove(toParent parent: UIViewController?) {
        super.didMove(toParent: parent)
        configureNavigationController()
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        configureNavigationController()
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        configureNavigationController()
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        configureNavigationController()
    }

    func configureNavigationController() {
        guard let nav = findNavigationController() else { return }
        let delegate: InteractivePopGestureDelegate
        if let existing = objc_getAssociatedObject(nav, &InteractivePopAssociatedKeys.delegateKey) as? InteractivePopGestureDelegate {
            delegate = existing
        } else {
            delegate = InteractivePopGestureDelegate(navigationController: nav)
            objc_setAssociatedObject(
                nav,
                &InteractivePopAssociatedKeys.delegateKey,
                delegate,
                .OBJC_ASSOCIATION_RETAIN_NONATOMIC
            )
        }
        if let popGesture = nav.interactivePopGestureRecognizer {
            if popGesture.delegate !== delegate {
                popGesture.delegate = delegate
            }
            if !popGesture.isEnabled {
                popGesture.isEnabled = true
            }
        }
    }

    private func findNavigationController() -> UINavigationController? {
        if let nav = navigationController {
            return nav
        }
        var current: UIViewController? = parent
        while let vc = current {
            if let nav = vc as? UINavigationController {
                return nav
            }
            if let nav = vc.navigationController {
                return nav
            }
            current = vc.parent
        }
        var responder: UIResponder? = viewIfLoaded?.next
        while let nextResponder = responder {
            if let nav = nextResponder as? UINavigationController {
                return nav
            }
            if let vc = nextResponder as? UIViewController, let nav = vc.navigationController {
                return nav
            }
            responder = nextResponder.next
        }
        return nil
    }
}

private struct InteractivePopGestureBridge: UIViewControllerRepresentable {
    func makeUIViewController(context: Context) -> InteractivePopEnablerViewController {
        let controller = InteractivePopEnablerViewController()
        controller.view.backgroundColor = .clear
        controller.view.isUserInteractionEnabled = false
        return controller
    }

    func updateUIViewController(_ uiViewController: InteractivePopEnablerViewController, context: Context) {
        uiViewController.configureNavigationController()
    }
}

extension View {
    /// Re-enables the native iOS left-edge swipe-back gesture (`interactivePopGestureRecognizer`)
    /// even when the navigation bar or system back button is hidden.
    func enableInteractivePopGesture() -> some View {
        background(
            InteractivePopGestureBridge()
                .frame(width: 0, height: 0)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        )
    }
}
