import Testing

@testable import CrosstuneCommands

private func row(_ tuning: String?, tunings: [String: String] = [:], included: Bool = true) -> ReviewRow {
    ReviewRow(
        key: tuning ?? "", tune: FoundTune(title: "Lost Girl", tunings: tunings, looseTuning: tuning),
        included: included)
}

private struct SettleCase: CustomTestStringConvertible, Sendable {
    /// What the tune of a row holds afterwards.
    struct Settled: Equatable, Sendable {
        var tunings: [String: String] = [:]
        var loose: String?
        var notes: [String] = []
    }

    let testDescription: String
    var played: Set<String> = []
    let rows: [ReviewRow]
    let settled: [Settled]
    var assumed: [InstrumentTunings] = []
    var question: LooseTuningQuestion?
}

private let longTuning = String(repeating: "A", count: 101)

private let settleCases: [SettleCase] = [
    SettleCase(
        testDescription: "one of the musician's instruments has the tuning",
        played: ["violin", "guitar"], rows: [row("AEAE")], settled: [.init(tunings: ["violin": "Cross A (AEAE)"])]),
    SettleCase(
        testDescription: "two of the musician's instruments have the tuning",
        played: ["violin", "mandolin"], rows: [row("AEAE")], settled: [.init(loose: "AEAE")],
        question: .init(
            tuneCount: 1,
            instruments: [
                .init(instrument: "violin", tunings: ["AEAE"], tuneCount: 1),
                .init(instrument: "mandolin", tunings: ["AEAE"], tuneCount: 1),
            ])),
    SettleCase(
        testDescription: "the musician plays none that has the tuning",
        played: ["guitar"], rows: [row("gDGCD")], settled: [.init(loose: "gDGCD")],
        question: .init(
            tuneCount: 1, instruments: [.init(instrument: "five_string_banjo", tunings: ["gDGCD"], tuneCount: 1)])),
    SettleCase(
        testDescription: "no instrument is chosen and one alone has each tuning",
        rows: [row("AEAC#"), row("gDGCD"), row("gCGCD"), row("gDGCD")],
        settled: [
            .init(tunings: ["violin": "Calico (AEAC#)"]), .init(tunings: ["five_string_banjo": "Sawmill (gDGCD)"]),
            .init(tunings: ["five_string_banjo": "Double C (gCGCD)"]),
            .init(tunings: ["five_string_banjo": "Sawmill (gDGCD)"]),
        ],
        assumed: [
            .init(instrument: "violin", tunings: ["AEAC#"], tuneCount: 1),
            .init(instrument: "five_string_banjo", tunings: ["gDGCD", "gCGCD"], tuneCount: 3),
        ]),
    SettleCase(
        testDescription: "one question covers every tuning that is left",
        played: ["guitar"], rows: [row("AEAE"), row("DADGAD"), row(nil), row("EDAE"), row("DDAD"), row("ae-ae")],
        settled: [
            .init(loose: "AEAE"), .init(tunings: ["guitar": "DADGAD"]), .init(), .init(loose: "EDAE"),
            .init(loose: "DDAD"), .init(loose: "ae-ae"),
        ],
        question: .init(
            tuneCount: 4,
            instruments: [
                .init(instrument: "violin", tunings: ["AEAE", "DDAD"], tuneCount: 3),
                .init(instrument: "mandolin", tunings: ["AEAE"], tuneCount: 2),
            ])),
    SettleCase(
        testDescription: "a tuning that no instrument has asks alone",
        played: ["violin"], rows: [row("EDAE")], settled: [.init(loose: "EDAE")],
        question: .init(tuneCount: 1, instruments: [])),
    SettleCase(
        testDescription: "an unchecked row asks nothing",
        played: ["violin"], rows: [row("EDAE", included: false)], settled: [.init(loose: "EDAE")]),
    SettleCase(
        testDescription: "a tuning with no text is empty, and one too long becomes a note",
        rows: [row(" - "), row(longTuning)], settled: [.init(), .init(notes: ["Tuning \(longTuning)"])]),
    SettleCase(
        testDescription: "the tuning that the instrument has stays",
        played: ["violin"],
        rows: [
            row("AEAE", tunings: ["violin": "Cross A (AEAE)"]), row("AEAE", tunings: ["violin": "ae-ae"]),
            row("GDGD", tunings: ["violin": "Cross A (AEAE)"]), row("GDGD", tunings: ["violin": "My Own (GDGD)"]),
            row("AEAE", tunings: ["violin": " "]), row("AEAE", tunings: ["guitar": "DADGAD"]),
        ],
        settled: [
            .init(tunings: ["violin": "Cross A (AEAE)"]), .init(tunings: ["violin": "ae-ae"]),
            .init(tunings: ["violin": "Cross A (AEAE)"], notes: ["Violin Tuning GDGD"]),
            .init(tunings: ["violin": "My Own (GDGD)"], notes: ["Violin Tuning GDGD"]),
            .init(tunings: ["violin": "Cross A (AEAE)"]),
            .init(tunings: ["violin": "Cross A (AEAE)", "guitar": "DADGAD"]),
        ]),
]

