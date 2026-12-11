import Foundation

struct SpeedLimitSegment {
    let distanceMeters: Double
    let speedLimitMPH: Double?
}

struct UpcomingSpeedLimit {
    let currentLimitMPH: Double
    let nextLimitMPH: Double
    let distanceMeters: Double
    let hasUnknownSegments: Bool

    var distanceFeet: Double {
        distanceMeters * 3.28084
    }
}

enum SpeedLimitPrediction {

    static func nextChange(
        segments: [SpeedLimitSegment],
        traveledMeters: Double
    ) -> UpcomingSpeedLimit? {

        guard traveledMeters.isFinite,
              traveledMeters >= 0 else {
            return nil
        }

        var segmentStart = 0.0
        var currentLimit: Double?
        var hasUnknownSegments = false

        for segment in segments {

            guard segment.distanceMeters.isFinite,
                  segment.distanceMeters >= 0 else {
                return nil
            }

            if segment.distanceMeters == 0 {
                continue
            }

            let segmentEnd =
                segmentStart + segment.distanceMeters

            if segmentEnd <= traveledMeters {
                segmentStart = segmentEnd
                continue
            }

            guard let limit = segment.speedLimitMPH,
                  limit.isFinite,
                  limit > 0 else {

                if currentLimit == nil {
                    return nil
                }

                hasUnknownSegments = true
                segmentStart = segmentEnd
                continue
            }

            if let current = currentLimit {

                if abs(limit - current) >= 0.5 {

                    return UpcomingSpeedLimit(
                        currentLimitMPH: current,
                        nextLimitMPH: limit,
                        distanceMeters: max(
                            0,
                            segmentStart - traveledMeters
                        ),
                        hasUnknownSegments: hasUnknownSegments
                    )
                }

            } else {
                currentLimit = limit
            }

            segmentStart = segmentEnd
        }

        return nil
    }
}
extension SpeedLimitPrediction {

    static func upcomingChanges(
        segments: [SpeedLimitSegment],
        traveledMeters: Double,
        maxChanges: Int = 3
    ) -> [UpcomingSpeedLimit] {

        guard traveledMeters.isFinite,
              traveledMeters >= 0,
              maxChanges > 0 else {
            return []
        }

        var results: [UpcomingSpeedLimit] = []
        var segmentStart = 0.0
        var currentLimit: Double?
        var hasUnknownSegments = false

        for segment in segments {

            guard segment.distanceMeters.isFinite,
                  segment.distanceMeters >= 0 else {
                return []
            }

            if segment.distanceMeters == 0 {
                continue
            }

            let segmentEnd =
                segmentStart + segment.distanceMeters

            guard segmentEnd.isFinite else {
                return []
            }

            if segmentEnd <= traveledMeters {
                segmentStart = segmentEnd
                continue
            }

            guard let limit = segment.speedLimitMPH,
                  limit.isFinite,
                  limit > 0 else {

                if currentLimit == nil {
                    return []
                }

                hasUnknownSegments = true
                segmentStart = segmentEnd
                continue
            }

            if let current = currentLimit {

                if abs(limit - current) >= 0.5 {

                    results.append(
                        UpcomingSpeedLimit(
                            currentLimitMPH: current,
                            nextLimitMPH: limit,
                            distanceMeters: max(
                                0,
                                segmentStart - traveledMeters
                            ),
                            hasUnknownSegments: hasUnknownSegments
                        )
                    )

                    currentLimit = limit

                    if results.count >= maxChanges {
                        break
                    }
                }

            } else {
                currentLimit = limit
            }

            segmentStart = segmentEnd
        }

        return results
    }
}
