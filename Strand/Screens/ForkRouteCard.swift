#if os(iOS)
import SwiftUI
import StrandDesign
import StrandAnalytics
import StrandImport
import WhoopStore
import Foundation
import MapKit
import UIKit

// MARK: - Route card for the workout detail (fork-only, iOS)
//
// Replaces upstream's `routeCard` on iOS: the route coloured by heart-rate zone, start/finish markers, and
// Distance / Avg pace / Elevation gain. Loads itself (like `WorkoutGlucoseSection`) and draws nothing when the
// workout has no route. The only distance on the card is the row's own `distanceM`, the figure the stat strip
// above already shows; the track's own length is used only when the row has none. All of it stays on the device.

struct ForkRouteCard: View {
    let row: WorkoutRow

    @EnvironmentObject private var repo: Repository
    @StateObject private var profile = ProfileStore()
    @AppStorage(UnitPrefs.systemKey) private var unitSystemRaw = UnitSystem.metric.rawValue
    @AppStorage(UnitPrefs.distanceSystemKey) private var distanceSystemRaw = ""

    @State private var data: ForkRouteData?
    @State private var loaded = false
    @State private var showExport = false

    private var unitSystem: UnitSystem {
        UnitPrefs.resolveDistance(system: UnitSystem(rawValue: unitSystemRaw) ?? .metric, override: distanceSystemRaw)
    }

    var body: some View {
        // A real container, not a Group: an empty Group has no child to carry the `.task`, so nothing loaded.
        // It goes away once a load finds no route, so the screen keeps no double gap.
        if data != nil || !loaded {
            VStack(spacing: 0) {
                if let data { card(data) }
            }
            .task(id: row.startTs) {
                let zoneSet = profile.hrZoneSet
                data = await repo.forkRoute(for: row, zoneSet: zoneSet)
                loaded = true
            }
        }
    }

    // MARK: Card

    private func card(_ d: ForkRouteData) -> some View {
        VStack(alignment: .leading, spacing: NoopMetrics.gap) {
            VStack(alignment: .leading, spacing: 2) {
                Text(originLabel(d.origin)).strandOverline()
                Text("Route").font(StrandFont.title2).foregroundStyle(StrandPalette.textPrimary)
            }
            NoopCard(padding: 0, tint: StrandPalette.effortColor) {
                VStack(alignment: .leading, spacing: 0) {
                    ForkRouteMap(segments: d.segments)
                        .frame(height: 220)
                        .clipShape(RoundedRectangle(cornerRadius: NoopMetrics.cardRadius, style: .continuous))
                        .accessibilityLabel(accessibilityLabel)
                    HStack(spacing: 0) {
                        stat(String(localized: "Distance"), distanceLabel(d), tint: StrandPalette.metricCyan)
                        stat(String(localized: "Avg pace"),
                             d.paceSecPerKm.map { UnitFormatter.paceFromSecPerKm($0, system: unitSystem) } ?? "–",
                             tint: StrandPalette.effortBright)
                        if let gain = d.elevationGainM {
                            stat(String(localized: "Elevation gain", table: "Fork"), elevationLabel(gain),
                                 tint: StrandPalette.textSecondary)
                        }
                    }
                    .padding(NoopMetrics.cardPadding)
                }
            }
            Text(footnote(d.origin))
                .font(StrandFont.footnote)
                .foregroundStyle(StrandPalette.textTertiary)
                .fixedSize(horizontal: false, vertical: true)

            Button {
                showExport = true
            } label: {
                Label("Export route", systemImage: "square.and.arrow.up")
            }
            .buttonStyle(NoopButtonStyle(.secondary, fullWidth: true))
            .confirmationDialog("Export route", isPresented: $showExport, titleVisibility: .visible) {
                Button("GPX — Strava, Garmin, most apps") { export(.gpx, d) }
                Button("FIT — Garmin Connect") { export(.fit, d) }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("Save this route as a standard file you can import into Strava, Garmin Connect, and other apps.")
            }
        }
    }

