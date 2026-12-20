// swift-tools-version: 6.0
//
// NetMDKit – NetMD-Protokoll und USB-Zugriff für MacMiniDisc.
// AudioPipeline – Audiodateien für die Übertragung dekodieren und für LP kodieren.
// AudioCD – Audio-CDs im CD-Laufwerk des Mac erkennen und Titel einlesen.
// CAtracDEnc – ATRAC3-Encoder für LP2/LP4 aus atracdenc
// (https://github.com/dcherednik/atracdenc), LGPL-2.1.
// Swift-Port von netmd-js (https://github.com/cybercase/netmd-js), GPL-2.0.

import PackageDescription

let package = Package(
    name: "NetMDKit",
    defaultLocalization: "de",
    platforms: [
        .macOS("26.0"),
    ],
    products: [
        .library(name: "NetMDKit", targets: ["NetMDKit"]),
        .library(name: "AudioPipeline", targets: ["AudioPipeline"]),
        .library(name: "AudioCD", targets: ["AudioCD"]),
    ],
    targets: [
        .target(
            name: "NetMDKit",
            resources: [.process("Localizable.xcstrings")],
            linkerSettings: [
                .linkedFramework("IOKit"),
                .linkedFramework("IOUSBHost"),
            ]
        ),
        .testTarget(
            name: "NetMDKitTests",
            dependencies: ["NetMDKit"]
        ),
        // Audiodateien für die Übertragung aufbereiten (AVFoundation).
        .target(
            name: "AudioPipeline",
            dependencies: ["CAtracDEnc"],
            resources: [.process("Localizable.xcstrings")],
            linkerSettings: [
                .linkedFramework("AVFoundation"),
            ]
        ),
        .testTarget(
            name: "AudioPipelineTests",
            dependencies: ["AudioPipeline"]
        ),
        // Audio-CDs: Laufwerk beobachten (DiskArbitration), Inhaltsverzeichnis lesen, Titel aus
        // dem cddafs-Volume einlesen. Nur Apple-Frameworks.
        .target(
            name: "AudioCD",
            resources: [.process("Localizable.xcstrings")],
            linkerSettings: [
                .linkedFramework("DiskArbitration"),
                .linkedFramework("IOKit"),
                .linkedFramework("Accelerate"),
            ]
        ),
        .testTarget(
            name: "AudioCDTests",
            dependencies: ["AudioCD"],
            resources: [.copy("Fixtures")]
        ),
        // ATRAC3-Encoder aus atracdenc (Auszug in Sources/CAtracDEnc/atracdenc) mit
        // C-Schnittstelle in include/CAtracDEnc.h.
        .target(
            name: "CAtracDEnc",
            cSettings: atracdencSettings.c,
            cxxSettings: atracdencSettings.cxx
        ),
        .testTarget(
            name: "CAtracDEncTests",
            dependencies: ["CAtracDEnc"]
        ),
    ],
    cLanguageStandard: .c11,
    cxxLanguageStandard: .cxx17
)

/// Einstellungen wie im CMake-Build von atracdenc. Der Encoder wird auch im Debug-Build
/// optimiert, sonst kodiert er etwa sechsmal langsamer. Die Warnung über verkürzte 64-Bit-Werte
/// betrifft nur den übernommenen Quelltext, den wir unverändert lassen.
var atracdencSettings: (c: [CSetting], cxx: [CXXSetting]) {
    let paths = ["atracdenc/src", "atracdenc/src/lib", "atracdenc/src/lib/fft/kissfft_impl"]
    let optimize = ["-O2"]
    let warnings = ["-Wno-shorten-64-to-32"]
    return (
        c: paths.map { CSetting.headerSearchPath($0) } + [
            .define("kiss_fft_scalar", to: "float"),
            .unsafeFlags(warnings),
            .unsafeFlags(optimize, .when(configuration: .debug)),
        ],
        cxx: paths.map { CXXSetting.headerSearchPath($0) } + [
            .define("kiss_fft_scalar", to: "float"),
            .unsafeFlags(warnings),
            .unsafeFlags(optimize, .when(configuration: .debug)),
        ]
    )
}
