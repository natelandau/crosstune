import CrosstuneStore

/// One instrument's entry as a tunings map stores it.
public func storedTuning(_ tuning: String? = nil, capo: Int64? = nil) -> JSONValue {
    var entry: JSONObject = [:]
    if let tuning { entry["tuning"] = .string(tuning) }
    if let capo { entry["capo"] = .integer(capo) }
    return .object(entry)
}
