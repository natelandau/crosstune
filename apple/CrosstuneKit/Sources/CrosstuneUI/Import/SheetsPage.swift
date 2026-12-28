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
                VStack(alignment: .leading, spacing: 12) {
                    if let note = model.sheetsNote {
                        ImportNote(text: note)
                    }
                    Text(ImportCopy.sheetsNoteLarge)
                        .font(MacStyle.body)
                        .foregroundStyle(Palette.textPrimary)
                        .fixedSize(horizontal: false, vertical: true)
                    googleButton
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
            GroupedForm {
                if let note = model.sheetsNote {
                    ImportNoteSection(ImportNote(text: note))
                }
                Section {
                    VStack(alignment: .leading, spacing: 12) {
                        Text(ImportCopy.sheetsHeading)
                            .font(PageStyle.sectionHeading)
                            .accessibilityAddTraits(.isHeader)
                        ForEach(ImportCopy.sheetsNotes, id: \.self) { Text($0) }
                    }
                    .foregroundStyle(.textPrimary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.vertical, 4)
                    ImportHelp(label: ImportCopy.helpWithSheets, destination: ImportCopy.sheetsHelpURL)
                }
            }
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
                    VStack(alignment: .leading, spacing: 16) {
                        Text(ImportCopy.sheetsNoteLarge)
                            .fixedSize(horizontal: false, vertical: true)
                        googleButton
                    }
                    .padding(.vertical, 4)
                }
                Section {
                    HowItWorks(guide: .sheets)
                }
            }
        }
    #endif

    private var googleButton: some View {
        GoogleButton(label: ImportCopy.continueWithGoogle, isRunning: model.isReading, action: chooseSheet)
            .disabled(model.isReading || !model.canChoose(.googleSheets))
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
