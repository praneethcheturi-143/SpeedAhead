import SwiftUI
import Combine
import CoreLocation
import MapboxNavigationCore
import AVFoundation

@MainActor
struct PredictiveNavigationView: View {

    @Environment(\.scenePhase) private var scenePhase

    @State private var provider: MapboxNavigationProvider?
    @State private var destination = ""
    @State private var resolvedAddress = ""
    @State private var destinationCoordinate: CLLocationCoordinate2D?

    @State private var location: CLLocation?
    @State private var speed: Double?
    @State private var currentLimit: Double?
    @State private var prediction: UpcomingSpeedLimit?
    @State private var upcomingLimits: [UpcomingSpeedLimit] = []
    @State private var searchSuggestions: [DestinationSuggestion] = []
    @State private var searchSessionToken = UUID().uuidString
    @State private var selectedSearchText: String?
    @State private var autocompleteError = ""
    @FocusState private var destinationSearchFocused: Bool
    @State private var showUpcomingLimits = true
    @State private var showArrivalAlert = false

    @State private var gpsActive = false
    @State private var navigating = false
    @State private var busy = false

    @State private var message = "Enable GPS to begin"

    @State private var locationSubscription: AnyCancellable?
    @State private var progressSubscription: AnyCancellable?
    @State private var arrivalSubscription: AnyCancellable?
    @State private var work: Task<Void, Never>?
    @State private var lastProgress: Date?
    @AppStorage("muteVoiceAlerts")
    private var muteVoiceAlerts = false

    @State private var speaker = AVSpeechSynthesizer()
    @State private var warningPlayed = false
    @State private var nextInstruction = "Waiting for directions"
    @State private var nextManeuverIcon = "info.circle"
    @State private var turnDistance: Double?
    @State private var remainingDistance: Double?
    @State private var remainingTime: Double?
    @State private var arrivalTime: Date?

    private let timer = Timer.publish(
        every: 1,
        on: .main,
        in: .common
    ).autoconnect()

