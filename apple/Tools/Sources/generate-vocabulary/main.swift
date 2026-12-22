// Writes the client's copy of every value and limit the API validates, from the committed
// OpenAPI document. Run by `just contract`; the drift check in CI fails when the output is stale.
//
// Usage: generate-vocabulary <api/openapi.json> <Vocabulary.swift>

import Foundation

struct GenerationError: Error, CustomStringConvertible {
    let description: String
}

/// Enum schema name to the array's Swift name, in the order they are emitted. A schema
/// missing here fails the run, so a new list gets a deliberate client name rather than an
/// invented one.
let arrayNames: [(schema: String, swift: String)] = [
    ("AudioQuality", "audioQualities"),
    ("Instrument", "instruments"),
    ("Mode", "modes"),
    ("PlayFirst", "playFirsts"),
    ("Provider", "providers"),
    ("RecordingOrigin", "recordingOrigins"),
    ("RecordingPrecision", "recordingPrecisions"),
    ("RecordingSource", "recordingSources"),
    ("RecordingState", "recordingStates"),
    ("SearchStatus", "searchStatuses"),
    ("TimeSignature", "timeSignatures"),
    ("TuneStatus", "statuses"),
]

/// Enum schemas emitted as Swift enums inside `Vocabulary`, for a value set the client names
/// one case at a time rather than lists. A schema missing here is simply not emitted; one
/// listed but absent from the document fails the run.
let enumTypes: [String] = ["IsolateEffect", "PlayContext", "ScanViewContext"]

/// Constant schema name to the Swift name of its value, for a fixed value the client compares
/// against: a string, an integer, a list of strings, or a list of objects. A schema missing from
/// the document fails the run, so a renamed schema cannot leave the client without its value. A
/// list of objects also emits a struct named after its item schema.
let constantNames: [(schema: String, swift: String)] = [
    ("TombstoneUrl", "tombstoneURL"),
    ("MaxCascadedRows", "maxCascadedRows"),
    ("CascadingTables", "cascadingTables"),
    ("CascadeEdges", "cascadeEdges"),
    ("ViolinTunings", "violinTunings"),
]

/// A limits namespace to the row schemas it gathers string and array limits from, in the
/// order they are emitted. A tune and its user row are one form to the client, so their
/// limits are one namespace. A row missing here fails the run, so a renamed schema cannot
/// silently empty a namespace.
let limitNamespaces: [(name: String, rows: [String])] = [
    ("Tune", ["TuneRow", "UserTuneRow", "InstrumentTuning"]),
    ("List", ["ListRow"]),
    ("Link", ["RecordingLinkRow"]),
    ("Place", ["PlaceRow"]),
    ("Recording", ["RecordingRow"]),
    ("RecordingLoop", ["RecordingLoopRow"]),
]

/// A ranges namespace to the schema and fields it reads minimum/maximum from, in the order
/// they are emitted. A field missing its range fails the run, so the client's own range is
/// never silently narrower or wider than what the API actually enforces.
let rangeNamespaces: [(name: String, schema: String, fields: [String])] = [
    (
        "Recording", "RecordingData",
        [
            "isolate_high_hz", "isolate_low_hz", "isolate_pan_end", "isolate_pan_start", "pitch_cents",
            "place_accuracy_m", "speed_percent",
        ]
    ),
    ("RecordingLoop", "RecordingLoopRow", ["color"]),
    ("UserSettings", "UserSettingsRow", ["tuner_a4_hz"]),
]

func camelCase(_ snakeCase: String) -> String {
    let parts = snakeCase.split(separator: "_")
    guard let first = parts.first else { return snakeCase }
    let rest = parts.dropFirst().map { $0.prefix(1).uppercased() + $0.dropFirst() }
    return ([String(first)] + rest).joined()
}

/// An array property's max items when its items also carry a length, which `limit(of:)`
/// reports in its place.
func count(of property: [String: Any]) -> Int? {
    guard let items = property["items"] as? [String: Any], items["maxLength"] is Int else { return nil }
    return property["maxItems"] as? Int
}

/// A string property's max length, directly, under `anyOf`, or on its array items; else an
/// array property's max items.
func limit(of property: [String: Any]) -> Int? {
    let anyOf = (property["anyOf"] as? [[String: Any]]) ?? []
    let items = (property["items"] as? [String: Any]).map { [$0] } ?? []
    for candidate in [property] + anyOf + items {
        if candidate["type"] as? String == "string", let maxLength = candidate["maxLength"] as? Int {
            return maxLength
        }
    }
    for candidate in [property] + anyOf {
        if candidate["type"] as? String == "array", let maxItems = candidate["maxItems"] as? Int {
            return maxItems
        }
    }
    return nil
}

