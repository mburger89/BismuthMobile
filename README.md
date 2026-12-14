# Bismuth for iPhone

A remote for Bismuth on your Mac. The phone connects over Tailscale (TCP, one JSON message per line) and speaks the
protocol defined in the `BismuthWire` package of the Bismuth repository.

## Layout

- `project.yml`: XcodeGen description of the app. Run `xcodegen generate` to rebuild `Bismuth.xcodeproj` (committed).
- `App/`: the app target.
- `BismuthMobileKit/`: Swift package with the connection and everything the app needs that is not UI.

## Building

`BismuthMobileKit` depends on `BismuthWire` by path. The default is `../../Bismuth/Packages/BismuthWire`; set
`BISMUTH_WIRE_PATH` to use another checkout:

    cd BismuthMobileKit && BISMUTH_WIRE_PATH=/path/to/BismuthWire swift test
    BISMUTH_WIRE_PATH=/path/to/BismuthWire xcodebuild -project Bismuth.xcodeproj -scheme Bismuth \
        -destination 'generic/platform=iOS Simulator' build
