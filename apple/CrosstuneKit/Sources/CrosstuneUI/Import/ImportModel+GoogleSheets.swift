import CrosstuneAnalytics
import CrosstuneCommands
import CrosstuneSync
import Foundation

/// How a sheet that the person chooses at Google is read.
extension ImportModel {
    /// Whether this build can sign in to Google.
    var hasGoogleSheets: Bool { GoogleSheets.canSignIn(clientID: googleClientID) }

    /// Why no sheet can be chosen now, or nil when one can. Google Sheets need no import service.
    var sheetsNote: String? { isOfflineNow() ? ImportCopy.offline : nil }

    /// Shows Google's page in `signIn`, reads the sheet that the person chooses there, and opens the page
    /// for what it holds. A person who leaves Google with no sheet stays on the page. `isStrayPress` as in
    /// ``add(isStrayPress:)``.
    ///
    /// A sheet is read again each time, as the person can have changed it.
    func chooseGoogleSheet(isStrayPress: Bool = false, signIn: @escaping GoogleSheets.SignIn) async {
        guard page == .sheets, canChoose(.googleSheets), !isReading, takesMainButtonPress(isStray: isStrayPress)
        else { return }
        let (store, parser, pickSheet, clientID) = (store, parser, pickSheet, googleClientID)
        let signInForAccount: GoogleSheets.SignIn = { page, scheme in
            let callback = try await signIn(page, scheme)
            // The window can have covered the sheet, which then does not disappear again when its account
            // closes. This cancels the read.
            if !self.isAccountOpen() { self.sheetDidClose(platformCoversSheets: true) }
            return callback
        }
        let result = await read(for: startReading()) { () -> (FoundData, ReviewSession.Opening)? in
            guard let sheet = try await pickSheet(clientID, signInForAccount) else { return nil }
            let opening = try await ReviewSession.Opening.read(from: store)
            let found = try await parser.run {
                try FoundData.inWorkbook(sheet.workbook, name: sheet.name, played: opening.played)
            }
            return (found, opening)
        }
        switch result {
        case nil, .success(nil): return
        case .success(let (found, opening)?):
            replaceImport { $0.open(found, opening: opening, from: nil) }
        case .failure(let error):
            logFailure(error)
            failure = sheetFailureMessage(error)
            // A sheet with no tunes throws what a file does, and is no file.
            reportReadFailure(error is GoogleSheetsError ? ImportReadFailure(error) : .other)
        }
    }

    private func sheetFailureMessage(_ error: any Error) -> String {
        switch error {
        case GoogleSheetsError.offline: ImportCopy.offline
        case GoogleSheetsError.refused: ImportCopy.sheetRefused
        case GoogleSheetsError.tooLarge, ImportTextError.tooLarge: ImportCopy.sheetTooLarge
        case ImportFile.ReadError.noTunes: ImportCopy.noTunesFound
        default: failureMessage(error)
        }
    }
}
