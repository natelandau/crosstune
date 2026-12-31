import AuthenticationServices
import CrosstuneCommands
import CryptoKit
import Foundation
import Synchronization
import Testing

@testable import CrosstuneSync

/// Sign-in to Google, the choice of a sheet there, and the read of its cells.
@Suite(.timeLimit(.minutes(2)))
struct GoogleSheetsTests {
    private static let scope = "https://www.googleapis.com/auth/drive.file"
    private static let clientID = "123-abc.apps.googleusercontent.com"
    private static let scheme = "com.googleusercontent.apps.123-abc"

    /// What Google answers in one test.
    private struct Answers: Sendable {
        var token = StubGoogle.Answer.json(
            #"{"access_token": "secret", "refresh_token": "kept", "scope": "\#(GoogleSheetsTests.scope)"}"#)
        var sheet = StubGoogle.Answer.json(
            #"{"properties": {"title": "Jam"}, "sheets": [{"properties": {"title": "Fall", "sheetType": "GRID"}}]}"#)
        var values = StubGoogle.Answer.json(
            #"{"valueRanges": [{"range": "Fall!A1:Z1000", "values": [["Sally Ann"]]}]}"#)
        /// The cells of each tab with its dates as the sheet shows them, each cell in JSON.
        var shownCells: [String: [[String]]] = [:]
        /// The answer about the dates in place of the one from `shownCells`.
        var dates: StubGoogle.Answer?
    }

    private let id = UUID().uuidString

    /// The sheets with an answer to the sign-in page. `answer` gets the address of that page, and
    /// gives the parameters of the one that Google leads back to.
    private func sheets(
        _ answers: Answers = Answers(), signIn answer: @escaping @Sendable ([String: String]) -> [String: String]?
    ) throws -> GoogleSheets {
        let session = StubGoogle.session(id: id) { sent in
            let url = sent.url
            return switch url.host() {
            case "oauth2.googleapis.com": answers.token
            case "sheets.googleapis.com":
                if url.path().hasSuffix("values:batchGetByDataFilter") {
                    answers.dates ?? Self.shownDates(sent.body, in: answers.shownCells)
                } else {
                    url.path().hasSuffix("values:batchGet") ? answers.values : answers.sheet
                }
            default: .failure(.badURL)
            }
        }
        let sheets = GoogleSheets(clientID: Self.clientID, session: session) { page, scheme in
            #expect(scheme == Self.scheme)
            guard let parameters = answer(Self.parameters(of: page)) else {
                throw ASWebAuthenticationSessionError(.canceledLogin)
            }
            return try Self.callback(scheme, parameters)
        }
        return try #require(sheets)
    }

    /// The cells that each range of the request names and no others, as Google answers.
    private static func shownDates(_ body: String, in tabs: [String: [[String]]]) -> StubGoogle.Answer {
        struct Request: Decodable {
            struct Filter: Decodable { let a1Range: String }
            let dataFilters: [Filter]
            let dateTimeRenderOption: String
        }
        func column(_ letters: Substring) -> Int {
            letters.utf8.reduce(0) { $0 * 26 + Int($1 - UInt8(ascii: "A")) + 1 } - 1
        }
        guard let request = try? JSONDecoder().decode(Request.self, from: Data(body.utf8)),
            request.dateTimeRenderOption == "FORMATTED_STRING"
        else { return .json("{}", status: 400) }
        var matches: [String] = []
        for range in request.dataFilters.map(\.a1Range) {
            guard let match = range.wholeMatch(of: /'(.+)'!([A-Z]+)(\d+):([A-Z]+)(\d+)/),
                let firstRow = Int(match.3), let lastRow = Int(match.5)
            else { return .json("{}", status: 400) }
            let rows = tabs[String(match.1).replacing("''", with: "'")] ?? []
            let values = rows.prefix(lastRow).dropFirst(firstRow - 1).map { row in
                "[\(row.prefix(column(match.4) + 1).dropFirst(column(match.2)).joined(separator: ","))]"
            }
            matches.append(
                #"{"valueRange": {"range": "\#(range)", "values": [\#(values.joined(separator: ","))]}}"#)
        }
        return .json(#"{"valueRanges": [\#(matches.joined(separator: ","))]}"#)
    }

    private static func callback(_ scheme: String, _ parameters: [String: String]) throws -> URL {
        var callback = URLComponents()
        callback.scheme = scheme
        callback.path = "/oauth2redirect"
        callback.queryItems = parameters.map { URLQueryItem(name: $0.key, value: $0.value) }
        return try #require(callback.url)
    }

    private static func parameters(of page: URL) -> [String: String] {
        let items = URLComponents(url: page, resolvingAgainstBaseURL: false)?.queryItems ?? []
        return Dictionary(items.map { ($0.name, $0.value ?? "") }) { first, _ in first }
    }

    private static func chosen(_ page: [String: String]) -> [String: String] {
        ["state": page["state"] ?? "", "code": "4/a+b", "picked_file_ids": "file_1-A", "scope": scope]
    }

    private var sent: [StubGoogle.Sent] { StubGoogle.sent(id: id) }

    // MARK: Sign-in

    @Test func theChosenSheetIsReadWithTheCodeOfThisSignIn() async throws {
        let page = Mutex<[String: String]>([:])
        let sheet = try await sheets { parameters in
            page.withLock { $0 = parameters }
            return Self.chosen(parameters)
        }.pick()
        #expect(sheet?.name == "Jam")
        #expect(sheet?.workbook.tabs == [Workbook.Tab(name: "Fall", rows: [["Sally Ann"]])])
        #expect(sheet?.workbook.date1904 == false)

        let asked = page.withLock { $0 }
        #expect(asked["scope"] == Self.scope)
        #expect(asked["redirect_uri"] == "\(Self.scheme):/oauth2redirect")
        #expect(asked["code_challenge_method"] == "S256")
        // Google then asks for one sheet on the page where the person allows the access.
        #expect(asked["prompt"] == "consent")
        #expect(asked["trigger_onepick"] == "true")
        #expect(asked["mimetypes"] == "application/vnd.google-apps.spreadsheet")
        let token = try #require(sent.first)
        #expect(token.method == "POST")
        // A plus sign in a form is a space.
        #expect(token.body.contains("code=4%2Fa%2Bb"))
        let formPage = try #require(URL(string: "https://form.example/?\(token.body)"))
        let form = Self.parameters(of: formPage)
        let verifier = try #require(form["code_verifier"])
        #expect(verifier.utf8.count >= 43)
        let challenge = Data(SHA256.hash(data: Data(verifier.utf8))).base64EncodedString()
            .replacing("+", with: "-").replacing("/", with: "_").replacing("=", with: "")
        #expect(asked["code_challenge"] == challenge)
        #expect(sent.dropFirst().allSatisfy { $0.headers["Authorization"] == "Bearer secret" })
        #expect(sent.count == 3)
    }

    @Test func theSessionKeepsNothingOnTheDevice() {
        let configuration = URLSession.googleSheets.configuration
        #expect(configuration.urlCache == nil)
        #expect(configuration.httpCookieStorage == nil)
        #expect(configuration.httpShouldSetCookies == false)
        #expect(configuration.urlCredentialStorage == nil)
    }

    @Test func eachSignInHasItsOwnSecrets() async throws {
        let pages = Mutex<[[String: String]]>([])
        let sheets = try sheets { parameters in
            pages.withLock { $0.append(parameters) }
            return nil
        }
        _ = try await sheets.pick()
        _ = try await sheets.pick()
        let asked = pages.withLock { $0 }
        try #require(asked.count == 2)
        #expect(asked[0]["state"] != asked[1]["state"])
        #expect(asked[0]["code_challenge"] != asked[1]["code_challenge"])
    }

    @Test(
        "a callback with another state is refused",
        arguments: [
            ["state": "another", "code": "code", "picked_file_ids": "file"],
            ["code": "code", "picked_file_ids": "file"],
            ["state": "another", "error": "access_denied"],
        ])
    func aCallbackWithAnotherStateIsRefused(callback: [String: String]) async throws {
        let sheets = try sheets { _ in callback }
        await #expect(throws: GoogleSheetsError.refused) { try await sheets.pick() }
        #expect(sent.isEmpty)
    }

    /// The person closed Google's window, refused there, or chose no sheet.
    @Test(arguments: [nil, ["error": "access_denied"], ["code": "code"], ["code": "code", "picked_file_ids": ""]])
    func leavingGoogleWithNoSheetIsNoError(callback: [String: String]?) async throws {
        let sheets = try sheets { page in
            callback.map { $0.merging(["state": page["state"] ?? ""]) { first, _ in first } }
        }
        #expect(try await sheets.pick() == nil)
        #expect(sent.isEmpty)
    }

    @Test(arguments: [
        #"{"access_token": "secret"}"#,
        #"{"access_token": "secret", "scope": "openid https://www.googleapis.com/auth/drive.file.other"}"#,
        #"{"scope": "https://www.googleapis.com/auth/drive.file"}"#, "not JSON",
    ])
    func aTokenWithoutTheScopeReadsNothing(token: String) async throws {
        var answers = Answers()
        answers.token = .json(token)
        let sheets = try sheets(answers, signIn: Self.chosen)
        await #expect(throws: GoogleSheetsError.refused) { try await sheets.pick() }
        #expect(sent.count == 1)
    }

    @Test(arguments: ["../../drive/v3/files", "a?b", "a%2Fb", "a b", "ä"])
    func anOddFileIDGoesIntoNoAddress(file: String) async throws {
        let sheets = try sheets { page in
            Self.chosen(page).merging(["picked_file_ids": file]) { _, new in new }
        }
        await #expect(throws: GoogleSheetsError.refused) { try await sheets.pick() }
        #expect(sent.isEmpty)
    }

    @Test(arguments: [nil, "", "123-abc", "$(GOOGLE_CLIENT_ID)"])
    func aBuildWithNoClientIDHasNoSheets(clientID: String?) {
        #expect(GoogleSheets(clientID: clientID) { page, _ in page } == nil)
    }

    // MARK: Cells

    @Test func cellsReadAsThoseOfAnExcelFile() async throws {
        var answers = Answers()
        answers.values = .json(
            #"""
            {"valueRanges": [{"range": "Fall!A1:Z1000", "values": [
                [], ["Title", "BPM", "Learned", "Known"], ["", " "], ["Lost\r\nGirl", 0.30000000000000004, 45292, true],
                ["#N/A", 120.0, 1e20, false, "", null], ["", -2.5]
            ]}]}
            """#)
        let sheet = try await sheets(answers, signIn: Self.chosen).pick()
        #expect(
            sheet?.workbook.tabs.first?.rows == [
                ["Title", "BPM", "Learned", "Known"], ["Lost\nGirl", "0.3", "45292", "TRUE"],
                ["", "120", "100000000000000000000", "FALSE"], ["", "-2.5"],
            ])
        let request = try #require(sent.first { $0.url.path().hasSuffix("values:batchGet") })
        let values = Self.parameters(of: request.url)
        #expect(values["valueRenderOption"] == "UNFORMATTED_VALUE")
        #expect(values["dateTimeRenderOption"] == "SERIAL_NUMBER")
    }

    @Test func onlyTheCellsThatGoogleFormatsAsADateShowAsOne() async throws {
        // The last date is in column AB.
        let cells = [
            [], [#""Title""#, #""ID""#, #""Learned""#, #""Length""#],
            [#""Lost Girl""#, "43586", "43586", "0.0625"] + Array(repeating: #""""#, count: 23) + ["45000.75"], [],
            [#""Sally Ann""#, "43587", "43587"],
        ]
        var answers = Answers()
        answers.sheet = .json(
            #"""
            {"properties": {"title": "Jam"}, "sheets": [
                {"properties": {"title": "Plain", "sheetType": "GRID"}},
                {"properties": {"title": "Pete's", "sheetType": "GRID"}}
            ]}
            """#)
        answers.values = .json(
            #"""
            {"valueRanges": [
                {"range": "Plain!A1:Z1000", "values": [["BPM", "Year"], [120, 2019]]},
                {"range": "'Pete''s'!A1:AB1000", "values": [\#(
                    cells.map { "[\($0.joined(separator: ","))]" }.joined(separator: ","))]}
            ]}
            """#)
        // Google writes a date in the language of the sheet.
        var shown = cells
        shown[2][2] = #""5/1/2019""#
        shown[2][3] = #""1:30:00""#
        shown[2][27] = #""15.03.2023 18:00""#
        shown[4][2] = #""2 mai""#
        answers.shownCells = ["Pete's": shown]

        let sheet = try await sheets(answers, signIn: Self.chosen).pick()
        let tabs = try #require(sheet?.workbook.tabs)
        try #require(tabs.count == 2)
        #expect(tabs[0].rows == [["BPM", "Year"], ["120", "2019"]])
        #expect(
            tabs[1].rows == [
                ["Title", "ID", "Learned", "Length"],
                ["Lost Girl", "43586", "2019-05-01", "0.0625"] + Array(repeating: "", count: 23) + ["2023-03-15"],
                ["Sally Ann", "43587", "2019-05-02"],
            ])
    }

    @Test func aSheetWithTooMuchTextInItsDatesOpensWithNumbers() async throws {
        var answers = Answers()
        answers.values = .json(#"{"valueRanges": [{"range": "Fall!A1:Z1000", "values": [["Sally Ann", 43586]]}]}"#)
        answers.dates = .bytes(20_000_001)
        let sheet = try await sheets(answers, signIn: Self.chosen).pick()
        #expect(sheet?.workbook.tabs.map(\.rows) == [[["Sally Ann", "43586"]]])
    }

    @Test(arguments: [false, true])
    func onlyVisibleTabsWithCellsAreRead(leavesOutEmptyTab: Bool) async throws {
        var answers = Answers()
        answers.sheet = .json(
            #"""
            {"properties": {"title": "Jam"}, "sheets": [
                {"properties": {"title": "Chart", "sheetType": "OBJECT"}},
                {"properties": {"title": "Old", "sheetType": "GRID", "hidden": true}},
                {"properties": {"title": "Pete's & Jo's/1+1", "sheetType": "GRID"}},
                {"properties": {"title": "A1", "sheetType": "GRID"}},
                {"properties": {"title": "Empty", "sheetType": "GRID"}}
            ]}
            """#)
        // The empty tab has no values, or no part at all.
        answers.values = .json(
            #"""
            {"valueRanges": [
                {"range": "'Pete''s & Jo''s/1+1'!A1:Z1000", "values": [["Sally Ann"]]},
                {"range": "'A1'!A1:Z1000", "values": [["Lost Girl"]]}\#(
                    leavesOutEmptyTab ? "" : #", {"range": "Empty!A1:Z1000"}"#)
            ]}
            """#)
        let sheet = try await sheets(answers, signIn: Self.chosen).pick()
        #expect(
            sheet?.workbook.tabs == [
                Workbook.Tab(name: "Pete's & Jo's/1+1", rows: [["Sally Ann"]]),
                Workbook.Tab(name: "A1", rows: [["Lost Girl"]]), Workbook.Tab(name: "Empty", rows: []),
            ])
        let request = try #require(sent.last)
        let query = try #require(URLComponents(url: request.url, resolvingAgainstBaseURL: false))
        #expect(
            query.queryItems?.filter { $0.name == "ranges" }.map(\.value)
                == ["'Pete''s & Jo''s/1+1'", "'A1'", "'Empty'"])
        // A server reads a plus sign in a query as a space.
        #expect(query.percentEncodedQuery?.contains("+") == false)
    }

    @Test func aSheetWithManyTabsIsReadInGroups() async throws {
        var answers = Answers()
        let tabs = (1...23).map { #"{"properties": {"title": "Tab \#($0)", "sheetType": "GRID"}}"# }
        answers.sheet = .json(
            #"{"properties": {"title": "Jam"}, "sheets": [\#(tabs.joined(separator: ","))]}"#)
        let first = answers
        let id = id
        let session = StubGoogle.session(id: id) { sent in
            let url = sent.url
            if url.host() == "oauth2.googleapis.com" { return first.token }
            let query = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
            let ranges = query.filter { $0.name == "ranges" }.compactMap(\.value)
            if ranges.isEmpty { return first.sheet }
            let values = ranges.map { #"{"range": "\#($0)!A1:Z1000", "values": [["\#($0)"]]}"# }
            return .json(#"{"valueRanges": [\#(values.joined(separator: ","))]}"#)
        }
        let sheets = try #require(
            GoogleSheets(clientID: Self.clientID, session: session) { page, scheme in
                try Self.callback(scheme, Self.chosen(Self.parameters(of: page)))
            })
        let sheet = try await sheets.pick()
        #expect(sheet?.workbook.tabs.map(\.rows) == (1...23).map { [["'Tab \($0)'"]] })
        // Google lets a person read only so many times a minute.
        #expect(sent.count < 8)
    }

    /// Fall alone is larger than what a group of tabs can hold.
    @Test func aLargeTabRefusesNoOther() async throws {
        var answers = Answers()
        answers.sheet = .json(
            #"""
            {"properties": {"title": "Jam"}, "sheets": [
                {"properties": {"title": "Fall", "sheetType": "GRID"}},
                {"properties": {"title": "Spring", "sheetType": "GRID"}}
            ]}
            """#)
        let (first, id) = (answers, id)
        let session = StubGoogle.session(id: id) { sent in
            let url = sent.url
            if url.host() == "oauth2.googleapis.com" { return first.token }
            let query = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
            let ranges = query.filter { $0.name == "ranges" }.compactMap(\.value)
            if ranges.isEmpty { return first.sheet }
            let values = ranges.map { #"{"range": "\#($0)!A1:Z1000", "values": [["\#($0)"]]}"# }
            let space = ranges.contains("'Fall'") ? String(repeating: " ", count: 5_000_001) : ""
            return .json(#"{"valueRanges": [\#(values.joined(separator: ","))]\#(space)}"#)
        }
        let sheets = try #require(
            GoogleSheets(clientID: Self.clientID, session: session) { page, scheme in
                try Self.callback(scheme, Self.chosen(Self.parameters(of: page)))
            })
        let sheet = try await sheets.pick()
        #expect(
            sheet?.workbook.tabs == [
                Workbook.Tab(name: "Fall", rows: [["'Fall'"]]), Workbook.Tab(name: "Spring", rows: [["'Spring'"]]),
            ])
    }

    // MARK: Failures

    @Test func aSheetOverALimitIsRefused() async throws {
        let row = "[\(Array(repeating: "1", count: 250).joined(separator: ","))]"
        let manyCells = Array(repeating: row, count: 4_001)
        let longCell = String(repeating: "a", count: 50_001)
        for values in [
            StubGoogle.Answer.json(
                #"{"valueRanges": [{"range": "Fall!A1:Z1", "values": [\#(manyCells.joined(separator: ","))]}]}"#),
            .json(#"{"valueRanges": [{"range": "Fall!A1:Z1", "values": [["\#(longCell)"]]}]}"#),
            .bytes(20_000_001),
        ] {
            var answers = Answers()
            answers.values = values
            let sheets = try sheets(answers, signIn: Self.chosen)
            await #expect(throws: GoogleSheetsError.tooLarge) { try await sheets.pick() }
        }
    }

    private static let failures: [(StubGoogle.Answer, GoogleSheetsError)] = [
        (.failure(.notConnectedToInternet), .offline), (.failure(.timedOut), .timedOut),
        (.json("{}", status: 504), .timedOut),
        (.failure(.cannotConnectToHost), .other), (.json("{}", status: 403), .other), (.json("[]"), .other),
        // The token must reach no other address.
        (.redirect(to: "https://other.example/"), .other),
        // The cells of a tab that nobody asked for.
        (.json(#"{"valueRanges": [{"range": "Spring!A1:Z1000", "values": [["Sally Ann"]]}]}"#), .other),
    ]

    @Test(arguments: 0..<8)
    func aReadThatFailsSaysWhy(index: Int) async throws {
        let (answer, failure) = Self.failures[index]
        var answers = Answers()
        answers.values = answer
        let sheets = try sheets(answers, signIn: Self.chosen)
        await #expect(throws: failure) { try await sheets.pick() }
        #expect(sent.contains { $0.url.host() == "other.example" } == false)
    }

    @Test func aCancelledPickStopsAndReadsNoMore() async throws {
        var answers = Answers()
        answers.sheet = .stall
        let sheets = try sheets(answers, signIn: Self.chosen)
        let pick = Task { try await sheets.pick() }
        let id = id
        while StubGoogle.sent(id: id).count < 2 { try await Task.sleep(for: .milliseconds(5)) }
        pick.cancel()
        await #expect(throws: CancellationError.self) { try await pick.value }
        #expect(sent.count == 2)
    }

    /// The person can leave the import while Google's window is open, and choose a sheet there after.
    @Test func aSheetChosenAfterThePersonLeftIsNotRead() async throws {
        let id = id
        let session = StubGoogle.session(id: id) { _ in .stall }
        let (isOpen, opened) = AsyncStream<Void>.makeStream()
        let (isChosen, chosen) = AsyncStream<Void>.makeStream()
        let sheets = try #require(
            GoogleSheets(clientID: Self.clientID, session: session) { page, scheme in
                opened.finish()
                // The window does not close by itself, so this waits in a task that is not cancelled.
                await Task { for await _ in isChosen {} }.value
                return try Self.callback(scheme, Self.chosen(Self.parameters(of: page)))
            })
        let pick = Task { try await sheets.pick() }
        for await _ in isOpen {}
        pick.cancel()
        chosen.finish()
        await #expect(throws: CancellationError.self) { try await pick.value }
        #expect(sent.isEmpty)
    }
}
