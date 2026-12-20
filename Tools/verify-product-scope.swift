import Darwin
import Foundation

private enum ScopeCheckError: LocalizedError {
    case packageDumpFailed(Int32, String)
    case invalidPackageDescription
    case missingTarget(String)
    case unexpectedTargets(Set<String>)
    case unexpectedProducts(Set<String>)
    case unexpectedPackages(Set<String>)
    case invalidProduct(String)
    case invalidTargetType(String)
    case unexpectedDependencies(target: String, dependencies: Set<String>, expected: Set<String>)

    var errorDescription: String? {
        switch self {
        case let .packageDumpFailed(code, output):
            return "swift package dump-package failed with exit code \(code): \(output)"
        case .invalidPackageDescription:
            return "swift package dump-package did not return a valid target description."
        case let .missingTarget(target):
            return "Expected target \(target) was not present in the package description."
        case let .unexpectedTargets(targets):
            return "Unlisted production targets require an explicit product-scope rule: \(targets.sorted().joined(separator: ", "))."
        case let .unexpectedProducts(products):
            return "Product list differs from the expected libraries: \(products.sorted().joined(separator: ", "))."
        case let .unexpectedPackages(packages):
            return "Direct dependencies differ from the expected packages: \(packages.sorted().joined(separator: ", "))."
        case let .invalidProduct(product):
            return "Product \(product) must be a library exporting its matching target."
        case let .invalidTargetType(target):
            return "Target \(target) has an unexpected type."
        case let .unexpectedDependencies(target, dependencies, expected):
            return "Target \(target) has dependencies [\(dependencies.sorted().joined(separator: ", "))], expected [\(expected.sorted().joined(separator: ", "))]."
        }
    }
}

private let expectedDependencies: [String: Set<String>] = [
    "ArchonCore": [],
    "ArchonContext": ["ArchonCore"],
    "ArchonMemory": ["ArchonCore", "ArchonContext", "GRDB@GRDB.swift"],
    "ArchonSearch": ["ArchonCore", "GRDB@GRDB.swift"],
    "ArchonCoreTests": ["ArchonCore"],
    "ArchonContextTests": ["ArchonContext"],
    "ArchonMemoryTests": ["ArchonMemory", "ArchonContext"],
    "ArchonSearchTests": ["ArchonSearch"]
]

func dumpedPackageDescription() throws -> [String: Any] {
    let process = Process()
    let outputPipe = Pipe()
    let errorPipe = Pipe()
    process.executableURL = URL(fileURLWithPath: "/usr/bin/env")
    process.arguments = ["swift", "package", "dump-package"]
    process.standardOutput = outputPipe
    process.standardError = errorPipe
    process.currentDirectoryURL = URL(fileURLWithPath: FileManager.default.currentDirectoryPath, isDirectory: true)
    try process.run()
    process.waitUntilExit()

    let output = outputPipe.fileHandleForReading.readDataToEndOfFile()
    let errors = errorPipe.fileHandleForReading.readDataToEndOfFile()
    guard process.terminationStatus == 0 else {
        throw ScopeCheckError.packageDumpFailed(
            process.terminationStatus,
            String(decoding: errors, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        )
    }

    guard let package = try JSONSerialization.jsonObject(with: output) as? [String: Any] else {
        throw ScopeCheckError.invalidPackageDescription
    }
    return package
}

func dependencies(in target: [String: Any]) -> Set<String> {
    let rawDependencies = target["dependencies"] as? [[String: Any]] ?? []
    return Set(rawDependencies.compactMap { dependency in
        if let byName = dependency["byName"] as? [Any],
           let name = byName.first as? String {
            return name
        }
        if let target = dependency["target"] as? [Any],
           let name = target.first as? String {
            return name
        }
        if let product = dependency["product"] as? [Any],
           let productName = product.first as? String,
           product.count > 1,
           let packageName = product[1] as? String {
            return "\(productName)@\(packageName)"
        }
        return nil
    })
}

do {
    let package = try dumpedPackageDescription()
    guard let rawTargets = package["targets"] as? [[String: Any]] else {
        throw ScopeCheckError.invalidPackageDescription
    }

    let targets = Dictionary(uniqueKeysWithValues: rawTargets.compactMap { target -> (String, [String: Any])? in
        guard let name = target["name"] as? String else { return nil }
        return (name, target)
    })

    let packageTargets = Set(rawTargets.compactMap { target -> String? in
        target["name"] as? String
    })
    let products = package["products"] as? [[String: Any]] ?? []
    let expectedProducts: Set<String> = ["ArchonCore", "ArchonContext", "ArchonMemory", "ArchonSearch"]
    let productNames = Set(products.compactMap { $0["name"] as? String })
    guard productNames == expectedProducts, products.count == expectedProducts.count else {
        throw ScopeCheckError.unexpectedProducts(productNames.symmetricDifference(expectedProducts))
    }
    for product in products {
        guard let name = product["name"] as? String,
              product["targets"] as? [String] == [name],
              (product["type"] as? [String: Any])?["library"] != nil else {
            throw ScopeCheckError.invalidProduct(product["name"] as? String ?? "unknown")
        }
    }

    let packages = package["dependencies"] as? [[String: Any]] ?? []
    let packageNames = Set(packages.compactMap { dependency in
        (dependency["sourceControl"] as? [[String: Any]])?.first?["identity"] as? String
    })
    let expectedPackages: Set<String> = ["grdb.swift"]
    guard packageNames == expectedPackages, packages.count == expectedPackages.count else {
        throw ScopeCheckError.unexpectedPackages(packageNames.symmetricDifference(expectedPackages))
    }

    let expectedTargetNames = Set(expectedDependencies.keys)
    let unlistedTargets = packageTargets.subtracting(expectedTargetNames)
    guard unlistedTargets.isEmpty else {
        throw ScopeCheckError.unexpectedTargets(unlistedTargets)
    }

    for targetName in expectedDependencies.keys.sorted() {
        guard let target = targets[targetName] else {
            throw ScopeCheckError.missingTarget(targetName)
        }
        let expectedType = targetName.hasSuffix("Tests") ? "test" : "regular"
        guard target["type"] as? String == expectedType else {
            throw ScopeCheckError.invalidTargetType(targetName)
        }
        let actual = dependencies(in: target)
        let expected = expectedDependencies[targetName] ?? []
        guard actual == expected else {
            throw ScopeCheckError.unexpectedDependencies(
                target: targetName,
                dependencies: actual,
                expected: expected
            )
        }
    }

    print("PRODUCT_SCOPE_CHECK=PASS (\(expectedDependencies.count) targets)")
    for targetName in expectedDependencies.keys.sorted() {
        let dependencies = expectedDependencies[targetName, default: []].sorted().joined(separator: ", ")
        let displayDependencies = dependencies.isEmpty ? "none" : dependencies
        print("- \(targetName): \(displayDependencies)")
    }
} catch {
    fputs("PRODUCT_SCOPE_CHECK=FAIL: \(error.localizedDescription)\n", stderr)
    exit(1)
}
