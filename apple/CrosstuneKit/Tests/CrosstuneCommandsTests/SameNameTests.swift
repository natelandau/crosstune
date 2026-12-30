import CrosstuneCommands
import Testing

private struct SameNameCase: Decodable, CustomTestStringConvertible, Sendable {
    struct Answer: Decodable, Equatable, Sendable {
        let kind: String
        let with: String?
    }

    struct Candidate: Decodable, Equatable, Sendable {
        let id: String
        let from: String
        let archived: Bool
    }

    struct Question: Decodable, Equatable, Sendable {
        let row: String
        let with: [Candidate]
        let answer: Answer?
    }

    let name: String
    let catalog: [ImportCaseTune]
    let rows: [ImportCaseTune]
    let answers: [String: Answer]?
    let mergeAll: Bool?
    let expected: [Question]

    var testDescription: String { name }
}

extension SameNameCase.Answer {
    init(_ answer: SameNameAnswer) {
        switch answer {
        case .merge(let id): self.init(kind: "merge", with: id)
        case .keepBoth: self.init(kind: "keepBoth", with: nil)
        }
    }

    var answer: SameNameAnswer { with.map { .merge(with: $0) } ?? .keepBoth }
}

extension SameNameCase.Question {
    init(_ question: SameNameQuestion) {
        self.init(
            row: question.row,
            with: question.candidates.map { candidate in
                let from =
                    switch candidate {
                    case .catalog: "catalog"
                    case .list: "list"
                    }
                return .init(id: candidate.id, from: from, archived: candidate.isArchived)
            },
            answer: question.answer.map { .init($0) })
    }
}

struct SameNameTests {
    @Test(arguments: importCases("same-name.json") as [SameNameCase])
    fileprivate func asksTheSharedQuestions(_ fixture: SameNameCase) throws {
        let catalog = CatalogNames(fixture.catalog.map(\.catalogTune))
        let rows = try fixture.rows.map { row in
            ReviewRow(key: try #require(row.id), tune: row.foundTune, included: row.included ?? true)
        }
        var answers = (fixture.answers ?? [:]).mapValues(\.answer)
        if fixture.mergeAll == true { answers = mergeAllAnswers(rows: rows, catalog: catalog, answers: answers) }

        let questions = sameNameQuestions(rows: rows, catalog: catalog, answers: answers)
        #expect(questions.map { SameNameCase.Question($0) } == fixture.expected)
    }
}
