import CrosstuneCommands
import CrosstuneDesign
import CrosstuneVocabulary
import MapKit
import SwiftUI

/// One pin of the recordings map: a place, or a group of places near each other.
struct MapPin: Identifiable, Equatable {
    /// The places it stands for, the one it is drawn at first.
    let members: [PinInput]
    /// The place's name. Nil for a group and for a place with none.
    let name: String?
    /// How many recordings its places hold.
    let count: Int
    /// Whether it is one place with only its area known.
    let isApproximate: Bool
    let lat: Double
    let lon: Double
    /// Where the pin is drawn from its coordinate.
    let offset: PinOffset

    /// The count that draws the largest circle, as any higher one does.
    private static let countAtFullSize = 100

    /// How large its circle is, from 0 for one recording to 1. It depends on the count alone, so
    /// neither a zoom nor a filter changes a place's pin.
    var size: Double {
        // By area, so small counts still differ.
        (sqrt(Double(min(count, Self.countAtFullSize))) - 1) / (sqrt(Double(Self.countAtFullSize)) - 1)
    }

    var id: String { members[0].key }
    var isGroup: Bool { members.count > 1 }
    var coordinate: CLLocationCoordinate2D { CLLocationCoordinate2D(latitude: lat, longitude: lon) }

    /// The place's name, or how many places a group holds.
    var title: String { isGroup ? StatsCopy.placesHeadline(members.count) : name ?? StatsCopy.unnamedPlace }
    var accessibilityLabel: String { "\(title), \(StatsCopy.countRecordings(count))" }

    func holds(_ place: PlaceOfRecordings?) -> Bool {
        members.contains { $0.key == place?.key }
    }

    /// The pins that show `places` at `level`, the one with the most recordings first.
    static func pins(_ places: [PlaceOfRecordings], level: Double) -> [MapPin] {
        let inputs = places.map {
            PinInput(key: $0.key, lat: $0.lat, lon: $0.lon, count: $0.recordingIDs.count)
        }
        let placeOf = Dictionary(zip(places, inputs).map { ($1.key, (place: $0, input: $1)) }) { first, _ in first }
        return groupPins(inputs, level: level)
            .map { group in
                let members = group.members.compactMap { placeOf[$0] }
                let only = members.count == 1 ? members[0].place : nil
                return MapPin(
                    members: members.map(\.input), name: only?.name, count: group.count,
                    isApproximate: only?.isApproximate ?? false, lat: group.lat, lon: group.lon,
                    offset: group.offset)
            }
            .sorted { $0.count > $1.count }
    }
}

/// A pin as a button with its number of recordings.
struct MapPinView: View {
    let pin: MapPin
    let isOpen: Bool
    let action: () -> Void

    /// The width of the button and the most a pin draws. Pins are this far apart, so no two cover
    /// each other.
    nonisolated static let width = CGFloat(pinJoinPt)

    var body: some View {
        let count = groupedThousands(pin.count)
        Button(action: action) {
            CountPin(
                count: count, size: pin.size, width: Self.width, isGroup: pin.isGroup,
                isApproximate: pin.isApproximate, isChosen: isOpen
            )
            .contentShape(.circle)
        }
        .buttonStyle(.labelOnly(hoverShape: .circle))
        // A pin has no room for the text of the accessibility sizes.
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
        .accessibilityLabel(pin.accessibilityLabel)
        // A map with no room for the name shows the count alone.
        .accessibilityInputLabels([pin.title, count])
        .accessibilityAddTraits(isOpen ? .isSelected : [])
        .accessibilitySortPriority(Double(pin.count))
    }
}
