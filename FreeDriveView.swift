import AVFoundation
import SwiftUI
import Combine
import CoreLocation
import MapboxNavigationCore
import MapboxNavigationUIKit

struct FreeDriveView: View {
    @AppStorage("muteVoiceAlerts")
    private var muteVoiceAlerts = false

    @State private var speaker = AVSpeechSynthesizer()
    @State private var warningPlayed = false

    @Environment(\.scenePhase) private var scenePhase

    @State private var provider: MapboxNavigationProvider?
    @State private var subscription: AnyCancellable?

    @State private var active = false
    @State private var speed: Double?
    @State private var speedLimit: Double?
    @State private var lastUpdate: Date?

    private let timer = Timer.publish(
        every: 1,
        on: .main,
        in: .common
    ).autoconnect()

    var body: some View {
        VStack(spacing: 16) {

            Text("SpeedAhead")
                .font(.largeTitle.bold())

            Text("Free Drive · No destination required")
                .foregroundStyle(.secondary)

            Text("Research only. Use while parked or as a passenger. Follow posted signs.")
                .font(.footnote)
                .padding(12)
                .background(Color.orange.opacity(0.15))
                .clipShape(RoundedRectangle(cornerRadius: 12))

            HStack(spacing: 12) {

                speedCard(
                    title: "LIVE SPEED",
                    value: speed,
                    dark: true
                )

                speedCard(
                    title: "ROAD LIMIT",
                    value: speedLimit,
                    dark: false
                )
            }

            Text(active
                 ? "Free Drive session active"
                 : "Free Drive stopped")
                .foregroundStyle(active ? Color.green : Color.secondary)

            HStack {

                Button("Start Free Drive") {
                    startFreeDrive()
                }
                .buttonStyle(.borderedProminent)
                .disabled(active)

                Button("Stop") {
                    stopFreeDrive()
                }
                .buttonStyle(.bordered)
                .disabled(!active)
            }
            Toggle(isOn: $muteVoiceAlerts) {
                Label(
                    "Mute Voice Alerts",
                    systemImage: muteVoiceAlerts
                        ? "speaker.slash.fill"
                        : "speaker.wave.2.fill"
                )
            }
            .onChange(of: muteVoiceAlerts) { _, muted in
                if muted {
                    speaker.stopSpeaking(at: .immediate)
                    warningPlayed = false
                }
            }

            if active, let provider {
                FreeDriveMap(provider: provider)
                    .clipShape(
                        RoundedRectangle(cornerRadius: 16)
                    )
            } else {
                Spacer()
            }

            Text("Starting Free Drive shares location data with Mapbox. Usage charges may apply. Speed limits may be unavailable or inaccurate.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .padding()
        .onDisappear {
            stopFreeDrive()
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .background {
                stopFreeDrive()
            }
        }
        .onReceive(timer) { _ in
            if let lastUpdate,
               Date().timeIntervalSince(lastUpdate) > 5 {
                speed = nil
                speedLimit = nil
            }

            checkSpeedWarning()
        }
    }
    private func checkSpeedWarning() {
        guard active,
              !muteVoiceAlerts,
              let speed,
              let speedLimit,
              let lastUpdate,
              Date().timeIntervalSince(lastUpdate) <= 5,
              speed.isFinite,
              speedLimit.isFinite,
              speedLimit > 0 else {
            speaker.stopSpeaking(at: .immediate)
            warningPlayed = false
            return
        }

        if speed - speedLimit > 10 {
            if !warningPlayed {
                warningPlayed = true

                let message = AVSpeechUtterance(
                    string: "Please slow down. You are exceeding the mapped speed limit."
                )

                message.voice = AVSpeechSynthesisVoice(
                    language: "en-US"
                )

                speaker.speak(message)
            }
        } else {
            speaker.stopSpeaking(at: .immediate)
            warningPlayed = false
        }
    }

    private func startFreeDrive() {

        guard !active else { return }

        if provider == nil {
            provider = PredictiveRouteEngine.sharedProvider
        }

        guard let provider else { return }

        active = true
        speed = nil
        speedLimit = nil
        lastUpdate = nil

        subscription = provider.navigation()
            .locationMatching
            .receive(on: DispatchQueue.main)
            .sink { state in

                guard active else { return }

                let location = state.location

                guard abs(
                    location.timestamp.timeIntervalSinceNow
                ) < 5,
                location.horizontalAccuracy >= 0,
                location.horizontalAccuracy <= 35 else {
                    speed = nil
                    speedLimit = nil
                    return
                }

                lastUpdate = Date()

                speed = location.speed >= 0
                    ? location.speed * 2.236936
                    : nil

                if let limit = state.speedLimit.value {
                    let mph = limit.converted(
                        to: .milesPerHour
                    ).value

                    speedLimit = mph > 0 ? mph : nil
                } else {
                    speedLimit = nil
                }
            }

        provider.tripSession().startFreeDrive()
    }

    private func stopFreeDrive() {

        guard active else { return }

        active = false

        subscription?.cancel()
        subscription = nil

        provider?.tripSession().setToIdle()

        speed = nil
        speedLimit = nil
        lastUpdate = nil
    }

    private func speedCard(
        title: String,
        value: Double?,
        dark: Bool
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
                size: 48,
                weight: .bold,
                design: .rounded
            ))

            Text("MPH")
                .font(.caption.bold())
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 24)
        .foregroundStyle(dark ? Color.white : Color.primary)
        .background(
            dark
                ? Color(red: 0.07, green: 0.13, blue: 0.2)
                : Color.gray.opacity(0.12)
        )
        .clipShape(RoundedRectangle(cornerRadius: 16))
    }
}

struct FreeDriveMap: UIViewRepresentable {

    let provider: MapboxNavigationProvider

    func makeUIView(
        context: Context
    ) -> NavigationMapView {

        let navigation = provider.navigation()

        let map = NavigationMapView(
            location: navigation.locationMatching
                .map(\.location)
                .eraseToAnyPublisher(),
            routeProgress: navigation.routeProgress
                .map(\.?.routeProgress)
                .eraseToAnyPublisher(),
            heading: navigation.heading,
            predictiveCacheManager:
                provider.predictiveCacheManager
        )

        map.navigationCamera.update(
            cameraState: .following
        )

        return map
    }

    func updateUIView(
        _ uiView: NavigationMapView,
        context: Context
    ) {
    }
}
