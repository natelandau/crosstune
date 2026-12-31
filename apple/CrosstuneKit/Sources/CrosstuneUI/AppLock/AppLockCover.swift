#if os(iOS)
    import CrosstuneAuth
    import CrosstuneDesign
    import SwiftUI
    import UIKit

    extension AppLock {
        /// Times how long the app is away and asks for the check on return. Call it once, at launch.
        ///
        /// It listens to UIKit because SwiftUI can report a scene phase after the app is back on
        /// screen, which would show a locked app's content for a moment.
        public func followsForeground() {
            let center = NotificationCenter.default
            center.addObserver(forName: UIApplication.didEnterBackgroundNotification, object: nil, queue: nil) {
                [weak self] _ in MainActor.assumeIsolated { self?.leftForeground() }
            }
            center.addObserver(forName: UIApplication.willEnterForegroundNotification, object: nil, queue: nil) {
                [weak self] _ in MainActor.assumeIsolated { self?.returned() }
            }
            center.addObserver(forName: UIApplication.didBecomeActiveNotification, object: nil, queue: nil) {
                [weak self] _ in MainActor.assumeIsolated { _ = Task { await self?.becameActive() } }
            }
        }
    }

    extension View {
        /// Covers this window with the lock screen while `lock` is locked, over every sheet and
        /// dialog, and with the mark in the app switcher while the lock is on. The content keeps
        /// its state beneath. Apply it once, at the root of each window.
        public func appLockCover(_ lock: AppLock) -> some View {
            modifier(AppLockCover(lock: lock))
        }
    }

    private struct AppLockCover: ViewModifier {
        let lock: AppLock

        @Environment(\.scenePhase) private var scenePhase
        @State private var window = WeakWindow()
        /// Made only while the lock is on, so an app that never locks carries no second window.
        @State private var cover: AppLockWindow?

        func body(content: Content) -> some View {
            content
                .environment(\.scenePhase, AppLockPhase.beneath(scenePhase, isLocked: lock.isLocked))
                // The menu bar and its keyboard shortcuts reach the app beneath the cover.
                .focusedSceneValue(\.isAppLocked, lock.isLocked)
                // A launch draws the content before its window can be covered.
                .opacity(lock.isLocked && cover == nil ? 0 : 1)
                .background {
                    WindowReader { found in
                        window = WeakWindow(value: found)
                        if lock.isOn { makeCover() }
                    }
                    .accessibilityHidden(true)
                }
                .onChange(of: lock.isLocked) { _, isLocked in
                    if isLocked { cover?.showLockScreen() } else { cover?.unlocked() }
                }
                .onChange(of: lock.isOn) { _, isOn in
                    if isOn {
                        makeCover()
                    } else {
                        cover?.remove()
                        cover = nil
                    }
                }
        }

        private func makeCover() {
            guard cover == nil, let app = window.value, let scene = app.windowScene else { return }
            cover = AppLockWindow(scene: scene, content: app, lock: lock)
        }
    }

    /// A window held weakly, since the window's own views hold this.
    private struct WeakWindow {
        weak var value: UIWindow?
    }

    /// Hands over the window a view lands in.
    private struct WindowReader: UIViewRepresentable {
        let found: (UIWindow) -> Void

        func makeUIView(context: Context) -> ReaderView { ReaderView(found: found) }

        func updateUIView(_ view: ReaderView, context: Context) {}

        final class ReaderView: UIView {
            private let found: (UIWindow) -> Void

            init(found: @escaping (UIWindow) -> Void) {
                self.found = found
                super.init(frame: .zero)
                isUserInteractionEnabled = false
            }

            @available(*, unavailable)
            required init?(coder: NSCoder) { fatalError("ReaderView is made in code, never from a nib") }

            override func didMoveToWindow() {
                super.didMoveToWindow()
                if let window { found(window) }
            }
        }
    }

    /// What a cover window draws.
    @MainActor @Observable private final class CoverContent {
        var showsLockScreen = false
        /// Whether the cover is fading out over the app.
        var isLeaving = false
        /// Whether it also grows as it fades, as an unlock does.
        var grows = false
    }

    private struct CoverView: View {
        let content: CoverContent
        let lock: AppLock

        var body: some View {
            Group {
                if content.showsLockScreen {
                    LockScreen(offersUnlock: lock.offersUnlock) { Task { await lock.unlock() } }
                } else {
                    AppSwitcherCover()
                }
            }
            .scaleEffect(content.isLeaving && content.grows ? Motion.unlockScale : 1)
            .opacity(content.isLeaving ? 0 : 1)
            .followsDisplaySettings()
            .tint(Palette.textPrimary)
        }
    }

    /// One scene's cover: a window over the app's own, since only a window sits over open sheets.
    @MainActor private final class AppLockWindow: NSObject {
        private weak var app: UIWindow?
        private let lock: AppLock
        private let window: UIWindow
        private let content = CoverContent()
        /// Counts each showing, so the end of a fade never hides a cover shown again since.
        private var showing = 0

        init(scene: UIWindowScene, content app: UIWindow, lock: AppLock) {
            self.app = app
            self.lock = lock
            window = UIWindow(windowScene: scene)
            super.init()
            // Over alerts, which sit at a level of their own.
            window.windowLevel = .alert + 1
            window.backgroundColor = .clear
            let host = UIHostingController(rootView: CoverView(content: content, lock: lock))
            host.view.backgroundColor = .clear
            host.view.accessibilityViewIsModal = true
            window.rootViewController = host

            let center = NotificationCenter.default
            center.addObserver(
                self, selector: #selector(enteredBackground), name: UIScene.didEnterBackgroundNotification,
                object: scene)
            center.addObserver(
                self, selector: #selector(entersForeground), name: UIScene.willEnterForegroundNotification,
                object: scene)
            center.addObserver(
                self, selector: #selector(activated), name: UIScene.didActivateNotification, object: scene)

            if lock.isLocked { showLockScreen() }
        }

        func showLockScreen() {
            app?.accessibilityElementsHidden = true
            show(lockScreen: true)
            window.makeKey()
        }

        func unlocked() {
            // A window in the background keeps its cover for the app switcher until it is active.
            guard window.windowScene?.activationState != .background else {
                show(lockScreen: false)
                return
            }
            leave(grows: !UIAccessibility.isReduceMotionEnabled)
        }

        /// Uncovers the app at once, for a lock that turns off while its cover shows.
        func remove() {
            guard !window.isHidden else { return }
            app?.accessibilityElementsHidden = false
            app?.makeKey()
            window.isHidden = true
        }

        /// iOS takes the app switcher's picture once this returns, so the cover is laid out here.
        @objc private func enteredBackground() {
            guard lock.isOn else { return }
            show(lockScreen: false)
            // Layout alone leaves the mark undrawn in that picture.
            CATransaction.flush()
        }

        @objc private func entersForeground() {
            if lock.isLocked { showLockScreen() }
        }

        @objc private func activated() {
            if !lock.isLocked { leave(grows: false) }
        }

        private func show(lockScreen: Bool) {
            showing += 1
            withTransaction(\.disablesAnimations, true) {
                content.showsLockScreen = lockScreen
                content.isLeaving = false
            }
            window.isUserInteractionEnabled = true
            window.isHidden = false
            window.layoutIfNeeded()
        }

        private func leave(grows: Bool) {
            guard !window.isHidden, !content.isLeaving else { return }
            // The app takes touches from here on, while the cover fades over it.
            window.isUserInteractionEnabled = false
            app?.accessibilityElementsHidden = false
            app?.makeKey()
            let showing = showing
            content.grows = grows
            withAnimation(grows ? Motion.unlock : Motion.reducedFade) {
                content.isLeaving = true
            } completion: { [weak self] in
                guard let self, self.showing == showing else { return }
                window.isHidden = true
            }
        }
    }
#endif