    private func stat(_ title: String, _ value: String, tint: Color) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title.uppercased()).strandOverline()
            Text(value)
                .font(StrandFont.number(15))
                .foregroundStyle(tint)
                .lineLimit(1).minimumScaleFactor(0.7)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    // MARK: Labels

    /// The row's own distance, like the stat strip; the track's only when the row has none.
    private func distanceLabel(_ d: ForkRouteData) -> String {
        let m = (row.distanceM ?? 0) > 0 ? row.distanceM! : d.trackDistanceM
        guard m > 0 else { return "–" }
        return ForkText.localizedDecimal(UnitFormatter.distanceFromMeters(m, system: unitSystem))
    }

    private func elevationLabel(_ meters: Double) -> String {
        switch unitSystem {
        case .metric: return "\(Int(meters.rounded())) m"
        case .imperial: return "\(Int((meters * 3.28084).rounded())) ft"
        }
    }

    private var accessibilityLabel: String {
        let dist = data.map { distanceLabel($0) } ?? "–"
        return String(localized: "Map of your \(SportDisplayName.localized(row.sport)) route, \(dist).")
    }

    private func originLabel(_ o: ForkRouteAnalysis.Origin) -> String {
        switch o {
        case .watch: return String(localized: "Apple Watch", table: "Fork")
        case .imported: return String(localized: "Imported")
        case .phone: return String(localized: "Recorded on device")
        }
    }

    private func footnote(_ o: ForkRouteAnalysis.Origin) -> String {
        switch o {
        case .watch:
            return String(localized: "Your route from your Apple Watch, read from Apple Health. It stays on your device. It is never uploaded, never synced, never shared.", table: "Fork")
        case .imported:
            return String(localized: "This stays on your device. It is never uploaded, never synced, never shared.")
        case .phone:
            return String(localized: "Your GPS route for this session, recorded and stored on your device. Nothing leaves your phone.")
        }
    }

    // MARK: Export

    /// GPX/FIT of the route, built and written off the main actor. A legacy route has no stored points, so its
    /// (simplified, single-piece) polyline is exported instead.
    @MainActor private func export(_ format: RouteExporter.Format, _ d: ForkRouteData) {
        let points: [RoutePoint] = d.points.isEmpty
            ? d.segments.flatMap(\.points).map { RoutePoint(lat: $0.lat, lon: $0.lon) }
            : d.points.map { RoutePoint(lat: $0.lat, lon: $0.lon) }
        guard points.count >= 2 else { return }
        let name = "noop-route-\(row.startTs).\(format.ext)"
        let startTs = row.startTs, endTs = row.endTs, sport = row.sport
        let distanceM = row.distanceM, energyKcal = row.energyKcal, avgHr = row.avgHr, maxHr = row.maxHr
        Task.detached(priority: .userInitiated) {
            let data = RouteExporter.render(
                format, route: points, startTs: startTs, endTs: endTs, sport: sport,
                distanceM: distanceM, energyKcal: energyKcal, avgHr: avgHr, maxHr: maxHr)
            let url = NoopScratch.file(name)
            do { try data.write(to: url) } catch { return }
            await MainActor.run { FileExport.exportFile(at: url, suggestedName: name) }
        }
    }
}

// MARK: - Map

/// One overlay per zone piece, so each keeps its own colour. The zone rides on the polyline itself.
private final class ZonePolyline: MKPolyline {
    var zone: Int?
}

struct ForkRouteMap: UIViewRepresentable {
    let segments: [ForkRouteAnalysis.Segment]

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> MKMapView {
        let map = MKMapView()
        map.delegate = context.coordinator
        map.isRotateEnabled = false
        map.isPitchEnabled = false
        map.showsUserLocation = false
        return map
    }

