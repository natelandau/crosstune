import CrosstuneAuth
import CrosstuneDesign
import Observation
import SwiftUI

/// The three sign-up buttons, top to bottom, all equal in size and style so no provider leads.
enum SignUpButton: CaseIterable, Identifiable {
    case apple
    case google
    case email

    static let signUpWithApple = "Sign up with Apple"
    static let signUpWithGoogle = "Sign up with Google"
    static let signUpWithEmail = "Sign Up with Email"

    var id: Self { self }

    var label: String {
        switch self {
        case .apple: Self.signUpWithApple
        case .google: Self.signUpWithGoogle
        case .email: Self.signUpWithEmail
        }
    }

    /// The provider's mark leading the label, as each provider's guidelines ask: Apple's logo,
    /// and Google's standard full-color "G", drawn from Google's own asset and never recolored,
    /// resized, or replaced by a monochrome substitute. Email has no provider, so no mark.
    var mark: SignUpMark? {
        switch self {
        case .apple: .symbol("apple.logo")
        case .google: .asset(.googleG)
        case .email: nil
        }
    }

    /// The provider a native flow signs up with, nil for email, which goes through Clerk's form.
    var provider: SignUpProvider? {
        switch self {
        case .apple: .apple
        case .google: .google
        case .email: nil
        }
    }

    /// `label` broken before its last two words, "Sign up\nwith Google", so every sign-up title
    /// wraps at one place.
    static func stackedLabel(_ label: String) -> String {
        var words = label.split(separator: " ").map(String.init)
        guard words.count > 2 else { return label }
        let tail = words.suffix(2).joined(separator: " ")
        words.removeLast(2)
        return words.joined(separator: " ") + "\n" + tail
    }
}

/// A sign-up button's leading mark: an SF Symbol, or an image in CrosstuneUI's asset catalog.
enum SignUpMark: Equatable {
    case symbol(String)
    case asset(ImageResource)
}

/// Runs the sign-up a button starts and holds what the buttons show while it runs. The session's
/// arrival replaces the screen, so a finished sign-up leaves nothing to show here.
@MainActor
@Observable
final class SignUpFlow {
    /// Clerk's flow, while it is open over the screen.
    var authMode: AuthMode?
    /// Why the last sign-up failed, cleared by the next.
    private(set) var failure: String?
    /// The button whose native flow is running, which holds every sign-up button until it ends.
    private(set) var signingUp: SignUpButton?

    /// Told of each tap that starts a sign-up, for the caller's analytics.
    @ObservationIgnored var started: ((SignUpButton) -> Void)?

    private let nativeSignUp: NativeSignUp

    init(signUp: NativeSignUp) {
        self.nativeSignUp = signUp
    }

    /// Starts `button`'s sign-up. Email opens Clerk's form; Apple and Google run natively and
    /// fall back to the form when Clerk needs more than the provider gave.
    func signUp(with button: SignUpButton) async {
        // A second tap while Apple's sheet or Google's page is up would start a second flow.
        guard signingUp == nil else { return }
        started?(button)
        failure = nil
        guard let provider = button.provider else {
            authMode = .signUp
            return
        }
        signingUp = button
        defer { signingUp = nil }
        do {
            switch try await nativeSignUp.run(provider) {
            case .signedIn: break
            case .cancelled: break
            // Clerk's sign-in-or-up form, since the account behind it may be new or existing.
            case .needsForm: authMode = .signIn
            }
        } catch {
            failure = failureMessage(error)
        }
    }
}

/// The three sign-up buttons at one width, the last failure above them.
struct SignUpButtons: View {
    let flow: SignUpFlow

    @Environment(\.spacing) private var spacing

    var body: some View {
        VStack(alignment: .leading, spacing: spacing(8)) {
            if let failure = flow.failure {
                FailureText(failure)
                    .fixedSize(horizontal: false, vertical: true)
                    .onChange(of: failure, initial: true) { AccessibilityNotification.Announcement(failure).post() }
            }
            #if os(macOS)
                buttons(stacked: false)
            #else
                // Every title breaks after "Sign up" once the longest no longer fits on one
                // line, so the three rows wrap alike and stay equal.
                ViewThatFits(in: .horizontal) {
                    buttons(stacked: false)
                    buttons(stacked: true)
                }
            #endif
        }
    }

    private func buttons(stacked: Bool) -> some View {
        #if os(macOS)
            let gap: CGFloat = 10
        #else
            let gap = spacing.stackGap
        #endif
        return VStack(spacing: gap) {
            ForEach(SignUpButton.allCases) { button in
                Button {
                    Task { await flow.signUp(with: button) }
                } label: {
                    SignUpButtonLabel(button: button, isRunning: flow.signingUp == button, stacked: stacked)
                }
                #if os(macOS)
                    .buttonStyle(SignUpButtonStyle(isRunning: flow.signingUp == button))
                #else
                    .buttonStyle(SignUpButtonStyle(isRunning: flow.signingUp == button, padding: spacing(12)))
                #endif
                .disabled(flow.signingUp != nil)
            }
        }
    }
}

