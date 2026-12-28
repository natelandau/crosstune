/// Where the shell presents a sheet from. A window already showing a sheet cannot present another,
/// so over a compact window's Settings sheet only that sheet's content can.
enum ShellSheetHost {
    case window
    case settingsSheet

    /// Whether this host is the one that presents.
    func presents(settingsSheetShown: Bool) -> Bool {
        self == (settingsSheetShown ? .settingsSheet : .window)
    }
}
