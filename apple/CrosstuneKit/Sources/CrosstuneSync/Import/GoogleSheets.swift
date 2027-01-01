import AuthenticationServices
import CrosstuneCommands
import CryptoKit
import Foundation
import Security

/// The sheet that a person chose at Google, with the cells of its tabs.
public struct GoogleSheet: Equatable, Sendable {
    public let name: String
    public let workbook: Workbook

    public init(name: String, workbook: Workbook) {
        self.name = name
        self.workbook = workbook
    }
}

/// Why a sheet was not read. No case holds anything from Google or from the sheet.
public enum GoogleSheetsError: Error, Equatable, Sendable {
    case offline
    case timedOut
    /// The answer of the sign-in is not one to this app, or does not let it open the chosen sheet.
    case refused
    /// The sheet has too many bytes, cells, or characters.
    case tooLarge
    case other
}

/// Lets a person choose one of their Google Sheets, and reads it on this device.
///
/// Google gives access to the chosen sheet alone. No token outlives ``pick()``, and nothing of the
/// sheet goes anywhere but this device.
public struct GoogleSheets: Sendable {
    /// Shows a page of Google in a browser window, and gives the address with the callback scheme that
    /// Google leads to in the end.
    public typealias SignIn = @MainActor @Sendable (_ page: URL, _ callbackScheme: String) async throws -> URL

    private static let scope = "https://www.googleapis.com/auth/drive.file"
    private static let clientIDEnd = ".apps.googleusercontent.com"
    /// For the answers with the cells of one sheet, and again for its dates. A text of many bytes a
    /// character can reach it before the limit on characters.
    private static let byteLimit = 20_000_000
    /// For the answer about several tabs, which is decoded whole before the limits on cells and characters
    /// can stop it. Tabs that are larger together are read one at a time.
    private static let byteLimitOfGroup = 5_000_000
    /// How many tabs one request reads. Google lets a person make only so many requests a minute.
    private static let tabsPerRequest = 5

    private let clientID: String
    private let session: URLSession
    private let signIn: SignIn

    /// Gives nil when the build has no client ID of Google, and so cannot sign in.
    public init?(clientID: String?, session: URLSession = .googleSheets, signIn: @escaping SignIn) {
        guard Self.canSignIn(clientID: clientID), let clientID else { return nil }
        self.clientID = clientID
        self.session = session
        self.signIn = signIn
    }

    /// Whether the text is a client ID of Google.
    public static func canSignIn(clientID: String?) -> Bool { clientID?.hasSuffix(clientIDEnd) == true }

    /// Signs in to Google, lets the person choose a sheet there, and reads its cells. Gives nil when
    /// the person left without one.
    ///
    /// - Throws: ``GoogleSheetsError``, or `CancellationError` once the task is cancelled.
    public func pick() async throws -> GoogleSheet? {
        do {
            return try await readChosenSheet()
        } catch {
            // Its own error can hold an address with the ID of the sheet, so it goes no further.
            if Task.isCancelled { throw CancellationError() }
            switch error {
            case let error as GoogleSheetsError: throw error
            case WorkbookError.tooLarge: throw GoogleSheetsError.tooLarge
            case let error as URLError:
                switch error.code {
                case .notConnectedToInternet, .dataNotAllowed: throw GoogleSheetsError.offline
                case .timedOut: throw GoogleSheetsError.timedOut
                default: throw GoogleSheetsError.other
                }
            default: throw GoogleSheetsError.other
            }
        }
    }

    private func readChosenSheet() async throws -> GoogleSheet? {
        let verifier = try Self.randomText()
        guard let choice = try await chooseSheet(verifier: verifier) else { return nil }
        // The window can close with a choice after the person has left the import.
        try Task.checkCancellation()
        let token = try await token(for: choice.code, verifier: verifier)
        return try await read(choice.file, token: token)
    }

    // MARK: Sign-in

    private var scheme: String { "com.googleusercontent.apps.\(clientID.dropLast(Self.clientIDEnd.count))" }
    private var redirectAddress: String { "\(scheme):/oauth2redirect" }

    private struct Choice {
        let code: String
        /// The ID of the sheet.
        let file: String
    }