/// A button that opens a page of Google for something other than a sign-up, with Google's mark in the
/// look of the sign-up buttons.
struct GoogleButton: View {
    /// Google allows only its own words, such as "Continue with Google".
    let label: String
    let isRunning: Bool
    let action: () -> Void

    @Environment(\.spacing) private var spacing

    var body: some View {
        Button(action: action) {
            SignUpButtonLabel(button: .google, isRunning: isRunning, otherLabel: label)
        }
        #if os(macOS)
            .buttonStyle(SignUpButtonStyle(isRunning: isRunning))
        #else
            .buttonStyle(SignUpButtonStyle(isRunning: isRunning, padding: spacing(12)))
        #endif
    }
}

/// A sign-up button's title, behind the provider's mark where it has one, with a spinner
/// after it while that button's flow runs.
private struct SignUpButtonLabel: View {
    let button: SignUpButton
    let isRunning: Bool
    /// The title of a button that does not sign up.
    var otherLabel: String?
    /// Whether the title breaks after "Sign up", as every row's does when the longest does not
    /// fit on one line.
    var stacked = false

    /// Google's "G" at the size its sign-in buttons draw it beside default-size text, scaled with
    /// the title as the Apple symbol is, so the rows stay matched.
    @ScaledMetric(relativeTo: .body) private var assetMarkSize: CGFloat = 20

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        if dynamicTypeSize.isAccessibilitySize {
            // Every row keeps a mark's slot, email's empty, so the three titles start and wrap
            // alike; each mark sits on its title's first line. The title fills the row, so an
            // overlay past its end would leave the row.
            HStack(alignment: .top, spacing: 8) {
                markSlot
                Text(stacked ? SignUpButton.stackedLabel(label) : label)
                    .multilineTextAlignment(.leading)
                    .frame(maxWidth: .infinity, alignment: .leading)
                if isRunning { spinner }
            }
        } else {
            title
                // Past the title's end and out of its layout, so the centered title holds still.
                .overlay(alignment: .trailing) {
                    if isRunning {
                        spinner
                            .frame(width: 0, alignment: .leading)
                            .offset(x: 8)
                    }
                }
        }
    }

    private var label: String { otherLabel ?? button.label }

    private var spinner: some View {
        ProgressView()
            .controlSize(.small)
            // The row is white in both appearances, so the spinner draws for light.
            .environment(\.colorScheme, .light)
            .fixedSize()
    }

    /// One line of the title tall and a mark wide, the mark centered in it.
    private var markSlot: some View {
        Text(verbatim: " ")
            .hidden()
            .frame(width: assetMarkSize)
            .overlay {
                switch button.mark {
                case .symbol(let symbol):
                    Image(systemName: symbol)
                case .asset(let resource):
                    Image(resource)
                        .resizable()
                        .frame(width: assetMarkSize, height: assetMarkSize)
                case nil:
                    EmptyView()
                }
            }
            .accessibilityHidden(true)
    }

    @ViewBuilder private var title: some View {
        switch button.mark {
        case .symbol(let symbol):
            Label(label, systemImage: symbol)
        case .asset(let resource):
            Label {
                Text(label)
            } icon: {
                Image(resource)
                    .resizable()
                    .frame(width: assetMarkSize, height: assetMarkSize)
                    .accessibilityHidden(true)
            }
        case nil:
            Text(label)
        }
    }
}

/// One of the three sign-up buttons, all alike so no provider leads. Apple allows a Sign in with
/// Apple button only in black, white, or white with an outline, so every row draws white with a
/// black title, outlined in black where the background is light, in pure colors no palette token
/// carries.
private struct SignUpButtonStyle: ButtonStyle {
    /// Whether this row's flow runs, which keeps it at full strength so its spinner reads while
    /// the other rows dim.
    let isRunning: Bool
    #if os(macOS)
        private static let radius = MacButtonStyle.radius
        private static let disabledOpacity = MacButtonStyle.disabledOpacity
    #else
        /// The vertical padding, which scales with the text.
        var padding: CGFloat
        private static let radius: CGFloat = 12
        private static let disabledOpacity = 0.5
    #endif

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            #if os(macOS)
                .macButtonMetrics(.large)
                .frame(maxWidth: .infinity)
            #else
                .font(.body.weight(.semibold))
                .multilineTextAlignment(.center)
                .padding(.vertical, padding)
                .padding(.horizontal)
                .frame(maxWidth: .infinity, minHeight: PageStyle.minTarget)
            #endif
            .foregroundStyle(Color.black)
            .background(Color.white, in: .rect(cornerRadius: Self.radius))
            .overlay {
                if colorScheme == .light {
                    RoundedRectangle(cornerRadius: Self.radius).strokeBorder(Color.black)
                }
            }
            .contentShape(.rect(cornerRadius: Self.radius))
            .opacity(
                isEnabled || isRunning
                    ? (configuration.isPressed ? ControlMetrics.pressedOpacity : 1) : Self.disabledOpacity)
    }
}