    func updateUIView(_ map: MKMapView, context: Context) {
        // Redraw only when the route changed, not on every SwiftUI pass.
        var hasher = Hasher()
        for s in segments {
            hasher.combine(s.zone)
            hasher.combine(s.points.count)
            if let f = s.points.first { hasher.combine(f.lat); hasher.combine(f.lon) }
        }
        let signature = hasher.finalize()
        guard signature != context.coordinator.signature else { return }
        context.coordinator.signature = signature

        map.removeOverlays(map.overlays)
        map.removeAnnotations(map.annotations)
        var rect = MKMapRect.null
        for s in segments where s.points.count >= 2 {
            let coords = s.points.map { CLLocationCoordinate2D(latitude: $0.lat, longitude: $0.lon) }
            let line = ZonePolyline(coordinates: coords, count: coords.count)
            line.zone = s.zone
            map.addOverlay(line)
            rect = rect.union(line.boundingMapRect)
        }
        guard let first = segments.first?.points.first, let last = segments.last?.points.last else { return }
        // The northern point is labelled above, the other below, so the two can never cover each other.
        // The map is neither rotated nor pitched, so north stays up.
        let startAbove = first.lat >= last.lat
        let start = RouteEnd(isStart: true, labelAbove: startAbove)
        start.coordinate = CLLocationCoordinate2D(latitude: first.lat, longitude: first.lon)
        start.title = String(localized: "Route start", table: "Fork")
        let end = RouteEnd(isStart: false, labelAbove: !startAbove)
        end.coordinate = CLLocationCoordinate2D(latitude: last.lat, longitude: last.lon)
        end.title = String(localized: "Finish")
        map.addAnnotations([start, end])
        if !rect.isNull {
            // Room for the end labels, not only the line.
            map.setVisibleMapRect(rect, edgePadding: UIEdgeInsets(top: 48, left: 48, bottom: 48, right: 48),
                                  animated: false)
        }
    }

    final class Coordinator: NSObject, MKMapViewDelegate {
        var signature: Int?

        func mapView(_ mapView: MKMapView, rendererFor overlay: MKOverlay) -> MKOverlayRenderer {
            guard let line = overlay as? ZonePolyline else { return MKOverlayRenderer(overlay: overlay) }
            let r = MKPolylineRenderer(polyline: line)
            // Zone colours are the app's own; a piece with no HR keeps the card's Effort colour.
            r.strokeColor = UIColor(line.zone.map { StrandPalette.hrZoneColor($0) } ?? StrandPalette.effortColor)
            r.lineWidth = 4
            r.lineJoin = .round
            r.lineCap = .round
            return r
        }

        /// Our own view, because MapKit hides the default marker's title when two of them collide.
        func mapView(_ mapView: MKMapView, viewFor annotation: MKAnnotation) -> MKAnnotationView? {
            guard let end = annotation as? RouteEnd else { return nil }
            let content = UIHostingConfiguration { RouteEndMarker(end: end) }.margins(.all, 0).makeContentView()
            let size = content.systemLayoutSizeFitting(UIView.layoutFittingCompressedSize)
            content.frame = CGRect(origin: .zero, size: size)
            let view = MKAnnotationView(annotation: end, reuseIdentifier: nil)
            view.frame = content.frame
            view.addSubview(content)
            // The dot, not the middle of the view, sits on the coordinate.
            let shift = (size.height - RouteEndMarker.dot) / 2
            view.centerOffset = CGPoint(x: 0, y: end.labelAbove ? -shift : shift)
            view.displayPriority = .required
            view.isAccessibilityElement = true
            view.accessibilityLabel = end.title
            return view
        }
    }
}

/// The first or last point of the route.
private final class RouteEnd: MKPointAnnotation {
    let isStart: Bool
    let labelAbove: Bool

    init(isStart: Bool, labelAbove: Bool) {
        self.isStart = isStart
        self.labelAbove = labelAbove
        super.init()
    }
}

/// A dot on the point and its name in a capsule, above or below it.
private struct RouteEndMarker: View {
    static let dot: CGFloat = 14
    let end: RouteEnd

    var body: some View {
        VStack(spacing: NoopMetrics.space1) {
            if end.labelAbove { label }
            Circle()
                .fill(end.isStart ? StrandPalette.statusPositive : StrandPalette.statusCritical)
                .overlay(Circle().strokeBorder(StrandPalette.surfaceRaised, lineWidth: 2))
                .frame(width: Self.dot, height: Self.dot)
            if !end.labelAbove { label }
        }
        .fixedSize()
    }

    private var label: some View {
        Text(verbatim: end.title ?? "")
            .font(StrandFont.caption)
            .foregroundStyle(StrandPalette.textPrimary)
            .padding(.horizontal, NoopMetrics.space2)
            .padding(.vertical, NoopMetrics.space1)
            .background(StrandPalette.surfaceRaised, in: Capsule())
    }
}
#endif