    var body: some View {

        VStack(spacing: 8) {

                if navigating || destinationSearchFocused {

                    Text("SpeedAhead")
                        .font(.headline.bold())

                } else {

                    Text("SpeedAhead")
                        .font(.largeTitle.bold())

                    Text("Predictive Navigation")
                        .foregroundStyle(.secondary)
                }
            Text("Research only. Follow posted signs.")
                .font(.caption)
                .foregroundStyle(.orange)

            if !navigating {

                TextField(
                    "Search destination or address",
                    text: $destination
                )
                .textFieldStyle(.roundedBorder)
                .focused($destinationSearchFocused)
                .disabled(busy)
                .autocorrectionDisabled()
                .onChange(of: destination) { _, newValue in

                    if newValue == selectedSearchText {
                        return
                    }

                    selectedSearchText = nil
                    destinationCoordinate = nil
                    resolvedAddress = ""
                    searchSuggestions = []
                    autocompleteError = ""

                    if newValue.isEmpty {
                        searchSessionToken = UUID().uuidString
                    }
                }
                .task(id: destination) {
                    await loadDestinationSuggestions()
                }

                if !searchSuggestions.isEmpty,
                   !busy,
                   destinationCoordinate == nil {

                    VStack(spacing: 0) {

                        ForEach(searchSuggestions) { suggestion in

                            Button {
                                Task {
                                    await selectDestinationSuggestion(suggestion)
                                }
                            } label: {

                                HStack(spacing: 12) {

                                    Image(systemName: "mappin.circle.fill")
                                        .foregroundStyle(.blue)
                                        .font(.title2)

                                    VStack(alignment: .leading, spacing: 3) {

                                        Text(suggestion.name)
                                            .font(.subheadline.bold())
                                            .foregroundStyle(.primary)

                                        Text(suggestion.subtitle)
                                            .font(.caption)
                                            .foregroundStyle(.secondary)
                                    }

                                    Spacer()

                                    Image(systemName: "chevron.right")
                                        .foregroundStyle(.secondary)
                                }
                                .padding(10)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)

                            Divider()
                        }
                    }
                    .background(Color.gray.opacity(0.08))
                    .clipShape(RoundedRectangle(cornerRadius: 12))
                }

                if !autocompleteError.isEmpty {
                    Text(autocompleteError)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                Text("Search queries are sent to Mapbox as you type.")
                    .font(.caption2)
                    .foregroundStyle(.secondary)

                HStack {

                    Button("Enable GPS") {
                        enableGPS()
                    }
                    .buttonStyle(.bordered)
                    .disabled(gpsActive)

                    Button("Search") {
                        findAddress()
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(
                        !gpsActive ||
                        busy ||
                        destination.trimmingCharacters(
                            in: .whitespacesAndNewlines
                        ).isEmpty
                    )
                }

                if destinationCoordinate != nil {

                    Text(resolvedAddress)
                        .font(.caption)

                    Button("Start Navigation") {
                        startNavigation()
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(busy || location == nil)
                }
            }

            HStack(spacing: 8) {

                speedCard(
                    title: "LIVE SPEED",
                    value: speed
                )

                speedCard(
                    title: "ROAD LIMIT",
                    value: currentLimit
                )

                if navigating {
                    speedCard(
                        title: prediction?.hasUnknownSegments == true
                            ? "MAPPED AHEAD"
                            : "NEXT LIMIT",
                        value: prediction?.nextLimitMPH
                    )
                }
            }

            if navigating {

                if let prediction {

                    Text(
                        prediction.distanceFeet >= 528
                        ? String(
                            format: "%.2f miles ahead",
                            prediction.distanceFeet / 5280
                        )
                        : "\(Int(prediction.distanceFeet.rounded())) feet ahead"
                    )
                    .font(.headline)
                    .foregroundStyle(.orange)

                    if prediction.hasUnknownSegments {
                        Text("Intervening speed limits unknown")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    if upcomingLimits.count > 1 {

                        VStack(alignment: .leading, spacing: 4) {

                            Button {
                                withAnimation(.easeInOut(duration: 0.2)) {
                                    showUpcomingLimits.toggle()
                                }
                            } label: {
                                HStack {
                                    Text("UPCOMING SPEED LIMITS")
                                        .font(.caption2.bold())

                                    Spacer()

                                    Image(
                                        systemName: showUpcomingLimits
                                            ? "chevron.up"
                                            : "chevron.down"
                                    )
                                    .font(.caption.bold())
                                }
                                .foregroundStyle(.secondary)
                                .frame(minHeight: 44)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel("Additional upcoming speed limits")
                            .accessibilityValue(
                                showUpcomingLimits ? "Expanded" : "Collapsed"
                            )
                            if showUpcomingLimits {
                                HStack(spacing: 8) {
                                }
                                ForEach(
                                    Array(upcomingLimits.indices.dropFirst()),
                                    id: \.self
                                ) { index in

                                    let item = upcomingLimits[index]

                                    VStack(spacing: 3) {

                                        HStack(spacing: 4) {

                                            Image(
                                                systemName: item.hasUnknownSegments
                                                ? "questionmark.circle"
                                                : item.nextLimitMPH < item.currentLimitMPH
                                                ? "arrow.down"
                                                : "arrow.up"
                                            )

                                            Text(
                                                "\(Int(item.nextLimitMPH.rounded())) MPH"
                                            )
                                            .font(.subheadline.bold())
                                        }

                                        Text(
                                            item.distanceFeet >= 528
                                            ? String(
                                                format: "%.2f mi",
                                                item.distanceFeet / 5280
                                            )
                                            : "\(Int(item.distanceFeet.rounded())) ft"
                                        )
                                        .font(.caption)

                                        if item.hasUnknownSegments {
                                            Text("Mapped · Data gaps")
                                                .font(.caption2)
                                                .foregroundStyle(.secondary)
                                        }
                                    }
                                    .foregroundStyle(
                                        item.hasUnknownSegments
                                        ? Color.primary
                                        : item.nextLimitMPH < item.currentLimitMPH
                                        ? Color.orange
                                        : Color.primary
                                    )
                                    .frame(maxWidth: .infinity)
                                    .padding(.vertical, 5)
                                    .background(Color.gray.opacity(0.10))
                                    .clipShape(
                                        RoundedRectangle(cornerRadius: 10)
                                    )
                                }
                            }
                        }
                    }
                } else {
                    Text("Upcoming limit unavailable")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            if navigating {

                VStack(spacing: 3) {

                    

                    HStack(spacing: 12) {

                        Image(systemName: maneuverSymbol(nextInstruction))
                            .font(.system(size: 26, weight: .bold))

                        Text(nextInstruction)
                            .font(.headline)
                    }

                    if let turnDistance {
                        Text(
                            turnDistance >= 160.9344
                            ? String(
                                format: "%.2f miles",
                                turnDistance / 1609.344
                            )
                            : String(
                                format: "%.0f feet",
                                turnDistance * 3.28084
                            )
                        )
                    }
                }
                .frame(maxWidth: .infinity)
                .padding(10)
                .foregroundStyle(.white)
                .background(Color.blue)
                .clipShape(
                    RoundedRectangle(cornerRadius: 14)
                )

                
            }
            if navigating {
                
            }
            Text(message)
                .font(.caption)
                .foregroundStyle(.secondary)

            if gpsActive, let provider {

                FreeDriveMap(provider: provider)
                    .frame(maxHeight: .infinity)
                    .clipShape(
                        RoundedRectangle(cornerRadius: 16)
                    )
                    .layoutPriority(1)
                if navigating {

                    HStack {

                        VStack {
                            Text("ETA")
                                .font(.caption)

                            if let arrivalTime {
                                Text(arrivalTime, style: .time)
                                    .bold()
                            } else {
                                Text("—")
                            }
                        }
                        .frame(maxWidth: .infinity)

                        VStack {
                            Text("TIME LEFT")
                                .font(.caption)

                            if let remainingTime {
                                Text(
                                    "\(Int(ceil(remainingTime / 60))) min"
                                )
                                .bold()
                            } else {
                                Text("—")
                            }
                        }
                        .frame(maxWidth: .infinity)

                        VStack {
                            Text("DISTANCE")
                                .font(.caption)

                            if let remainingDistance {
                                Text(
                                    String(
                                        format: "%.1f mi",
                                        remainingDistance / 1609.344
                                    )
                                )
                                .bold()
                            } else {
                                Text("—")
                            }
                        }
                        .frame(maxWidth: .infinity)

                    }
                    .padding(.vertical, 6)
                    .background(Color.gray.opacity(0.12))
                    .clipShape(
                        RoundedRectangle(cornerRadius: 12)
                    )
                }

                HStack(spacing: 12) {

                    if navigating {
                        Toggle(isOn: $muteVoiceAlerts) {
                            Label(
                                "Mute",
                                systemImage: muteVoiceAlerts
                                    ? "speaker.slash.fill"
                                    : "speaker.wave.2.fill"
                            )
                        }
                        .font(.subheadline)
                        .onChange(of: muteVoiceAlerts) { _, muted in
                            if muted {
                                speaker.stopSpeaking(at: .immediate)
                                warningPlayed = false
                            }
                        }
                    }

                    Spacer()

                    if navigating,
                       let remainingDistance,
                       remainingDistance >= 0,
                       remainingDistance <= 15 {

                        Button("Confirm Arrival") {

                            stopSession()

                            destination = ""

                            message = "You have arrived at your destination!"

                            showArrivalAlert = true
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(.green)

                    } else {

                        Button("Stop Session", role: .destructive) {
                            stopSession()
                        }
                        .buttonStyle(.bordered)
                    }
                }

            } else {
                Spacer()
            }

            Text("Location and destination data are sent to Mapbox. Usage charges may apply.")
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
        .padding()
        .alert(
            "You Have Arrived!",
            isPresented: $showArrivalAlert
        ) {
            Button("Done", role: .cancel) {
                showArrivalAlert = false
            }
        } message: {
            Text("You have reached your destination. Navigation has ended.")
        }
        .onDisappear {
            stopSession()
        }
        .onChange(of: scenePhase) { _, phase in

            if phase == .background {
                stopSession()
            }
        }
        .onReceive(timer) { _ in

            if let location,
               abs(location.timestamp.timeIntervalSinceNow) > 5 {

                print(
                    "SPEEDAHEAD GPS expired:",
                    Date().timeIntervalSince(location.timestamp),
                    "seconds"
                )

                self.location = nil
                speed = nil
                currentLimit = nil
                prediction = nil
                upcomingLimits = []

                checkSpeedWarning()
            }

            if let lastProgress,
               Date().timeIntervalSince(lastProgress) > 5 {

                prediction = nil
                upcomingLimits = []

                checkSpeedWarning()
            }
        }
    }
    private func checkSpeedWarning() {

        guard navigating,
              !muteVoiceAlerts,
              let speed,
              let currentLimit,
              let location,
              abs(location.timestamp.timeIntervalSinceNow) < 5,
              speed.isFinite,
              currentLimit.isFinite,
              speed >= 0,
              currentLimit > 0 else {

            speaker.stopSpeaking(at: .immediate)
            warningPlayed = false
            return
        }

        let overspeed = speed - currentLimit

        if overspeed > 10 {

            guard !warningPlayed,
                  !speaker.isSpeaking else {
                return
            }

            warningPlayed = true

            let message = AVSpeechUtterance(
                string: "Please slow down. You are exceeding the mapped speed limit."
            )

            message.voice = AVSpeechSynthesisVoice(
                language: "en-US"
            )

            message.rate = AVSpeechUtteranceDefaultSpeechRate
            message.volume = 1.0

            speaker.speak(message)

        } else {

            if speaker.isSpeaking {
                speaker.stopSpeaking(at: .immediate)
            }

            if overspeed <= 8 {
                warningPlayed = false
            }
        }
    }
    private func enableGPS() {

        guard !gpsActive else { return }

        let provider =
            PredictiveRouteEngine.sharedProvider

        self.provider = provider

        gpsActive = true
        message = "Waiting for GPS"

        locationSubscription = provider
            .navigation()
            .locationMatching
            .receive(on: DispatchQueue.main)
            .sink { state in

                guard gpsActive else { return }

                let fix = state.location

                guard abs(fix.timestamp.timeIntervalSinceNow) < 5,
                      fix.horizontalAccuracy >= 0,
                      fix.horizontalAccuracy <= 35 else {

                    location = nil
                    speed = nil
                    currentLimit = nil
                    prediction = nil
                    return
                }

                location = fix

                let fixAge = abs(fix.timestamp.timeIntervalSinceNow)

                if fix.speed.isFinite,
                   fix.speed >= 0,
                   fixAge < 5 {

                    speed = fix.speed * 2.236936

                } else {

                    speed = nil
                }

                #if DEBUG
                print(
                    "SPEEDAHEAD GPS:",
                    "Raw speed:", fix.speed,
                    "Age:", fixAge,
                    "MPH:", speed as Any
                )
                #endif

                if let limit = state.speedLimit.value {

                    let mph = limit
                        .converted(to: .milesPerHour)
                        .value

                    currentLimit = mph > 0 ? mph : nil

                } else {
                    currentLimit = nil
                }

                if let prediction,
                   currentLimit == nil ||
                   abs((currentLimit ?? 0) -
                       prediction.currentLimitMPH) >= 0.5 {

                    self.prediction = nil
                }

                if !navigating && !busy {
                    message = "GPS ready"
                }
            }

        progressSubscription = provider
            .navigation()
            .routeProgress
            .receive(on: DispatchQueue.main)
            .sink { state in

                guard navigating,
                      location != nil,
                      let progress = state?.routeProgress,
                      progress.distanceRemaining > 1,
                      let routes = provider
                        .tripSession()
                        .currentNavigationRoutes else {

                    prediction = nil
                    return
                }

                lastProgress = Date()
                remainingDistance = progress.distanceRemaining
                remainingTime = progress.durationRemaining

                arrivalTime = Date().addingTimeInterval(
                    progress.durationRemaining
                )

                let stepProgress = progress
                    .currentLegProgress
                    .currentStepProgress

                turnDistance = stepProgress.distanceRemaining

                if let instruction = stepProgress
                    .currentVisualInstruction?
                    .primaryInstruction {

                    let road = instruction.text ?? ""
                    let direction = instruction.maneuverDirection?.rawValue
                    let type = instruction.maneuverType?.rawValue

                    nextManeuverIcon = "info.circle"
                    nextInstruction = road.isEmpty
                        ? "Follow route"
                        : road

                    if type == "arrive" {

                        nextManeuverIcon = "flag.checkered"
                        nextInstruction = "Approaching destination"

                    } else if type == "turn" || type == "continue" {

                        switch direction {

                        case "left":
                            nextManeuverIcon = "arrow.turn.up.left"
                            nextInstruction = "Turn left · " + road

                        case "right":
                            nextManeuverIcon = "arrow.turn.up.right"
                            nextInstruction = "Turn right · " + road

                        case "slight left":
                            nextManeuverIcon = "arrow.up.left"
                            nextInstruction = "Bear left · " + road

                        case "slight right":
                            nextManeuverIcon = "arrow.up.right"
                            nextInstruction = "Bear right · " + road

                        case "straight":
                            nextManeuverIcon = "arrow.up"
                            nextInstruction = "Continue straight · " + road

                        default:
                            break
                        }
                    }

                } else {

                    nextManeuverIcon = "info.circle"
                    nextInstruction = "Waiting for directions"
                }

                let changes = PredictiveRouteEngine.upcomingPredictions(
                    routes: routes,
                    traveledMeters: progress.distanceTraveled
                )

                upcomingLimits = changes

                let next = changes.first

                if let next,
                   let currentLimit,
                   abs(next.currentLimitMPH - currentLimit) < 0.5 {

                    prediction = next

                } else {
                    prediction = nil
                }
            }

        provider.tripSession().startFreeDrive()
    }

    private func findAddress() {

        guard !busy else { return }

        busy = true
        message = "Searching destination..."
        destinationCoordinate = nil
        resolvedAddress = ""

        work = Task {

            defer { busy = false }

            do {

                let result = try await geocode(destination)

                try Task.checkCancellation()

                destinationCoordinate = result.coordinate
                resolvedAddress = result.address
                message = "Confirm the destination"

            } catch {

                if !Task.isCancelled {
                    message = "Address not found or search failed"
                }
            }
        }
    }

    private func startNavigation() {

        guard let provider,
              let origin = location,
              abs(origin.timestamp.timeIntervalSinceNow) < 5,
              let destinationCoordinate,
              !busy else { return }

        busy = true
        message = "Calculating route..."

        work = Task {

            defer { busy = false }

            do {

                let routes = try await PredictiveRouteEngine
                    .calculateRoute(
                        provider: provider,
                        origin: origin.coordinate,
                        destination: destinationCoordinate
                    )

                try Task.checkCancellation()

                let segments = RouteSpeedLimitProvider.segments(
                    from: routes.mainRoute.route
                )

                let known = segments.filter {
                    $0.speedLimitMPH != nil
                }.count

                let unknown = segments.count - known

                print("SPEEDAHEAD Total segments:", segments.count)
                print("SPEEDAHEAD Known limits:", known)
                print("SPEEDAHEAD Unknown limits:", unknown)

                for segment in segments.prefix(20) {
                    print(
                        "SPEEDAHEAD Distance:",
                        segment.distanceMeters,
                        "Limit:",
                        segment.speedLimitMPH ?? -1
                    )
                }

                prediction = nil
                var distanceAhead = 0.0
                var foundUnknown = false
                var foundChange = false

                let diagnosticSegments =
                    RouteSpeedLimitProvider.segments(
                        from: routes.mainRoute.route
                    )

                for segment in diagnosticSegments {

                    if let limit = segment.speedLimitMPH {

                        if abs(limit - 30.0) >= 0.5 && !foundChange {

                            print("SPEEDAHEAD First different limit: \(limit) MPH")

                            print("SPEEDAHEAD Change distance: \(distanceAhead * 3.28084) feet")

                            foundChange = true
                        }

                    } else if !foundUnknown {

                        print("SPEEDAHEAD First unknown segment: \(distanceAhead * 3.28084) feet")

                        foundUnknown = true
                    }

                    distanceAhead += segment.distanceMeters
                }

                print(
                    "SPEEDAHEAD Initial prediction: \(String(describing: PredictiveRouteEngine.prediction(routes: routes, traveledMeters: 0)))"
                )
                navigating = true
                arrivalSubscription?.cancel()

                arrivalSubscription = provider
                    .navigation()
                    .waypointsArrival
                    .receive(on: DispatchQueue.main)
                    .sink { _ in

                        guard navigating else {
                            return
                        }

                        stopSession()

                        destination = ""

                        message = "You have arrived at your destination!"

                        showArrivalAlert = true

                        print("SPEEDAHEAD Destination reached")
                    }

                PredictiveRouteEngine.startNavigation(
                    provider: provider,
                    routes: routes
                )

                message = "Navigation session active"

            } catch {

                if !Task.isCancelled {
                    message = "Unable to calculate route"
                }
            }
        }
    }
    private func stopSession() {
        arrivalSubscription?.cancel()
        arrivalSubscription = nil
        speaker.stopSpeaking(at: .immediate)
        warningPlayed = false
        nextInstruction = "Waiting for directions"
        turnDistance = nil
        remainingDistance = nil
        remainingTime = nil
        arrivalTime = nil

        work?.cancel()
        work = nil

        navigating = false

        locationSubscription?.cancel()
        progressSubscription?.cancel()

        locationSubscription = nil
        progressSubscription = nil

        if gpsActive {
            provider?.tripSession().setToIdle()
        }

        gpsActive = false
        busy = false

        location = nil
        speed = nil
        currentLimit = nil
        prediction = nil
        upcomingLimits = []
        lastProgress = nil

        destinationCoordinate = nil
        resolvedAddress = ""

        provider = nil
        message = "Session stopped"
    }

    private func speedCard(
        title: String,
        value: Double?
    ) -> some View {

        VStack(spacing: 8) {

            Text(title)
                .font(.caption.bold())

            Text(
                value.map {
                    String(format: "%.0f", $0)
                } ?? "—"
            )
            .font(.system(
                size: 28,
                weight: .bold,
                design: .rounded
            ))

            Text("MPH")
                .font(.caption.bold())
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 5)
        .background(Color.gray.opacity(0.12))
        .clipShape(
            RoundedRectangle(cornerRadius: 16)
        )
        .overlay {
            if title == "LIVE SPEED" {
                RoundedRectangle(cornerRadius: 16)
                    .strokeBorder(
                        speedWarningColor(
                            speed: value,
                            limit: currentLimit
                        ),
                        lineWidth: 3
                    )
            }
        }
    }

    private func geocode(
        _ address: String
    ) async throws -> (
        coordinate: CLLocationCoordinate2D,
        address: String
    ) {

        guard let token = Bundle.main.object(
            forInfoDictionaryKey: "MBXAccessToken"
        ) as? String else {
            throw URLError(.userAuthenticationRequired)
        }

        var components = URLComponents(
            string: "https://api.mapbox.com/search/searchbox/v1/forward"
        )!

        var items = [
            URLQueryItem(name: "q", value: address),
            URLQueryItem(name: "access_token", value: token),
            URLQueryItem(name: "limit", value: "1"),
            URLQueryItem(name: "country", value: "US"),
            URLQueryItem(name: "language", value: "en"),
            URLQueryItem(
                name: "types",
                value: "poi,address,place"
            )
        ]

        if let location {
            let coordinate = location.coordinate

            items.append(
                URLQueryItem(
                    name: "proximity",
                    value: "\(coordinate.longitude),\(coordinate.latitude)"
                )
            )
        }

        components.queryItems = items

        guard let url = components.url else {
            throw URLError(.badURL)
        }

        let (data, response) = try await URLSession.shared
            .data(from: url)

        guard let http = response as? HTTPURLResponse,
              http.statusCode == 200 else {
            throw URLError(.badServerResponse)
        }

        let result = try JSONDecoder().decode(
            GeocodingResponse.self,
            from: data
        )

        guard let feature = result.features.first,
              feature.geometry.coordinates.count >= 2 else {
            throw URLError(.cannotFindHost)
        }

        let coordinate = CLLocationCoordinate2D(
            latitude: feature.geometry.coordinates[1],
            longitude: feature.geometry.coordinates[0]
        )

        guard CLLocationCoordinate2DIsValid(coordinate) else {
            throw URLError(.cannotDecodeContentData)
        }

        let name = feature.properties.name ?? address

        let details = feature.properties.full_address
            ?? feature.properties.place_formatted

        let displayAddress = [name, details]
            .compactMap { $0 }
            .joined(separator: ", ")

        return (coordinate, displayAddress)
    }
    }

private struct GeocodingResponse: Decodable {

    let features: [Feature]

    struct Feature: Decodable {

        let geometry: Geometry
        let properties: Properties
    }

    struct Geometry: Decodable {

        let coordinates: [Double]
    }

    struct Properties: Decodable {
        let name: String?
        let full_address: String?
        let place_formatted: String?
    }
}
extension PredictiveNavigationView {

    private func maneuverSymbol(
        _ instruction: String
    ) -> String {

        let text = instruction.lowercased()

        if text.contains("destination") ||
            text.contains("arrived") {
            return "flag.checkered"
        }

        if text.contains("u-turn") {
            return "arrow.uturn.left"
        }

        if text.contains("roundabout") {
            return "arrow.clockwise"
        }

        if text.hasPrefix("bear right") ||
            text.hasPrefix("keep right") ||
            text.hasPrefix("slight right") {
            return "arrow.up.right"
        }

        if text.hasPrefix("bear left") ||
            text.hasPrefix("keep left") ||
            text.hasPrefix("slight left") {
            return "arrow.up.left"
        }

        if text.hasPrefix("turn right") {
            return "arrow.turn.up.right"
        }

        if text.hasPrefix("turn left") {
            return "arrow.turn.up.left"
        }

        if text.hasPrefix("continue") ||
            text.hasPrefix("go straight") {
            return "arrow.up"
        }

        return "info.circle"
    }
}
extension PredictiveNavigationView {

    private func speedWarningColor(
        speed: Double?,
        limit: Double?
    ) -> Color {

        guard let speed = speed,
              let limit = limit,
              speed.isFinite,
              limit.isFinite,
              speed >= 0,
              limit > 0 else {
            return Color.clear
        }

        if speed > limit + 10 {
            return Color.red
        }

        if speed > limit {
            return Color.orange
        }

        return Color.clear
    }
}
private struct DestinationSuggestion: Decodable, Identifiable {

    let mapbox_id: String
    let name: String
    let full_address: String?
    let place_formatted: String?
    let address: String?

    var id: String {
        mapbox_id
    }

    var subtitle: String {
        full_address ?? place_formatted ?? address ?? ""
    }
}

private struct DestinationSuggestionResponse: Decodable {
    let suggestions: [DestinationSuggestion]
}

private struct DestinationRetrieveResponse: Decodable {

    struct Feature: Decodable {

        struct Geometry: Decodable {
            let coordinates: [Double]
        }

        let geometry: Geometry
    }

    let features: [Feature]
}

extension PredictiveNavigationView {

    @MainActor
    private func loadDestinationSuggestions() async {

        let query = destination
            .trimmingCharacters(in: .whitespacesAndNewlines)

        guard !navigating,
              !busy,
              destinationCoordinate == nil,
              query.count >= 3 else {

            searchSuggestions = []
            return
        }

        let session = searchSessionToken

        do {

            try await Task.sleep(
                nanoseconds: 400_000_000
            )

            try Task.checkCancellation()

            guard let token = Bundle.main.object(
                forInfoDictionaryKey: "MBXAccessToken"
            ) as? String else {

                autocompleteError = "Mapbox access token unavailable."
                return
            }

            var components = URLComponents(
                string: "https://api.mapbox.com/search/searchbox/v1/suggest"
            )

            components?.queryItems = [
                URLQueryItem(name: "q", value: query),
                URLQueryItem(name: "access_token", value: token),
                URLQueryItem(name: "session_token", value: session),
                URLQueryItem(name: "limit", value: "5"),
                URLQueryItem(name: "language", value: "en"),
                URLQueryItem(name: "country", value: "US"),
                URLQueryItem(name: "types", value: "poi,address,place"),
                URLQueryItem(name: "proximity", value: "ip")
            ]

            guard let url = components?.url else {
                return
            }

            let (data, response) =
                try await URLSession.shared.data(from: url)

            guard let http = response as? HTTPURLResponse,
                  http.statusCode == 200 else {
                throw URLError(.badServerResponse)
            }

            let result = try JSONDecoder().decode(
                DestinationSuggestionResponse.self,
                from: data
            )

            try Task.checkCancellation()

            guard destination.trimmingCharacters(
                in: .whitespacesAndNewlines
            ) == query,
                  searchSessionToken == session,
                  !navigating,
                  !busy,
                  destinationCoordinate == nil else {
                return
            }

            searchSuggestions = result.suggestions
            autocompleteError = ""

        } catch {

            if !Task.isCancelled,
               destination.trimmingCharacters(
                   in: .whitespacesAndNewlines
               ) == query,
               searchSessionToken == session,
               !busy,
               !navigating {

                searchSuggestions = []
                autocompleteError =
                    "Suggestions unavailable. Use Search."
            }
        }
    }

    @MainActor
    private func selectDestinationSuggestion(
        _ suggestion: DestinationSuggestion
    ) async {

        guard !busy, !navigating else {
            return
        }

        busy = true

        defer {
            busy = false
        }

        searchSuggestions = []
        autocompleteError = ""

        let session = searchSessionToken

        do {

            guard let token = Bundle.main.object(
                forInfoDictionaryKey: "MBXAccessToken"
            ) as? String else {
                throw URLError(.userAuthenticationRequired)
            }

            guard let baseURL = URL(
                string: "https://api.mapbox.com/search/searchbox/v1/retrieve"
            ) else {
                throw URLError(.badURL)
            }

            var components = URLComponents(
                url: baseURL.appendingPathComponent(
                    suggestion.mapbox_id
                ),
                resolvingAgainstBaseURL: false
            )

            components?.queryItems = [
                URLQueryItem(
                    name: "access_token",
                    value: token
                ),
                URLQueryItem(
                    name: "session_token",
                    value: session
                )
            ]

            guard let url = components?.url else {
                throw URLError(.badURL)
            }

            let (data, response) =
                try await URLSession.shared.data(from: url)

            guard let http = response as? HTTPURLResponse,
                  http.statusCode == 200 else {
                throw URLError(.badServerResponse)
            }

            let result = try JSONDecoder().decode(
                DestinationRetrieveResponse.self,
                from: data
            )

            guard let coordinates =
                    result.features.first?.geometry.coordinates,
                  coordinates.count >= 2 else {
                throw URLError(.cannotParseResponse)
            }

            let coordinate = CLLocationCoordinate2D(
                latitude: coordinates[1],
                longitude: coordinates[0]
            )

            guard CLLocationCoordinate2DIsValid(coordinate) else {
                throw URLError(.cannotParseResponse)
            }

            guard !navigating,
                  searchSessionToken == session else {
                return
            }

            selectedSearchText = suggestion.name
            destinationCoordinate = coordinate

            resolvedAddress = suggestion.subtitle.isEmpty
                ? suggestion.name
                : suggestion.subtitle

            destination = suggestion.name
            destinationSearchFocused = false

            searchSessionToken = UUID().uuidString

        } catch {

            autocompleteError =
                "Unable to select destination. Use Search."
        }
    }
}
