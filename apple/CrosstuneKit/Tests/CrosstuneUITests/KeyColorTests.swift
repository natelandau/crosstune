import CrosstuneDesign
import SwiftUI
import Testing

@testable import CrosstuneUI

struct KeyPillColorsTests {
    @Test(arguments: [ColorScheme.light, .dark], [false, true])
    func everyPillsTextPassesContrast(scheme: ColorScheme, chosen: Bool) {
        for pitch in 0..<12 {
            let colors = KeyColor.pillColors(pitchClass: pitch, scheme: scheme, chosen: chosen)
            #expect(contrastRatio(colors.text, colors.background) >= 4.5, "pitch \(pitch)")
        }
    }
}

struct StatusStyleTests {
    @Test func showsAnUnrecognizedStatusAsWantToLearn() {
        #expect(StatusStyle.normalized("mastered") == "want_to_learn")
    }
}