private func values(_ rows: [ReviewRow]) -> [SettleCase.Settled] {
    rows.map { .init(tunings: $0.tune.tunings, loose: $0.tune.looseTuning, notes: $0.tune.notImported) }
}

struct LooseTuningsTests {
    @Test(arguments: settleCases)
    fileprivate func settlesEachTuning(_ example: SettleCase) {
        let result = settleTunings(rows: example.rows, played: example.played)
        #expect(values(result.rows) == example.settled)
        #expect(result.assumed == example.assumed)
        #expect(result.question == example.question)
    }

    @Test(arguments: [
        (
            LooseTuningAnswer.instrument("violin"),
            [
                SettleCase.Settled(tunings: ["violin": "Cross A (AEAE)"]), .init(tunings: ["violin": "EDAE"]),
                .init(tunings: ["violin": "Cross A (AEAE)"], notes: ["Violin Tuning EDAE"]),
                .init(tunings: ["violin": "-"], notes: ["Violin Tuning ()"]), .init(),
            ]
        ),
        (
            .dontImport,
            [
                .init(), .init(), .init(tunings: ["violin": "Cross A (AEAE)"]), .init(tunings: ["violin": "-"]),
                .init(),
            ]
        ),
    ])
    fileprivate func theAnswerIsUsedForEveryTuningThatIsLeft(
        _ answer: LooseTuningAnswer, _ expected: [SettleCase.Settled]
    ) {
        let rows = [
            row("AEAE"), row("EDAE"), row("EDAE", tunings: ["violin": "Cross A (AEAE)"]),
            row("()", tunings: ["violin": "-"]), row(nil),
        ]
        #expect(values(answerLooseTunings(answer, rows: rows)) == expected)
    }

    /// A tuning column reads a text for its instrument in the same way.
    @Test(arguments: [
        ("Cross A", "violin", "Cross A (AEAE)"),
        ("[ae-ae]", "violin", "Cross A (AEAE)"),
        ("cross a  (A E A E)", "violin", "Cross A (AEAE)"),
        ("-AEAE", "violin", "Cross A (AEAE)"),
        ("G-DGD -", "violin", "Cross G (GDGD)"),
        ("Cross A - AEAE", "violin", "Cross A (AEAE)"),
        (":AEAE", "violin", ":AEAE"),
        ("aeac\u{266F}", "violin", "Calico (AEAC#)"),
        ("Standard", "guitar", "Standard (EADGBE)"),
        ("dadgad", "guitar", "DADGAD"),
        ("DAd", "mountain_dulcimer", "DAd"),
        ("Dad", "mountain_dulcimer", "Dad"),
        ("Cross A GDGD", "violin", "Cross A GDGD"),
        ("Cross A", "guitar", "Cross A"),
        ("H\u{131}gh Bass", "violin", "H\u{131}gh Bass"),
    ])
    func theChosenInstrumentStoresItsOwnTuningOrTheTextAsWritten(
        written: String, instrument: String, stored: String
    ) {
        let rows = answerLooseTunings(.instrument(instrument), rows: [row(written)])
        #expect(rows.map(\.tune.tunings) == [[instrument: stored]])
    }
}