    private func chooseSheet(verifier: String) async throws -> Choice? {
        let state = try Self.randomText()
        let page = try address(
            "https://accounts.google.com/o/oauth2/v2/auth",
            [
                ("client_id", clientID), ("redirect_uri", redirectAddress), ("response_type", "code"),
                ("scope", Self.scope), ("prompt", "consent"), ("trigger_onepick", "true"),
                ("mimetypes", "application/vnd.google-apps.spreadsheet"),
                ("code_challenge", Data(SHA256.hash(data: Data(verifier.utf8))).base64URLText),
                ("code_challenge_method", "S256"), ("state", state),
            ])
        let callback: URL
        do {
            callback = try await signIn(page, scheme)
        } catch ASWebAuthenticationSessionError.canceledLogin {
            return nil
        }
        let parameters = URLComponents(url: callback, resolvingAgainstBaseURL: false)?.queryItems ?? []
        func value(_ name: String) -> String? { parameters.first { $0.name == name }?.value }

        // Another app can open an address with this scheme.
        guard value("state") == state else { throw GoogleSheetsError.refused }
        if let error = value("error") {
            if error == "access_denied" { return nil }
            throw GoogleSheetsError.refused
        }
        guard let file = value("picked_file_ids")?.split(separator: ",").first.map(String.init) else { return nil }
        // It becomes a part of an address.
        guard file.utf8.allSatisfy(\.isFileIDCharacter), let code = value("code") else {
            throw GoogleSheetsError.refused
        }
        return Choice(code: code, file: file)
    }

    private struct TokenAnswer: Decodable {
        let accessToken: String
        let scope: String

        enum CodingKeys: String, CodingKey {
            case accessToken = "access_token"
            case scope
        }
    }

    private func token(for code: String, verifier: String) async throws -> String {
        var request = URLRequest(url: try address("https://oauth2.googleapis.com/token"))
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        request.httpBody = Data(
            Self.encoded([
                ("client_id", clientID), ("code", code), ("code_verifier", verifier),
                ("grant_type", "authorization_code"), ("redirect_uri", redirectAddress),
            ]).utf8)
        var bytesLeft = 100_000
        let body = try await body(of: request, bytesLeft: &bytesLeft)
        // A person can take back the access on Google's page and still go on.
        guard let answer = try? JSONDecoder().decode(TokenAnswer.self, from: body),
            answer.scope.split(separator: " ").contains(Self.scope[...])
        else { throw GoogleSheetsError.refused }
        return answer.accessToken
    }