/// A number property's minimum and maximum, directly or under `anyOf`.
func range(of property: [String: Any]) -> (min: Int, max: Int)? {
    let anyOf = (property["anyOf"] as? [[String: Any]]) ?? []
    var minimum: Int?
    var maximum: Int?
    for candidate in [property] + anyOf {
        minimum = minimum ?? candidate["minimum"] as? Int
        maximum = maximum ?? candidate["maximum"] as? Int
    }
    guard let minimum, let maximum else { return nil }
    return (minimum, maximum)
}

/// A JSON integer, or nil for any other value.
func integerValue(_ value: Any?) -> Int? {
    // JSONSerialization reads a JSON number as NSNumber, which also casts to Bool and Double.
    guard let number = value as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID() else { return nil }
    return Int(exactly: number.doubleValue)
}

func quote(_ value: String) -> String {
    "\"\(value.replacing("\\", with: "\\\\").replacing("\"", with: "\\\""))\""
}

/// A constant schema's value as the Swift text after its name, or nil for a value of another
/// kind.
func constantSource(_ value: Any?) -> String? {
    if let text = value as? String { return " = \(quote(text))" }
    if let integer = integerValue(value) { return " = \(integer)" }
    if let texts = value as? [String] { return ": [String] = [\(texts.map(quote).joined(separator: ", "))]" }
    return nil
}

/// One field of a struct emitted for a list of objects: a string, an integer, or a string enum
/// emitted as a nested Swift enum named after the field.
struct ObjectField {
    let key: String
    let enumValues: [String]?
    let isInteger: Bool

    var swiftName: String { camelCase(key) }
    var enumName: String { swiftName.prefix(1).uppercased() + swiftName.dropFirst() }
    var swiftType: String { enumValues != nil ? enumName : isInteger ? "Int" : "String" }

    func source(_ value: Any?, in schemaName: String) throws -> String {
        if let enumValues, let text = value as? String, enumValues.contains(text) { return ".\(camelCase(text))" }
        if enumValues == nil, !isInteger, let text = value as? String { return quote(text) }
        if isInteger, let integer = integerValue(value) { return String(integer) }
        let shown = String(describing: value ?? "nil")
        throw GenerationError(description: "\(schemaName) item has \(key) \(shown), which its schema does not allow")
    }
}

/// The struct and the constant lines for a constant schema whose value is a list of objects. Fields
/// follow the item schema's `required` order, so the output does not depend on key order in the
/// document.
func objectListLines(schemaName: String, swiftName: String, values: [[String: Any]], schemas: [String: Any]) throws
    -> (structLines: [String], constantLines: [String])
{
    guard let schema = schemas[schemaName] as? [String: Any],
        let items = schema["items"] as? [String: Any],
        let ref = items["$ref"] as? String,
        let itemName = ref.split(separator: "/").last.map(String.init),
        let itemSchema = schemas[itemName] as? [String: Any],
        let required = itemSchema["required"] as? [String],
        let properties = itemSchema["properties"] as? [String: Any]
    else {
        throw GenerationError(description: "\(schemaName) items name no schema with required properties")
    }
    let fields = try required.map { key in
        guard let property = properties[key] as? [String: Any] else {
            throw GenerationError(description: "\(itemName) requires \(key) but has no such property")
        }
        return ObjectField(
            key: key, enumValues: property["enum"] as? [String], isInteger: property["type"] as? String == "integer")
    }

    var structLines = ["", "    public struct \(itemName): Sendable, Hashable {"]
    for field in fields {
        guard let enumValues = field.enumValues else { continue }
        structLines.append("        public enum \(field.enumName): String, CaseIterable, Sendable {")
        for value in enumValues {
            let name = camelCase(value)
            let rawValue = name == value ? "" : " = \(quote(value))"
            structLines.append("            case \(name)\(rawValue)")
        }
        structLines.append("        }")
        structLines.append("")
    }
    for field in fields {
        structLines.append("        public let \(field.swiftName): \(field.swiftType)")
    }
    structLines.append("    }")

    var constantLines = ["    public static let \(swiftName): [\(itemName)] = ["]
    for value in values {
        let arguments = try fields.map { "\($0.swiftName): \(try $0.source(value[$0.key], in: schemaName))" }
        constantLines.append("        \(itemName)(\(arguments.joined(separator: ", "))),")
    }
    constantLines.append("    ]")
    return (structLines, constantLines)
}

