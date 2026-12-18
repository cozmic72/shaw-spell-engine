//
//  PortabilityTests.swift
//  SpellingCorrectionKitTests
//
//  The package's reason for existing: it must build where Swift builds, not
//  only where Apple's frameworks do, and run inside any host, including one
//  that answers on standard output.
//

import Foundation
import XCTest
@testable import SpellingCorrectionKit

/// Guards those constraints by reading the sources.
///
/// A compile-time check would be better, but this machine has no Linux Swift
/// SDK installed (`swift sdk list` reports none), so cross-compilation cannot
/// be run here. Scanning the imports catches the mistake that actually happens
/// — someone reaching for `UIKit` or `Bundle` because it was to hand — and
/// fails at the moment it is introduced rather than on someone else's machine.
final class PortabilityTests: XCTestCase {

    /// Every API named here is either Apple-proprietary or, in `Bundle`'s case,
    /// present on Linux but not in the forms this code would want:
    /// `Bundle.main` and `Bundle(for:)` assume an app wrapper.
    private static let forbidden = [
        "import UIKit", "import AppKit", "import CoreML", "import CoreGraphics",
        "import CoreText", "import Darwin", "import os", "import OSLog",
        "Bundle.main", "Bundle(for:", "NSLog(", "os_log(",
    ]

    private func sourceFiles() throws -> [URL] {
        // #filePath-relative, as shave's daemon tests do for their fixtures —
        // it needs no bundle and so works under plain `swift test` anywhere.
        let sources = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()   // SpellingCorrectionKitTests
            .deletingLastPathComponent()   // Tests
            .deletingLastPathComponent()   // package root
            .appendingPathComponent("Sources/SpellingCorrectionKit")
        let contents = try FileManager.default.contentsOfDirectory(
            at: sources, includingPropertiesForKeys: nil)
        return contents.filter { $0.pathExtension == "swift" }
    }

    func testNoApplePlatformAPIsAnywhereInTheModule() throws {
        let files = try sourceFiles()
        XCTAssertFalse(files.isEmpty, "found no sources to check — the test is asserting nothing")

        for file in files {
            let text = try String(contentsOf: file, encoding: .utf8)
            for line in text.split(separator: "\n") {
                // Skip comment lines outright rather than stripping a trailing
                // comment: these names appear in the prose explaining why they
                // are absent, and a half-clever split would flag that prose.
                let trimmed = line.trimmingCharacters(in: .whitespaces)
                guard !trimmed.hasPrefix("//") else { continue }
                for api in Self.forbidden {
                    XCTAssertFalse(trimmed.contains(api),
                                   "\(file.lastPathComponent) uses \(api), which does not travel off Apple platforms")
                }
            }
        }
    }

    /// A long-lived service answering on standard output cannot host a
    /// library that writes to it, so failures are thrown, not printed.
    /// A call to any of these by name, not a name that merely ends in one
    /// (`fingerprint(`).
    private static let writesToTheConsole = try! NSRegularExpression(
        pattern: #"(?<![A-Za-z0-9_])(print|debugPrint|dump|fputs|NSLog)\(|FileHandle\.standard"#)

    func testNothingInTheModulePrints() throws {
        for file in try sourceFiles() {
            let text = try String(contentsOf: file, encoding: .utf8)
            for line in text.split(separator: "\n") {
                let trimmed = line.trimmingCharacters(in: .whitespaces)
                guard !trimmed.hasPrefix("//") else { continue }
                let range = NSRange(trimmed.startIndex..., in: trimmed)
                XCTAssertNil(Self.writesToTheConsole.firstMatch(in: trimmed, range: range),
                             "\(file.lastPathComponent): \(trimmed) — the module writes nothing to the console")
            }
        }
    }

    func testTheTripwireMatchesCallsNotNamesEndingInThem() {
        let matches = { (line: String) in
            Self.writesToTheConsole.firstMatch(in: line, range: NSRange(line.startIndex..., in: line)) != nil
        }
        XCTAssertTrue(matches("print(x)"))
        XCTAssertTrue(matches("NSLog(\"x\")"))
        XCTAssertTrue(matches("Swift.print(x)"))
        XCTAssertFalse(matches("fingerprint(x)"))
    }

    func testEveryImportIsFoundation() throws {
        for file in try sourceFiles() {
            let text = try String(contentsOf: file, encoding: .utf8)
            for line in text.split(separator: "\n") where line.hasPrefix("import ") {
                XCTAssertEqual(String(line), "import Foundation",
                               "\(file.lastPathComponent): \(line) — the module takes no dependency but Foundation")
            }
        }
    }
}