    /// Text that nobody can guess, from the system's secure source.
    private static func randomText() throws -> String {
        var bytes = [UInt8](repeating: 0, count: 32)
        guard SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes) == errSecSuccess else {
            throw GoogleSheetsError.other
        }
        return Data(bytes).base64URLText
    }

    // MARK: Cells

    /// Leaves out the spaces and line breaks that Google puts around each cell, which count as bytes.
    private static let compactAnswer = ("prettyPrint", "false")

    private struct SheetAnswer: Decodable {
        struct Properties: Decodable { let title: String }
        struct Tab: Decodable {
            struct Properties: Decodable {
                let title: String
                let sheetType: String
                let hidden: Bool?
            }
            let properties: Properties
        }
        let properties: Properties
        let sheets: [Tab]
    }

    private struct ValuesAnswer: Decodable {
        struct Range: Decodable {
            /// The name of the tab and its cells, such as `'Fall Jam'!A1:Z1000`.
            let range: String
            let values: [[SheetCell]]?

            /// The name of the tab, without the quotes that Google puts around some.
            var tab: String {
                // A name can hold the mark too, and the cells after it cannot.
                let name = range.lastIndex(of: "!").map { range[..<$0] } ?? range[...]
                guard name.count >= 2, name.hasPrefix("'"), name.hasSuffix("'") else { return String(name) }
                return String(name.dropFirst().dropLast()).replacing("''", with: "'")
            }

            /// The letters of the first column.
            var column: String {
                let cells = range.lastIndex(of: "!").map { range[range.index(after: $0)...] } ?? ""
                return String(cells.prefix(while: \.isLetter))
            }
        }
        let valueRanges: [Range]?
    }

    /// Asks for cells in the body, since the names of many tabs are too long for an address.
    private struct ShownDatesRequest: Encodable {
        struct Filter: Encodable { let a1Range: String }
        let dataFilters: [Filter]
        let valueRenderOption = "UNFORMATTED_VALUE"
        let dateTimeRenderOption = "FORMATTED_STRING"
    }

    private struct ShownDatesAnswer: Decodable {
        struct Match: Decodable { let valueRange: ValuesAnswer.Range }
        let valueRanges: [Match]?
    }

    private func read(_ file: String, token: String) async throws -> GoogleSheet {
        let base = "https://sheets.googleapis.com/v4/spreadsheets/\(file)"
        var bytesLeft = Self.byteLimit
        let sheet: SheetAnswer = try await answer(
            to: address(
                base,
                [("fields", "properties.title,sheets.properties(title,sheetType,hidden)"), Self.compactAnswer]),
            token: token, bytesLeft: &bytesLeft)
        // A tab with only a chart has no cells.
        let tabs = sheet.sheets.map(\.properties).filter { $0.sheetType == "GRID" && $0.hidden != true }.map(\.title)

        var builder = WorkbookBuilder()
        for start in stride(from: 0, to: tabs.count, by: Self.tabsPerRequest) {
            let group = Array(tabs[start..<min(start + Self.tabsPerRequest, tabs.count)])
            do {
                let cells = try await cells(of: group, at: base, token: token, bytesLeft: &bytesLeft)
                for tab in group { try builder.addTab(name: tab, rows: cells[tab] ?? []) }
            } catch GoogleSheetsError.tooLarge where group.count > 1 {
                for tab in group {
                    let cells = try await cells(of: [tab], at: base, token: token, bytesLeft: &bytesLeft)
                    try builder.addTab(name: tab, rows: cells[tab] ?? [])
                }
            }
        }
        try await showDates(in: &builder, at: base, token: token)
        return GoogleSheet(name: sheet.properties.title, workbook: builder.workbook)
    }

    /// Finds the numbers that the sheet shows as dates. Google writes a cell with the format of a date or a
    /// time as a text here, and any other number as a number. The text is in the language of the sheet, so
    /// the day comes from the number.
    private func showDates(in builder: inout WorkbookBuilder, at base: String, token: String) async throws {
        let columns = builder.dateColumns
        guard !columns.isEmpty else { return }
        var request = URLRequest(
            url: try address(
                "\(base)/values:batchGetByDataFilter",
                [("fields", "valueRanges.valueRange(range,values)"), Self.compactAnswer]))
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONEncoder().encode(
            ShownDatesRequest(dataFilters: columns.map { .init(a1Range: Self.range(of: $0)) }))
        var bytesLeft = Self.byteLimit
        let answer: ShownDatesAnswer
        do {
            answer = try await self.answer(to: request, token: token, bytesLeft: &bytesLeft)
        } catch GoogleSheetsError.tooLarge {
            // The cells are read and within the limits, so the sheet opens with its dates as numbers.
            return
        }
        // Google does not say that the parts are in the order of the request.
        let shown = Dictionary(
            (answer.valueRanges ?? []).map(\.valueRange).map { ([$0.tab, $0.column], $0.values ?? []) }
        ) { first, _ in first }
        for column in columns {
            guard let rows = shown[[column.tab, Self.letters(of: column.column)]] else { continue }
            try builder.showDates(in: column) { row in
                let row = row - column.rows.lowerBound
                guard rows.indices.contains(row), case .text = rows[row].first?.cell else { return false }
                return true
            }
        }
    }

    /// The cells as Google names them, such as `'Fall Jam'!B3:B5`.
    private static func range(of column: WorkbookBuilder.DateColumn) -> String {
        let letters = letters(of: column.column)
        return "\(quoted(column.tab))!\(letters)\(column.rows.lowerBound + 1):\(letters)\(column.rows.upperBound + 1)"
    }

    /// The name of a tab, as a range holds it.
    private static func quoted(_ tab: String) -> String { "'\(tab.replacing("'", with: "''"))'" }

    /// The letters that name a column, such as `AB` for 27.
    private static func letters(of column: Int) -> String {
        let letter = String(UnicodeScalar(UInt8(ascii: "A") + UInt8(column % 26)))
        return column < 26 ? letter : letters(of: column / 26 - 1) + letter
    }

    /// Reads tabs in one request, and gives the rows of each by its name.
    private func cells(
        of tabs: [String], at base: String, token: String, bytesLeft: inout Int
    ) async throws -> [String: [[WorkbookBuilder.Cell]]] {
        let ranges = tabs.map { ("ranges", Self.quoted($0)) }
        let answer: ValuesAnswer = try await answer(
            to: address(
                "\(base)/values:batchGet",
                ranges + [
                    ("valueRenderOption", "UNFORMATTED_VALUE"), ("dateTimeRenderOption", "SERIAL_NUMBER"),
                    ("fields", "valueRanges(range,values)"), Self.compactAnswer,
                ]),
            token: token, limit: tabs.count > 1 ? Self.byteLimitOfGroup : Self.byteLimit, bytesLeft: &bytesLeft)
        // A tab with no cells can have no part here. A part of no known tab means that a name was misread,
        // and the cells of a tab would be missing.
        let parts = (answer.valueRanges ?? []).map { ($0.tab, ($0.values ?? []).map { $0.map(\.cell) }) }
        guard parts.allSatisfy({ tabs.contains($0.0) }) else { throw GoogleSheetsError.other }
        return Dictionary(parts) { first, _ in first }
    }

    private func answer<Answer: Decodable>(
        to address: URL, token: String, limit: Int = byteLimit, bytesLeft: inout Int
    ) async throws -> Answer {
        try await answer(to: URLRequest(url: address), token: token, limit: limit, bytesLeft: &bytesLeft)
    }

    private func answer<Answer: Decodable>(
        to request: URLRequest, token: String, limit: Int = byteLimit, bytesLeft: inout Int
    ) async throws -> Answer {
        var request = request
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        let body = try await body(of: request, limit: limit, bytesLeft: &bytesLeft)
        return try JSONDecoder().decode(Answer.self, from: body)
    }

    // MARK: Requests

    /// Sends a request to the address that it names and no other. Takes at most `limit` bytes, and no more
    /// than `bytesLeft`.
    private func body(of request: URLRequest, limit: Int = byteLimit, bytesLeft: inout Int) async throws -> Data {
        let (bytes, response) = try await session.bytes(for: request, delegate: RefusedRedirects())
        switch (response as? HTTPURLResponse)?.statusCode {
        case 200: break
        case 504: throw GoogleSheetsError.timedOut
        default: throw GoogleSheetsError.other
        }
        let limit = min(limit, bytesLeft)
        var body = Data()
        for try await byte in bytes {
            guard body.count < limit else {
                bytes.task.cancel()
                throw GoogleSheetsError.tooLarge
            }
            body.append(byte)
        }
        bytesLeft -= body.count
        return body
    }

    private func address(_ text: String, _ query: [(String, String)] = []) throws -> URL {
        guard let url = URL(string: query.isEmpty ? text : "\(text)?\(Self.encoded(query))") else {
            throw GoogleSheetsError.other
        }
        return url
    }

    private static func encoded(_ parameters: [(String, String)]) -> String {
        parameters.map { "\($0.0)=\(queryEncoded($0.1))" }.joined(separator: "&")
    }
}