func render(_ document: [String: Any]) throws -> String {
    guard let components = document["components"] as? [String: Any],
        let schemas = components["schemas"] as? [String: Any]
    else {
        throw GenerationError(description: "no components.schemas in the document")
    }

    var lines = [
        "// Generated by Tools/Sources/generate-vocabulary from api/openapi.json. Do not edit.",
        "// The API is the source of every value and limit here; see api/src/crosstune/vocabulary.py.",
        "",
        "public enum Vocabulary {",
    ]

    for (schemaName, swiftName) in arrayNames {
        guard let schema = schemas[schemaName] as? [String: Any],
            schema["type"] as? String == "string",
            let enumValues = schema["enum"] as? [String]
        else {
            throw GenerationError(description: "no string enum schema named \(schemaName); update arrayNames")
        }
        let values = enumValues.map(quote).joined(separator: ", ")
        lines.append("    public static let \(swiftName): [String] = [\(values)]")
    }

    var objectStructLines: [String] = []
    for (schemaName, swiftName) in constantNames {
        guard let schema = schemas[schemaName] as? [String: Any] else {
            throw GenerationError(description: "no constant schema named \(schemaName); update constantNames")
        }
        if let objects = schema["const"] as? [[String: Any]], !objects.isEmpty {
            let emitted = try objectListLines(
                schemaName: schemaName, swiftName: swiftName, values: objects, schemas: schemas)
            lines.append(contentsOf: emitted.constantLines)
            objectStructLines.append(contentsOf: emitted.structLines)
            continue
        }
        guard let source = constantSource(schema["const"]) else {
            throw GenerationError(
                description: "constant schema \(schemaName) has const \(String(describing: schema["const"] ?? "nil")); "
                    + "expected a string, an integer, a list of strings, or a list of objects")
        }
        lines.append("    public static let \(swiftName)\(source)")
    }
    lines.append(contentsOf: objectStructLines)

    for schemaName in enumTypes {
        guard let schema = schemas[schemaName] as? [String: Any],
            schema["type"] as? String == "string",
            let enumValues = schema["enum"] as? [String]
        else {
            throw GenerationError(description: "no string enum schema named \(schemaName); update enumTypes")
        }
        lines.append("")
        lines.append("    public enum \(schemaName): String, CaseIterable, Sendable {")
        for value in enumValues {
            let name = camelCase(value)
            lines.append(name == value ? "        case \(name)" : "        case \(name) = \(quote(value))")
        }
        lines.append("    }")
    }

    lines.append("")
    lines.append("    public enum Limits {")
    for (namespaceName, rows) in limitNamespaces {
        var fields: [(name: String, limit: Int)] = []
        for row in rows {
            guard let schema = schemas[row] as? [String: Any],
                let properties = schema["properties"] as? [String: Any]
            else {
                throw GenerationError(description: "no row schema named \(row); update limitNamespaces")
            }
            for (field, property) in properties {
                guard let property = property as? [String: Any], let value = limit(of: property) else { continue }
                fields.append((camelCase(field), value))
                if let count = count(of: property) {
                    fields.append((camelCase(field + "_count"), count))
                }
            }
        }
        lines.append("        public enum \(namespaceName) {")
        // Dictionary key order from JSONSerialization is unspecified, so fields are sorted
        // here to make a fresh run byte-identical every time.
        for (name, value) in fields.sorted(by: { $0.name < $1.name }) {
            lines.append("            public static let \(name) = \(value)")
        }
        lines.append("        }")
    }
    lines.append("    }")

    lines.append("")
    lines.append("    public enum Ranges {")
    for (namespaceName, schemaName, fields) in rangeNamespaces {
        guard let schema = schemas[schemaName] as? [String: Any],
            let properties = schema["properties"] as? [String: Any]
        else {
            throw GenerationError(description: "no schema named \(schemaName); update rangeNamespaces")
        }
        lines.append("        public enum \(namespaceName) {")
        for field in fields {
            guard let property = properties[field] as? [String: Any], let bounds = range(of: property) else {
                throw GenerationError(description: "no range on \(schemaName).\(field); update rangeNamespaces")
            }
            lines.append("            public static let \(camelCase(field)) = \(bounds.min)...\(bounds.max)")
        }
        lines.append("        }")
    }
    lines.append("    }")

    lines.append("}")
    lines.append("")
    return lines.joined(separator: "\n")
}

let arguments = CommandLine.arguments
guard arguments.count == 3 else {
    FileHandle.standardError.write(Data("usage: generate-vocabulary <input.json> <output.swift>\n".utf8))
    exit(64)
}

do {
    let input = try Data(contentsOf: URL(fileURLWithPath: arguments[1]))
    guard let document = try JSONSerialization.jsonObject(with: input) as? [String: Any] else {
        throw GenerationError(description: "\(arguments[1]) is not a JSON object")
    }
    try render(document).write(to: URL(fileURLWithPath: arguments[2]), atomically: true, encoding: .utf8)
} catch {
    // A top-level throw traps with a crash report; a contract problem is the reader's to fix.
    let message = (error as? GenerationError)?.description ?? error.localizedDescription
    FileHandle.standardError.write(Data("generate-vocabulary: \(message)\n".utf8))
    exit(1)
}
