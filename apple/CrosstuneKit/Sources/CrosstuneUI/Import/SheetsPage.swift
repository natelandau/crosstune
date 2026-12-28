import AuthenticationServices
import CrosstuneDesign
import CrosstuneSync
import SwiftUI

extension EnvironmentValues {
    /// What the app signs in to Google as. The app sets it at the root of each scene; nil offers no
    /// Google Sheets.
    @Entry public var googleClientID: String?
}

/// Where the person signs in to Google and chooses one of their sheets.
struct SheetsPage: View {
    let model: ImportModel
    let returnKey: HeldReturnKey

    // Shows Google's page over the window that this page is in.
    @Environment(\.webAuthenticationSession) private var webAuthenticationSession

    #if os(macOS)
        var body: some View {
            MacSourceLayout(intro: ImportCopy.sheetsIntro, guide: .sheets) {
                VStack(spacing: 12) {
                    if let note = model.sheetsNote {
                        ImportNote(text: note)
                    }
                    choice
                        .frame(maxHeight: .infinity)
                }
            }
        }
    #else
        @Environment(\.windowIsRegular) private var windowIsRegular

        var body: some View {
            if windowIsRegular {
                regularPage
            } else {
                compactPage.sheetActions {
                    googleButton
                } secondary: {
                    EmptyView()
                }
            }
        }

        private var compactPage: some View {
            ScrollView {
                VStack(spacing: 12) {
                    if let note = model.sheetsNote {
                        ImportNote(text: note)
                            .multilineTextAlignment(.leading)
                    }
                    ImportSourceIcon(symbol: ImportSourceIcon.googleSheets, isLarge: true)
                        .padding(.vertical, 12)
                    Text(ImportCopy.sheetsHeading)
                        .font(PageStyle.sectionHeading)
                        .foregroundStyle(.textPrimary)
                        .accessibilityAddTraits(.isHeader)
                    ForEach(ImportCopy.sheetsNotes, id: \.self) { Text($0) }
                    ImportHelp(label: ImportCopy.helpWithSheets, destination: ImportCopy.sheetsHelpURL)
                }
                .font(PageStyle.body)
                .foregroundStyle(.textSecondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity)
                .padding(PageStyle.pageMargin)
            }
            .scrollBounceBehavior(.basedOnSize)
            .defaultScrollAnchor(.center, for: .alignment)
            .background(Palette.groupedBackground)
        }

        private var regularPage: some View {
            GroupedForm {
                Section {
                    Text(ImportCopy.sheetsIntro)
                        .fixedSize(horizontal: false, vertical: true)
                        .listRowInsets(.horizontal, 0)
                        .listRowBackground(Color.clear)
                }
                if let note = model.sheetsNote {
                    ImportNoteSection(ImportNote(text: note))
                }
                Section {
                    choice
                        .padding(.vertical, 12)
                }
                Section {
                    HowItWorks(guide: .sheets)
                }
            }
        }
    #endif

    /// What the button leads to, over the button, in a large window.
    private var choice: some View {
        VStack(spacing: 16) {
            ImportSourceIcon(symbol: ImportSourceIcon.googleSheets, isLarge: true)
            Text(ImportCopy.sheetsNoteLarge)
                .font(PageStyle.body)
                .foregroundStyle(.textSecondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
            googleButton
        }
        .frame(maxWidth: 340)
        .frame(maxWidth: .infinity)
    }

    private var googleButton: some View {
        GoogleButton(label: ImportCopy.continueWithGoogle, isRunning: model.isReading, action: chooseSheet)
            .disabled(model.isReading || !model.canChoose(.googleSheets))
            .announces(model.sheetsNote)
    }

    private func chooseSheet() {
        // Only the press itself can tell, so this comes before any wait.
        let isStrayPress = returnKey.isStrayPress
        let webAuthenticationSession = webAuthenticationSession
        Task {
            await model.chooseGoogleSheet(isStrayPress: isStrayPress) { page, scheme in
                // An ephemeral window shares no sign-in with the browser, and leaves none behind.
                try await webAuthenticationSession.authenticate(
                    using: page, callback: .customScheme(scheme), preferredBrowserSession: .ephemeral,
                    additionalHeaderFields: [:])
            }
        }
    }
}