extension URLSession {
    /// A session for Google. It keeps no cache, cookies, or credentials, so nothing of a sheet or of the
    /// sign-in stays on the device. Each request has a limit on its whole time, since a slow answer that
    /// never pauses does not reach the limit on the wait for more of it.
    public static let googleSheets: URLSession = {
        let configuration = URLSessionConfiguration.withoutStorage
        configuration.timeoutIntervalForResource = 120
        return URLSession(configuration: configuration)
    }()
}

/// Follows no redirect, which could take a token to another address.
private final class RefusedRedirects: NSObject, URLSessionTaskDelegate {
    func urlSession(
        _ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest
    ) async -> URLRequest? { nil }
}

/// One cell as the Sheets API gives it.
private struct SheetCell: Decodable {
    let cell: WorkbookBuilder.Cell

    init(from decoder: any Decoder) throws {
        let value = try decoder.singleValueContainer()
        if value.decodeNil() {
            cell = .empty
        } else if let text = try? value.decode(String.self) {
            cell = .text(text)
        } else if let bool = try? value.decode(Bool.self) {
            cell = .bool(bool)
        } else {
            cell = .number(try value.decode(Double.self))
        }
    }
}

extension Data {
    /// Base64 in the form that an address can hold.
    fileprivate var base64URLText: String {
        base64EncodedString().replacing("+", with: "-").replacing("/", with: "_").replacing("=", with: "")
    }
}

extension UInt8 {
    fileprivate var isFileIDCharacter: Bool {
        switch self {
        case UInt8(ascii: "a")...UInt8(ascii: "z"), UInt8(ascii: "A")...UInt8(ascii: "Z"),
            UInt8(ascii: "0")...UInt8(ascii: "9"), UInt8(ascii: "-"), UInt8(ascii: "_"):
            true
        default: false
        }
    }
}
