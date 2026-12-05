import CoreLocation
import CrosstuneCommands
import CrosstuneDesign
import MapKit
import SwiftUI

/// Where the period's recordings were made: a map fitted to a pin per place, each sized by its
/// recordings and showing their count. Selecting a pin shows its name and count under the map.
/// Shown only when a recording in the period has a place.
struct PlacesCard: View {
    let places: [PeriodStats.Place]
    let period: Period

    @State private var selectedKey: String?
    @Environment(\.spacing) private var spacing
    @Environment(\.statsDrawn) private var drawn
    @ScaledMetric(relativeTo: .body) private var mapHeight: CGFloat = 240

    var body: some View {
        let selected = places.first { $0.key == selectedKey }
        StatsCard(
            StatsCopy.placesHeader, systemImage: "mappin.and.ellipse", color: .places,
            headline: Text(StatsCopy.placesHeadline(places.count)), line: StatsCopy.placesLine
        ) {
            VStack(alignment: .leading, spacing: spacing(8)) {
                PlacesMap(places: places, drawn: drawn, selectedKey: $selectedKey)
                    .frame(height: mapHeight)
                    .clipShape(.rect(cornerRadius: PageStyle.surfaceRadius / 2))
                    .statsDrawsInWhenShown()
                Group {
                    if let selected {
                        Text(StatsCopy.placeDetail(name: selected.name, count: selected.count))
                            .contentMask()
                    } else {
                        // Holds the line's height so the card does not jump when a pin is chosen.
                        Text(verbatim: " ").accessibilityHidden(true)
                    }
                }
                .font(PageStyle.secondary)
                .monospacedDigit()
                .foregroundStyle(.textSecondary)
            }
        }
        // A new period starts with no pin selected.
        .onChange(of: period) { selectedKey = nil }
    }
}

/// The map itself: still, fitted to every pin, one pin per place. MapKit selects a pin when it is
/// tapped, clicked, or activated with VoiceOver.
private struct PlacesMap: View {
    let places: [PeriodStats.Place]
    /// Whether the card has drawn in; until then each pin waits at no size.
    let drawn: Bool
    @Binding var selectedKey: String?

    /// The pin diameters of the place with the fewest and the most recordings.
    @ScaledMetric(relativeTo: .caption) private var smallestPin: CGFloat = 26
    @ScaledMetric(relativeTo: .caption) private var largestPin: CGFloat = 44

    var body: some View {
        let most = places.map(\.count).max() ?? 1
        Map(initialPosition: .region(Self.fittedRegion(places)), interactionModes: [], selection: $selectedKey) {
            ForEach(places, id: \.key) { place in
                Annotation(
                    place.name ?? StatsCopy.unnamedPlace,
                    coordinate: CLLocationCoordinate2D(latitude: place.lat, longitude: place.lon), anchor: .center
                ) {
                    PlacePin(
                        place: place, size: pinSize(place.count, most: most), drawn: drawn,
                        isSelected: place.key == selectedKey)
                }
                .annotationTitles(.hidden)
                .tag(place.key)
            }
        }
        .contentMask()
        // The camera is set only when the map is made, so a new or moved pin makes a new map.
        .id(places.map { PinPosition(key: $0.key, lat: $0.lat, lon: $0.lon) })
    }

    /// A pin's diameter by area, so a place with four times the recordings looks four times as big.
    private func pinSize(_ count: Int, most: Int) -> CGFloat {
        smallestPin + (largestPin - smallestPin) * sqrt(Double(count) / Double(max(most, 1)))
    }

    /// The least ground the map spans, in degrees, so a single place shows its surroundings.
    nonisolated private static let minimumSpanDegrees = 0.02

    /// The region around every place, with room past the outer pins for their size.
    nonisolated static func fittedRegion(_ places: [PeriodStats.Place]) -> MKCoordinateRegion {
        let lats = places.map(\.lat)
        let lons = places.map(\.lon)
        guard let south = lats.min(), let north = lats.max(), let west = lons.min(), let east = lons.max() else {
            return MKCoordinateRegion(.world)
        }
        let center = CLLocationCoordinate2D(latitude: (south + north) / 2, longitude: (west + east) / 2)
        let span = MKCoordinateSpan(
            latitudeDelta: min(180, max(minimumSpanDegrees, (north - south) * 1.5)),
            longitudeDelta: min(360, max(minimumSpanDegrees, (east - west) * 1.5)))
        return MKCoordinateRegion(center: center, span: span)
    }
}

/// One place's pin: a circle in the places color, as wide as its share of recordings allows, with
/// the count inside. The selected pin carries a ring in the primary text color.
private struct PlacePin: View {
    let place: PeriodStats.Place
    let size: CGFloat
    let drawn: Bool
    let isSelected: Bool

    @Environment(\.colorScheme) private var scheme

    var body: some View {
        Text(groupedThousands(place.count))
            .font(.platform(.caption).weight(.semibold))
            .monospacedDigit()
            .minimumScaleFactor(0.6)
            .lineLimit(1)
            .foregroundStyle(Palette.surface)
            .frame(width: size, height: size)
            .background(Palette.stats(.places, scheme: scheme), in: .circle)
            .padding(2)
            .overlay {
                if isSelected {
                    Circle().strokeBorder(Palette.textPrimary, lineWidth: 2)
                }
            }
            // The map hosts each pin apart from the card, so the pin animates its own changes.
            .scaleEffect(drawn ? 1 : 0)
            .statsAnimation(reduced: nil, value: drawn)
            .statsAnimation(reduced: nil, value: size)
            .accessibilityElement(children: .ignore)
            // The annotation's own title is hidden, so the pin names its place.
            .accessibilityLabel(StatsCopy.placeDetail(name: place.name, count: place.count))
            .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

/// A pin's place and where it sits, which the map's fitted camera follows.
private struct PinPosition: Hashable {
    let key: String
    let lat: Double
    let lon: Double
}
