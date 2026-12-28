import Foundation
import Testing

/// Every sheet, dialog, and file or photo picker in the UI covers the shell while it is up, so the record
/// slot and the menu commands are disabled. A sheet's root view marks itself with
/// `.shellSheet()` or `.partHeightSheet()`, or the presentation marks the content it builds; a dialog, alert, file picker, or share sheet has no
/// root view of its own, so the view presenting it carries `.coversShell(_:)` on the line before.
struct PresentationClaimTests {
    /// Presentations nested inside a sheet that already covers the shell, by file, modifier, and
    /// text on the modifier's line or the next that names the one presentation.
    private static let nested: [(file: String, modifier: String, marker: String)] = [
        ("RecordSheet.swift", ".confirmationDialog(", "RecordSheetModel.discardTitle")
    ]

    private static func isNested(_ source: Source, line index: Int, modifier: String) -> Bool {
        let near = source.lines[index..<min(index + 2, source.lines.count)].joined(separator: "\n")
        return nested.contains { $0.file == source.name && $0.modifier == modifier && near.contains($0.marker) }
    }

    private struct Source {
        let name: String
        let lines: [String]
        var text: String { lines.joined(separator: "\n") }
    }

    private static func readSources() throws -> [Source] {
        try SourceScan.files().map {
            Source(
                name: $0.lastPathComponent,
                lines: try String(contentsOf: $0, encoding: .utf8).components(separatedBy: "\n"))
        }
    }

    @Test func everyDialogAlertAndFilePickerCoversTheShell() throws {
        var missing: [String] = []
        for source in try Self.readSources() {
            for (index, line) in source.lines.enumerated() {
                let trimmed = line.trimmingCharacters(in: .whitespaces)
                guard
                    let modifier = [
                        ".confirmationDialog(", ".alert(", ".fileImporter(", ".fileExporter(", ".shareSheet(",
                        ".photosPicker(", ".alertWithDefaultButton ",
                    ]
                    .first(where: trimmed.hasPrefix)
                else { continue }
                if Self.isNested(source, line: index, modifier: modifier) { continue }
                let previous = source.lines[..<index].last { !$0.trimmingCharacters(in: .whitespaces).hasPrefix("//") }
                if previous?.trimmingCharacters(in: .whitespaces).hasPrefix(".coversShell(") != true {
                    missing.append("\(source.name):\(index + 1) \(modifier)")
                }
            }
        }
        #expect(missing.isEmpty, "Add .coversShell(_:) on the line before: \(missing)")
    }

    @Test func everySheetsRootViewCoversTheShell() throws {
        let sources = try Self.readSources()
        let viewPattern = /struct (\w+)(?:<[^>]*>)?: View/
        var files: [String: Source] = [:]
        for source in sources {
            for match in source.text.matches(of: viewPattern) { files[String(match.1)] = source }
        }
        var missing: [String] = []
        for source in sources {
            for (index, line) in source.lines.enumerated() {
                let trimmed = line.trimmingCharacters(in: .whitespaces)
                guard let modifier = [".sheet(", ".fullScreenCover("].first(where: trimmed.hasPrefix) else { continue }
                if Self.isNested(source, line: index, modifier: modifier) { continue }
                // The first view the presentation builds within its next lines is its root, called
                // or passed as `View.init`.
                let body = source.lines[index..<min(index + 10, source.lines.count)].joined(separator: "\n")
                // A presenter that builds its content from a closure marks that content itself.
                if body.contains(".shellSheet()") || body.contains(".partHeightSheet()") { continue }
                let root = body.matches(of: /\b([A-Z]\w*)(?:\(|\.init\b)/).map { String($0.1) }.first {
                    files[$0] != nil
                }
                guard let root, let file = files[root] else {
                    missing.append("\(source.name):\(index + 1) has no root view")
                    continue
                }
                if !file.text.contains(".shellSheet()") && !file.text.contains(".partHeightSheet()") {
                    missing.append("\(source.name):\(index + 1) \(root)")
                }
            }
        }
        #expect(missing.isEmpty, "Mark the sheet's root with .shellSheet() or .partHeightSheet(): \(missing)")
    }

    /// The Plan sheet claims the shell only once it shows, after the presenter asks for it, so
    /// the shell holds its menus from the request, or a menu command could open another sheet in
    /// between.
    @Test func theShellIsCoveredFromThePlanSheetsRequest() throws {
        let shell = try #require(try Self.readSources().first { $0.name == "AppShell.swift" })
        let index = try #require(
            shell.lines.firstIndex { $0.trimmingCharacters(in: .whitespaces).hasPrefix(".modifier(PlanSheets(") })
        let previous = shell.lines[..<index].last { !$0.trimmingCharacters(in: .whitespaces).hasPrefix("//") }
        #expect(previous?.trimmingCharacters(in: .whitespaces) == ".coversShellMenus(premium?.presented != nil)")
    }

