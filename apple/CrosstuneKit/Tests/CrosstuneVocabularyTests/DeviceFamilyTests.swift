import CrosstuneVocabulary
import Testing

struct DeviceFamilyTests {
    @Test(arguments: [
        ("iPhone17,1", false, DeviceFamily.phone),
        ("iPad16,3", false, .pad),
        // A simulator names the model it stands in for.
        ("iPad13,4", false, .pad),
        ("iPhone16,2", false, .phone),
        // The iOS app on a Mac is a Mac whatever the identifier says.
        ("Mac14,2", true, .mac),
        ("iPad16,3", true, .mac),
        ("arm64", false, .phone),
    ])
    func decidesTheFamilyFromTheIdentifier(identifier: String, onMac: Bool, expected: DeviceFamily) {
        #expect(DeviceFamily.family(modelIdentifier: identifier, isiOSAppOnMac: onMac) == expected)
    }
}
