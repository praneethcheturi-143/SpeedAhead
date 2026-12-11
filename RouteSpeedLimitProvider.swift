import Foundation
import MapboxDirections

enum RouteSpeedLimitProvider {

    static func segments(
        from route: Route
    ) -> [SpeedLimitSegment] {

        var result: [SpeedLimitSegment] = []

        for leg in route.legs {

            guard let distances = leg.segmentDistances,
                  let limits = leg.segmentMaximumSpeedLimits,
                  distances.count == limits.count else {
                return []
            }

            for (distance, limit) in zip(distances, limits) {

                let mph = limit?
                    .converted(to: .milesPerHour)
                    .value

                let validLimit: Double?

                if let mph, mph.isFinite, mph > 0 {
                    validLimit = mph
                } else {
                    validLimit = nil
                }

                result.append(
                    SpeedLimitSegment(
                        distanceMeters: distance,
                        speedLimitMPH: validLimit
                    )
                )
            }
        }

        return result
    }

    static func upcomingLimit(
        route: Route,
        traveledMeters: Double
    ) -> UpcomingSpeedLimit? {

        let routeSegments = segments(from: route)

        return SpeedLimitPrediction.nextChange(
            segments: routeSegments,
            traveledMeters: traveledMeters
        )
    }
}