    /// The window presents no Plan sheet while the Settings sheet is up, so the Settings sheet
    /// presents it, or it would show nowhere.
    @Test func theSettingsSheetPresentsThePlanSheet() throws {
        let settings = try #require(try Self.readSources().first { $0.name == "SettingsSheet.swift" })
        let host = try #require(
            settings.lines.first { $0.trimmingCharacters(in: .whitespaces).hasPrefix(".modifier(PlanSheets(") })
        #expect(host.contains("host: .settingsSheet, place: place"))
    }

    /// A turn or a resize can make a layout, a page, or a row again, and a sheet that one of those
    /// presents is lost with what the person typed in it. So these belong to the shell's own body.
    @Test func theShellPresentsTheSheetsThatHoldTypedWork() throws {
        let sources = try Self.readSources().map { source in
            (
                name: source.name,
                text: SourceScan.iOSCompiled(SourceScan.withoutPreviews(SourceScan.withoutComments(source.text)))
            )
        }
        func files(calling view: String) throws -> Set<String> {
            let call = try Regex("\\b\(view)\\(")
            return Set(sources.filter { $0.text.contains(call) }.map(\.name))
        }
        #expect(try files(calling: "ImportSheet") == ["ShellPresentedSheet.swift"])
        // The export that the Plan sheet offers opens over the page of a recording.
        #expect(
            try files(calling: "ExportDataSheet") == ["ShellPresentedSheet.swift", "RecordingExportSheet.swift"])
        #expect(try files(calling: "SettingsSheet") == ["SettingsSheetPresentation.swift"])
        #expect(try files(calling: "DeleteAccountSheet") == ["ShellPresentedSheet.swift"])
        // The offer after a purchase covers the window from the shell's own body.
        #expect(
            try files(calling: "SignInSheet") == [
                "ShellPresentedSheet.swift", "AfterPurchaseOffer.swift", "AccountOffer.swift", "AccountOfferRow.swift",
            ])
        let presenter = ".modifier(ShellPresentedSheets(place: place, host: .window))"
        // With no opener, a button that opens one of these sheets does nothing and gives no error.
        let opener = ".environment(\\.openShellSheet, ShellSheetOpener(place: place))"
        let account = try #require(sources.first { $0.name == "AccountSections.swift" }).text
        #expect(account.contains(".sheet(") == false)
        #expect(account.contains(presenter) && account.contains(opener))

        let shell = try #require(sources.first { $0.name == "AppShell.swift" }).text
        let body = try #require(shell.firstRange(of: "var body: some View "))
        let shellBody = SourceScan.call(in: shell, opening: body.upperBound)
        #expect(shellBody.contains(".modifier(SettingsSheetPresentation(place: place))"))
        #expect(shellBody.contains(presenter) && shellBody.contains(opener))
        let settings = try #require(sources.first { $0.name == "SettingsSheet.swift" }).text
        #expect(settings.contains(".modifier(ShellPresentedSheets(place: place, host: .settingsSheet))"))
    }

    /// Allowing AI in an import changes a row beside the one that opened it.
    @Test func noRowOfTheSettingsWindowPresentsTheImport() throws {
        let sources = try Self.readSources()
        let presenters = sources.filter {
            SourceScan.macCompiled(SourceScan.withoutComments($0.text)).contains(/\bImportSheet\(/)
        }
        #expect(Set(presenters.map(\.name)) == ["ImportExportSections.swift", "CatalogScreen.swift"])

        let source = try #require(sources.first { $0.name == "ImportExportSections.swift" })
        let chars = Array(SourceScan.macCompiled(SourceScan.withoutComments(source.text)))
        let text = String(chars)
        let card = try #require(text.firstRange(of: "MacFormSection("))
        let open = text.distance(from: text.startIndex, to: card.upperBound) - 1
        let onCard = SourceScan.modifiers(in: chars, after: SourceScan.matching(chars, from: open))
        #expect(onCard.count { $0 == "sheet" } == text.ranges(of: ".sheet(").count)
    }

    /// The update prompt's cover reads the shell's covers from the environment, so it sits inside
    /// the shell, above the lines that supply them; outside it the cover would claim nothing.
    @Test func theUpdatePromptCoversTheShellFromInsideIt() throws {
        let shell = try #require(try Self.readSources().first { $0.name == "AppShell.swift" })
        let lines = shell.lines.map { $0.trimmingCharacters(in: .whitespaces) }
        let prompt = try #require(lines.firstIndex { $0.hasPrefix(".updatePrompt(") })
        let openSheets = try #require(lines.firstIndex { $0.hasPrefix(".environment(\\.openSheets,") })
        let recordCover = try #require(lines.firstIndex { $0.hasPrefix(".environment(\\.recordCover,") })
        #expect(prompt < openSheets && prompt < recordCover)
    }

    /// Any page of the import can be closed or replaced, and the model waits for the answer. So the
    /// question belongs to the whole sheet: on a page or a button, it would show nowhere once
    /// another page is on screen.
    @Test func everyPageOfTheImportCanAskBeforeItIsLost() throws {
        let sources = try Self.readSources().map { (name: $0.name, text: SourceScan.withoutComments($0.text)) }
        let places = sources.filter { $0.text.contains("DiscardQuestion(") }.map(\.name)
        #expect(places == ["ImportSheet.swift"])

        let sheet = try #require(sources.first { $0.name == "ImportSheet.swift" }).text
        #expect(sheet.ranges(of: "DiscardQuestion(").count == 1)
        for platform in [SourceScan.iOSCompiled(sheet), SourceScan.macCompiled(sheet)] {
            #expect(platform.ranges(of: ".modifier(ImportLifecycle(").count == 1)
            let lifecycle = try #require(platform.firstRange(of: "struct ImportLifecycle: ViewModifier "))
            #expect(SourceScan.call(in: platform, opening: lifecycle.upperBound).contains("DiscardQuestion("))
        }
    }

    /// The naming sheet opens over the location editor, so a rename that hid it from the scan
    /// fails here rather than passing quietly.
    @Test func theNameLocationSheetIsChecked() throws {
        let sources = try Self.readSources()
        let page = try #require(sources.first { $0.name == "LocationEditor.swift" })
        let sheet = page.lines.firstIndex { $0.trimmingCharacters(in: .whitespaces).hasPrefix(".sheet(") }
        let opened = try #require(sheet)
        #expect(page.lines[opened..<min(opened + 10, page.lines.count)].joined().contains("NameLocationSheet("))
        let naming = try #require(sources.first { $0.name == "NameLocationSheet.swift" })
        #expect(naming.text.contains("struct NameLocationSheet: View"))
        #expect(naming.text.contains(".shellSheet()"))
    }

    /// The scan pickers and viewer are presentations the checks above must see, so a rename
    /// that hid them from the scan fails here rather than passing quietly.
    @Test func theScanPickersAndViewerAreChecked() throws {
        let sources = try Self.readSources()
        let menu = try #require(sources.first { $0.name == "ScanAddMenu.swift" })
        let presentations = menu.lines.map { $0.trimmingCharacters(in: .whitespaces) }
        #expect(presentations.contains { $0.hasPrefix(".fileImporter(") })
        #expect(presentations.contains { $0.hasPrefix(".photosPicker(") })
        #expect(presentations.contains { $0.hasPrefix(".fullScreenCover(") })
        let viewer = try #require(sources.first { $0.name == "ScanViewer.swift" })
        #expect(viewer.text.contains("struct ScanViewer: View"))
        #expect(viewer.text.contains(".shellSheet()"))
        // A broken scan's Delete confirms first, since a captured scan is the only copy.
        #expect(viewer.lines.contains { $0.trimmingCharacters(in: .whitespaces).hasPrefix(".confirmsScanDelete(") })
        let scanner = try #require(sources.first { $0.name == "DocumentScanner.swift" })
        #expect(scanner.text.contains(".shellSheet()"))
    }
}
