"""Fork-only: assemble a SwiftPM package around the med list parser so it compiles and its
tests run on Linux, where no Xcode is needed. Not part of the upstream change."""

import re
import shutil
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
OUT = ROOT / "fork-ci" / "Harness"
SRC = OUT / "Sources" / "Harness"
TESTS = OUT / "Tests" / "HarnessTests"


def drop_property(text: str, name: str) -> str:
    """Remove `var <name>: … { … }` by brace matching."""
    while True:
        match = re.search(rf"\n[ \t]*var {name}: [^\n]*\{{\n", text)
        if not match:
            return text
        depth, index = 1, match.end()
        while depth:
            depth += {"{": 1, "}": -1}.get(text[index], 0)
            index += 1
        text = text[: match.start()] + text[index:]


def main() -> None:
    shutil.rmtree(OUT, ignore_errors=True)
    SRC.mkdir(parents=True)
    TESTS.mkdir(parents=True)
    for path in (
        "Piru/Utilities/SpreadsheetImport/DelimitedText.swift",
        "Piru/Utilities/SpreadsheetImport/SpreadsheetColumnRole.swift",
        "Piru/Utilities/SpreadsheetImport/SpreadsheetDoseParser.swift",
        "Piru/Utilities/MedListImport/MedListParser.swift",
    ):
        shutil.copy(ROOT / path, SRC / Path(path).name)

    route = (ROOT / "Shared/RouteOfAdministration.swift").read_text()
    (SRC / "RouteOfAdministration.swift").write_text(drop_property(route, "localizedName"))

    quantity = (ROOT / "Shared/DoseQuantity.swift").read_text()
    (SRC / "DoseQuantity.swift").write_text(quantity[: quantity.index("extension DoseEntry {")])

    location = (ROOT / "Piru/Utilities/SpreadsheetImport/SpreadsheetLocation.swift").read_text()
    (SRC / "SpreadsheetRouteParser.swift").write_text(
        "import Foundation\n\n" + location[location.index("/// Reads route cells") :]
    )

    item = (ROOT / "Shared/Models/DailyDoseItem.swift").read_text()
    frequency = item[: item.index("// MARK: - Model")].replace("import SwiftData\n", "")
    for name in ("displayName", "shortLabel"):
        frequency = drop_property(frequency, name)
    (SRC / "DoseFrequency.swift").write_text(frequency)

    (SRC / "Stubs.swift").write_text(
        """import Foundation

enum SubstanceCategory { case supplement, other }

enum SpreadsheetDateOrder: Equatable { case dayMonthYear, monthDayYear }

struct Substance {
    let name: String
    let substanceUID: String?
    let defaultRoute: RouteOfAdministration
    let category: SubstanceCategory
}

struct NamedSubstance {
    let substance: Substance
    let productName: String?
    let saltForm: String?
    var esterRoute: RouteOfAdministration? { nil }
}

enum SubstanceLibrary {
    static func resolveNamed(_ name: String) async -> NamedSubstance? { nil }
    static func isomer(for nameOrAlias: String) -> String? { nil }
    static func releaseForm(for nameOrAlias: String) -> String? { nil }
}
"""
    )

    tests = (ROOT / "PiruTests/MedListImportTests.swift").read_text()
    tests = tests[: tests.index("// MARK: - Committing")]
    tests = tests.replace("import SwiftData\n", "").replace("@testable import Piru", "@testable import Harness")
    (TESTS / "MedListImportTests.swift").write_text(tests)

    (OUT / "Package.swift").write_text(
        """// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "Harness",
    targets: [
        .target(
            name: "Harness",
            swiftSettings: [
                .defaultIsolation(MainActor.self),
                .enableUpcomingFeature("MemberImportVisibility"),
                .enableUpcomingFeature("NonisolatedNonsendingByDefault"),
                .enableUpcomingFeature("InferIsolatedConformances"),
            ]
        ),
        .testTarget(name: "HarnessTests", dependencies: ["Harness"]),
    ],
    swiftLanguageModes: [.v6]
)
"""
    )


if __name__ == "__main__":
    main()
