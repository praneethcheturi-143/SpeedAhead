# SpeedAhead — Predictive Navigation System

A native iOS navigation research prototype that helps
drivers anticipate upcoming road speed-limit changes
rather than reacting only after entering a new road.

## Features

- Real-time GPS speed monitoring
- Current mapped road speed limit
- Up to three upcoming speed-limit predictions
- Distance to upcoming speed-limit changes
- Turn-by-turn navigation
- Automatic rerouting
- Destination autocomplete
- Destination-free driving mode
- Missing speed-limit data indicators

## Technology Stack

- Swift and SwiftUI
- Mapbox Navigation SDK
- Core Location
- Combine
- REST APIs
- Swift Package Manager

## Engineering Architecture

GPS and route data feed a route-segment prediction
engine that calculates upcoming speed-limit changes
and presents them through a native SwiftUI interface.

The project separates route processing, speed-limit
prediction, data providers and presentation logic.

## Local Setup

1. Clone this repository.
2. Open SpeedAhead.xcodeproj in Xcode.
3. Resolve Swift Package dependencies.
4. Configure your own API credentials in App/Info.plist
   and App/SpeedAheadApp.swift using the placeholders.
5. Select your Apple development team.
6. Build and run on a compatible iPhone.

Never commit your personal API credentials.

## Testing and Validation

The native prototype has been tested on a physical
iPhone during real-world driving.

Core engine test sources are included.

## Development Status

- Native iOS prototype: Working
- Predictive navigation: Implemented
- Free-drive mode: Implemented
- Apple CarPlay: Under development
- App Store distribution: Pending

## Safety and Limitations

This is a research prototype. Mapped speed limits
may be incomplete or inaccurate. Always follow
posted road signs and applicable traffic laws.

## Author

Venkata Praneeth Cheturi
M.S. Computer Science - Artificial Intelligence
University at Buffalo, SUNY

## Automated Test Results

Validated on macOS using Swift Package Manager
on December 11, 2026.

- Unit tests executed: 9
- Tests passed: 9
- Failures: 0
- Pass rate: 100%

Test scenarios include road matching, ambiguity,
missing speed limits, GPS accuracy, rate limiting,
replay gating, stale location data, stationary
vehicles and incorrect travel direction.

Run the core engine tests locally:

    swift test
