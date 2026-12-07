// swift-tools-version: 6.0
import PackageDescription
#if os(Windows)
import Foundation

let packageDirectory = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
let rustLibraryDirectory = packageDirectory
    .appendingPathComponent(".build/radio-dsp/windows/x86_64-pc-windows-msvc/release").path
let radioSources = [
    "RadioAM.swift", "RadioAPRS.swift", "RadioAdvanced.swift", "RadioAmateur.swift", "RadioAntenna.swift",
    "RadioC4FM.swift", "RadioDSBSC.swift", "RadioFM.swift", "RadioFT8.swift", "RadioLoRa.swift",
    "RadioNBFM.swift", "RadioPOCSAG.swift", "RadioPSK31.swift", "RadioPropagation.swift", "RadioPulseMod.swift",
    "RadioRTTY.swift", "RadioSSTV.swift", "RadioScene.swift", "RadioSceneDemos.swift", "RadioSceneInputs.swift", "RadioMultiplayerProtocol.swift", "RadioVSB.swift", "RadioWFM.swift",
    "SSTV.swift", "SSTVChannel.swift", "SSTVMode.swift", "SSTVStream.swift", "Terrestrial.swift",
    "TVComplexResampler.swift", "TVEngine.swift", "TVLightning.swift", "TVPropagation.swift",
    "TVReceiverFrontEnd.swift", "TVSoundModulator.swift", "TVSpectrum.swift", "TVStandard.swift"
]
let radioTests = ["AMTests.swift", "FMTests.swift", "RadioAdvancedTests.swift", "RadioAmateurTests.swift", "RadioSceneTests.swift", "RadioMultiplayerInputTests.swift"]

func excludedEntries(in directory: String, keeping sources: [String]) -> [String] {
    let path = packageDirectory.appendingPathComponent(directory).path
    let included = Set(sources)
    return ((try? FileManager.default.contentsOfDirectory(atPath: path)) ?? [])
        .filter { !$0.hasPrefix(".") && !included.contains($0) }.sorted()
}

let package = Package(
    name: "AnaLine",
    products: [
        .library(name: "AnalogCore", targets: ["AnalogCore"]),
        .executable(name: "RadioWorker", targets: ["RadioWorker"])
    ],
    targets: [
        .target(
            name: "CRadioHam",
            sources: ["RadioHam.cpp", "core/src"],
            publicHeadersPath: "include",
            cxxSettings: [.headerSearchPath("core/include"), .define("_USE_MATH_DEFINES")]
        ),
        .target(
            name: "AnalogCore",
            dependencies: ["CRadioHam"],
            exclude: excludedEntries(in: "Sources/AnalogCore", keeping: radioSources),
            sources: radioSources,
            linkerSettings: [
                .unsafeFlags(["-L", rustLibraryDirectory]),
                .linkedLibrary("analine_radio_dsp"),
                .linkedLibrary("kernel32"),
                .linkedLibrary("ntdll"),
                .linkedLibrary("userenv"),
                .linkedLibrary("ws2_32"),
                .linkedLibrary("dbghelp")
            ]
        ),
        .executableTarget(name: "RadioWorker", dependencies: ["AnalogCore"]),
        .testTarget(
            name: "AnalogCoreTests",
            dependencies: ["AnalogCore"],
            exclude: excludedEntries(in: "Tests/AnalogCoreTests", keeping: radioTests),
            sources: radioTests
        )
    ],
    cxxLanguageStandard: .cxx20
)
#else
let package = Package(name: "AnaLine", defaultLocalization: "zh-Hans", platforms: [.macOS(.v13)], products: [
    .library(name: "AnalogCore", targets: ["AnalogCore"]),
    .executable(name: "analog", targets: ["analog"]),
    .executable(name: "AnaLine", targets: ["AnalogGUI"])
], targets: [.target(name: "CTapeDSP", publicHeadersPath: "include"), .target(name: "CRadioHam", sources: ["RadioHam.cpp", "core/src"], publicHeadersPath: "include", cxxSettings: [.headerSearchPath("core/include")]), .target(name: "AnalogCore", dependencies: ["CTapeDSP", "CRadioHam"], resources: [.process("Resources")]), .target(name: "AnalogImaging", dependencies: ["AnalogCore"]), .executableTarget(name: "analog", dependencies: ["AnalogCore"]), .target(name: "CAtomicRing"), .executableTarget(name: "AnalogGUI", dependencies: ["AnalogCore", "AnalogImaging", "CAtomicRing"], resources: [.process("Resources")], swiftSettings: [.unsafeFlags(["-parse-as-library"])]), .testTarget(name: "AnalogCoreTests", dependencies: ["AnalogCore", "AnalogImaging"]), .testTarget(name: "AnalogGUITests", dependencies: ["AnalogGUI", "AnalogImaging", "AnalogCore"])], cxxLanguageStandard: .cxx20)
#endif
