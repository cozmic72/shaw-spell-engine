// swift-tools-version: 5.9
import PackageDescription

// The correction engine as a standalone Swift package, so it can be built and
// tested away from the keyboard — and on Linux.
//
// NO PLATFORMS CLAUSE, deliberately, and it is the point of the package. Naming
// `.iOS`/`.macOS` here would let Apple-only API compile in without complaint;
// leaving it out means the module builds for whatever Swift supports, and an
// accidental `import UIKit` fails on the platform that does not have it.
//
// The package takes NO dependencies. `shave`'s core library imports only
// Foundation across 53 files and quarantines CoreML behind `#if
// canImport(CoreML)`; this target imports only Foundation and quarantines
// nothing, because it needs nothing to quarantine.
let package = Package(
    name: "SpellingCorrectionKit",
    products: [
        .library(name: "SpellingCorrectionKit", targets: ["SpellingCorrectionKit"])
    ],
    targets: [
        .target(name: "SpellingCorrectionKit"),
        .testTarget(
            name: "SpellingCorrectionKitTests",
            dependencies: ["SpellingCorrectionKit"]
        )
    ]
)
