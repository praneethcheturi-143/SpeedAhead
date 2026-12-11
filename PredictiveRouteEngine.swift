import Foundation
import CoreLocation
import MapboxDirections
import MapboxNavigationCore

@MainActor
enum PredictiveRouteEngine {
    static let sharedProvider =
        MapboxNavigationProvider(coreConfig: CoreConfig())

    static func calculateRoute(
        provider: MapboxNavigationProvider,
        origin: CLLocationCoordinate2D,
        destination: CLLocationCoordinate2D
    ) async throws -> NavigationRoutes {

        let options = NavigationRouteOptions(
            coordinates: [origin, destination]
        )

        options.attributeOptions.insert(.distance)
        options.attributeOptions.insert(.maximumSpeedLimit)

        let routes = try await provider
            .routingProvider()
            .calculateRoutes(options: options)
            .value

        return routes
    }

    static func prediction(
        routes: NavigationRoutes,
        traveledMeters: Double
    ) -> UpcomingSpeedLimit? {

        let route = routes.mainRoute.route

        return RouteSpeedLimitProvider.upcomingLimit(
            route: route,
            traveledMeters: traveledMeters
        )
    }

    static func startNavigation(
        provider: MapboxNavigationProvider,
        routes: NavigationRoutes
    ) {

        provider.tripSession().startActiveGuidance(
            with: routes,
            startLegIndex: 0
        )
    }
}
extension PredictiveRouteEngine {

    static func upcomingPredictions(
        routes: NavigationRoutes,
        traveledMeters: Double
    ) -> [UpcomingSpeedLimit] {

        let route = routes.mainRoute.route

        let segments = RouteSpeedLimitProvider.segments(
            from: route
        )

        return SpeedLimitPrediction.upcomingChanges(
            segments: segments,
            traveledMeters: traveledMeters,
            maxChanges: 3
        )
    }
}
