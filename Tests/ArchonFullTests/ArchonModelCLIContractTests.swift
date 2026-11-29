#if os(macOS)
import Foundation
import Testing
import ArchonFull

/// Black-box contract tests for the `archon-model` executable product. Every
/// command runs offline against temporary fixtures with an isolated HOME; no
/// model is downloaded and no network endpoint is contacted. The external
/// `uv` exporter used by `convert` is replaced by a temporary shell script
/// (external I/O mock), never the CLI itself.
@Suite("archon-model CLI contract", .serialized)
struct ArchonModelCLIContractTests {
    static let subcommands = [
        "inspect", "validate", "package", "search", "download",
        "convert", "benchmark", "catalog-lint", "device-fit", "prep-recipe"
    ]

    private func cli(_ arguments: [String], cwd: URL? = nil, env: [String: String] = [:]) throws -> ArchonExecutable.Result {
        try ArchonExecutable.run("archon-model", arguments, workingDirectory: cwd, environment: env)
    }

    private func manifestJSON(_ manifest: ArchonModelManifest) throws -> String {
        String(decoding: try JSONEncoder().encode(manifest), as: UTF8.self)
    }

    private func jsonObject(_ text: String) throws -> [String: Any] {
        let line = try #require(text.split(separator: "\n").last)
        return try #require(JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any])
    }

    private static let mlx = ArchonModelManifest(
        modelID: "local/mlx-demo", modelName: "MLX Demo", family: "qwen", runtime: .mlx, format: .mlx,
        supportedDeviceArchitectures: ["arm64"], modelSizeBytes: 7, estimatedMemoryBytes: 1_000_000
    )

    // MARK: Root command

    @Test("Root --help lists all ten subcommands and exits 0")
    func rootHelp() throws {
        let result = try cli(["--help"])
        #expect(result.status == 0)
        #expect(result.stdout.contains("USAGE: archon-model"))
        for name in Self.subcommands {
            #expect(result.stdout.contains(name), "missing subcommand \(name)")
        }
    }

    @Test("Every subcommand exposes --help with exit 0", arguments: subcommands)
    func subcommandHelp(name: String) throws {
        let result = try cli([name, "--help"])
        #expect(result.status == 0)
        #expect(result.stdout.contains("USAGE: archon-model \(name)"))
    }

    @Test("Unknown subcommand and missing required arguments are usage errors (exit 64)")
    func usageErrors() throws {
        #expect(try cli(["frobnicate"]).status == 64)
        #expect(try cli(["inspect"]).status == 64)
        #expect(try cli(["download"]).status == 64)
        #expect(try cli(["package", "--manifest", "m.json"]).status == 64)
        #expect(try cli(["prep-recipe", "--from", "gguf"]).status == 64)
    }

    // MARK: inspect

    @Test("inspect prints normalized JSON that decodes back to the same manifest")
    func inspectRoundTrip() throws {
        let dir = try TemporaryDirectory()
        let path = try dir.write(try manifestJSON(Self.mlx), to: "archon-model.json")
        let result = try cli(["inspect", path.path])
        #expect(result.status == 0)
        let decoded = try JSONDecoder().decode(ArchonModelManifest.self, from: Data(result.stdout.utf8))
        #expect(decoded == Self.mlx)
        #expect(result.stdout.contains("\n  \""), "output must be pretty-printed")
    }

    @Test("inspect resolves relative paths against the working directory")
    func inspectRelativePath() throws {
        let dir = try TemporaryDirectory()
        try dir.write(try manifestJSON(Self.mlx), to: "nested/archon-model.json")
        let result = try cli(["inspect", "nested/archon-model.json"], cwd: dir.url)
        #expect(result.status == 0)
        let decoded = try JSONDecoder().decode(ArchonModelManifest.self, from: Data(result.stdout.utf8))
        #expect(decoded.modelID == "local/mlx-demo")
    }

    @Test("inspect fails for missing files and malformed JSON")
    func inspectErrors() throws {
        let dir = try TemporaryDirectory()
        #expect(try cli(["inspect", dir.url.appendingPathComponent("absent.json").path]).status != 0)
        let bad = try dir.write("{not json", to: "bad.json")
        let result = try cli(["inspect", bad.path])
        #expect(result.status != 0)
        #expect(result.stdout.isEmpty)
    }

    // MARK: validate

    @Test("validate accepts a valid manifest and warns that no artifact was checked")
    func validateValid() throws {
        let dir = try TemporaryDirectory()
        let path = try dir.write(try manifestJSON(Self.mlx), to: "archon-model.json")
        let text = try cli(["validate", path.path])
        #expect(text.status == 0)
        #expect(text.stdout.contains("valid: true"))
        #expect(text.stdout.contains("warning: Artifact size and checksum were not checked"))

        let json = try cli(["validate", path.path, "--json"])
        #expect(json.status == 0)
        let object = try jsonObject(json.stdout)
        #expect(object["valid"] as? Bool == true)
        #expect((object["errors"] as? [String])?.isEmpty == true)
        #expect((object["warnings"] as? [String])?.count == 1)
    }

    @Test("validate rejects invalid manifests with every error and exit 64")
    func validateInvalid() throws {
        let dir = try TemporaryDirectory()
        let invalid = ArchonModelManifest(modelID: "", modelName: "", runtime: .mlx, format: .gguf, contextLength: 0)
        let path = try dir.write(try manifestJSON(invalid), to: "archon-model.json")
        let text = try cli(["validate", path.path])
        #expect(text.status == 64)
        #expect(text.stdout.contains("valid: false"))
        #expect(text.stdout.contains("error: modelID must not be empty."))
        #expect(text.stdout.contains("error: modelName must not be empty."))
        #expect(text.stdout.contains("error: gguf requires conversion before it can be packaged."))
        #expect(text.stdout.contains("error: contextLength must be greater than zero."))
        #expect(text.stderr.contains("Manifest validation failed."))

        let object = try jsonObject(try cli(["validate", path.path, "--json"]).stdout)
        #expect(object["valid"] as? Bool == false)
        #expect((object["errors"] as? [String])?.count == 4)
    }

    @Test("validate --artifact checks size, existence and runtime/format pairing")
    func validateArtifact() throws {
        let dir = try TemporaryDirectory()
        let path = try dir.write(try manifestJSON(Self.mlx), to: "archon-model.json")
        try dir.write("1234567", to: "model/weights.bin")
        let matching = try cli(["validate", path.path, "--artifact", dir.url.appendingPathComponent("model").path])
        #expect(matching.status == 0)
        #expect(!matching.stdout.contains("warning:"))

        try dir.write("12345678", to: "bigger/weights.bin")
        let mismatch = try cli(["validate", path.path, "--artifact", dir.url.appendingPathComponent("bigger").path])
        #expect(mismatch.status == 64)
        #expect(mismatch.stdout.contains("Directory artifact size mismatch: expected 7, received 8."))

        let missing = try cli(["validate", path.path, "--artifact", dir.url.appendingPathComponent("nope").path])
        #expect(missing.status == 64)
        #expect(missing.stdout.contains("Artifact does not exist"))

        let wrongRuntime = ArchonModelManifest(modelID: "x", modelName: "X", runtime: .coreAI, format: .mlx)
        let wrongPath = try dir.write(try manifestJSON(wrongRuntime), to: "wrong.json")
        let wrong = try cli(["validate", wrongPath.path])
        #expect(wrong.status == 64)
        #expect(wrong.stdout.contains("The mlx artifact must declare the mlx runtime."))
    }

    // MARK: package

    @Test("package copies the artifact, rewrites artifactPath, and leaves the source untouched")
    func packageCreatesDirectory() throws {
        let dir = try TemporaryDirectory()
        let manifestPath = try dir.write(try manifestJSON(Self.mlx), to: "archon-model.json")
        try dir.write("1234567", to: "my model/weights.bin")
        let output = dir.url.appendingPathComponent("out/pkg")
        let result = try cli(["package", "--manifest", manifestPath.path, "--artifact", dir.url.appendingPathComponent("my model").path, "--output", output.path])
        #expect(result.status == 0)
        #expect(result.stdout.contains("packaged: \(output.path)"))
        let packaged = try JSONDecoder().decode(ArchonModelManifest.self, from: Data(contentsOf: output.appendingPathComponent("archon-model.json")))
        #expect(packaged.artifactPath == "my_model")
        #expect(packaged.modelID == Self.mlx.modelID)
        #expect(try String(contentsOf: output.appendingPathComponent("my_model/weights.bin"), encoding: .utf8) == "1234567")
        #expect(FileManager.default.fileExists(atPath: dir.url.appendingPathComponent("my model/weights.bin").path))
        #expect(ModelManifestValidator.validate(packaged, artifactAt: output.appendingPathComponent("my_model")).isValid)
    }

    @Test("package refuses an existing output and never modifies it")
    func packageRefusesExistingOutput() throws {
        let dir = try TemporaryDirectory()
        let manifestPath = try dir.write(try manifestJSON(Self.mlx), to: "archon-model.json")
        try dir.write("1234567", to: "model/weights.bin")
        let sentinel = try dir.write("keep", to: "existing/sentinel.txt")
        let result = try cli(["package", "--manifest", manifestPath.path, "--artifact", dir.url.appendingPathComponent("model").path, "--output", dir.url.appendingPathComponent("existing").path])
        #expect(result.status == 64)
        #expect(result.stderr.contains("Output already exists"))
        #expect(try String(contentsOf: sentinel, encoding: .utf8) == "keep")
        #expect(try FileManager.default.contentsOfDirectory(atPath: dir.url.appendingPathComponent("existing").path) == ["sentinel.txt"])
    }

    @Test("package rejects an invalid artifact without creating the output")
    func packageRejectsInvalidArtifact() throws {
        let dir = try TemporaryDirectory()
        let manifestPath = try dir.write(try manifestJSON(Self.mlx), to: "archon-model.json")
        try dir.write("too large for size 7", to: "model/weights.bin")
        let output = dir.url.appendingPathComponent("pkg")
        let result = try cli(["package", "--manifest", manifestPath.path, "--artifact", dir.url.appendingPathComponent("model").path, "--output", output.path])
        #expect(result.status == 64)
        #expect(result.stderr.contains("Directory artifact size mismatch"))
        #expect(!FileManager.default.fileExists(atPath: output.path))
    }

    // MARK: search (offline only)

    private func catalog(_ dir: TemporaryDirectory) throws {
        try dir.write(try manifestJSON(Self.mlx), to: "catalog/alpha/archon-model.json")
        try dir.write(try manifestJSON(ArchonModelManifest(modelID: "local/beta", modelName: "Beta Model", runtime: .coreAI, format: .aimodel, modelSizeBytes: 1, estimatedMemoryBytes: 1)), to: "catalog/beta/archon-model.json")
    }

    @Test("search --offline lists local manifests with variant name and format")
    func searchOffline() throws {
        let dir = try TemporaryDirectory()
        try catalog(dir)
        let root = dir.url.appendingPathComponent("catalog").path
        let all = try cli(["search", "--offline", "--local-path", root])
        #expect(all.status == 0)
        let lines = all.stdout.split(separator: "\n").map(String.init).sorted()
        #expect(lines == ["local://alpha\tMLX Demo:mlx", "local://beta\tBeta Model:aimodel"])

        let filtered = try cli(["search", "beta", "--offline", "--local-path", root])
        #expect(filtered.stdout.split(separator: "\n") == ["local://beta\tBeta Model:aimodel"])
    }

    @Test("search --limit is clamped to at least one result; an empty catalog prints nothing")
    func searchLimits() throws {
        let dir = try TemporaryDirectory()
        try catalog(dir)
        let root = dir.url.appendingPathComponent("catalog").path
        #expect(try cli(["search", "--offline", "--local-path", root, "--limit", "1"]).stdout.split(separator: "\n").count == 1)
        #expect(try cli(["search", "--offline", "--local-path", root, "--limit", "0"]).stdout.split(separator: "\n").count == 1)
        let empty = try TemporaryDirectory()
        let none = try cli(["search", "--offline", "--local-path", empty.url.path])
        #expect(none.status == 0)
        #expect(none.stdout.isEmpty)
        #expect(try cli(["search", "--offline", "--limit", "abc"]).status == 64)
    }

    // MARK: catalog-lint

    @Test("catalog-lint passes a consistent catalog and reports counts as JSON")
    func catalogLintClean() throws {
        let dir = try TemporaryDirectory()
        try catalog(dir)
        let result = try cli(["catalog-lint", "--local-path", dir.url.appendingPathComponent("catalog").path, "--json"])
        #expect(result.status == 0)
        let object = try jsonObject(result.stdout)
        #expect(object["descriptors"] as? Int == 2)
        #expect(object["runnableVariants"] as? Int == 2)
        #expect(object["rawVariants"] as? Int == 0)
        #expect((object["errors"] as? [String])?.isEmpty == true)
    }

    @Test("catalog-lint fails on runtime/format mismatch and warns on raw, experimental, and unsized variants")
    func catalogLintFindings() throws {
        let dir = try TemporaryDirectory()
        try dir.write(try manifestJSON(ArchonModelManifest(modelID: "bad", modelName: "Bad", runtime: .coreAI, format: .mlx, modelSizeBytes: 1, estimatedMemoryBytes: 1)), to: "c/bad/archon-model.json")
        try dir.write(try manifestJSON(ArchonModelManifest(modelID: "raw", modelName: "Raw", runtime: .unknown, format: .gguf)), to: "c/raw/archon-model.json")
        try dir.write(try manifestJSON(ArchonModelManifest(modelID: "exp", modelName: "Exp", runtime: .mlx, format: .mlx, isExperimental: true)), to: "c/exp/archon-model.json")
        try dir.write(try manifestJSON(ArchonModelManifest(modelID: "unsized", modelName: "Unsized", runtime: .mlx, format: .mlx)), to: "c/unsized/archon-model.json")
        let root = dir.url.appendingPathComponent("c").path

        let json = try cli(["catalog-lint", "--local-path", root, "--json"])
        #expect(json.status == 1)
        let object = try jsonObject(json.stdout)
        #expect(object["descriptors"] as? Int == 4)
        #expect(object["rawVariants"] as? Int == 1)
        #expect(object["experimentalVariants"] as? Int == 1)
        #expect(object["runnableVariants"] as? Int == 2)
        let errors = try #require(object["errors"] as? [String])
        #expect(errors == ["local://bad#local://bad: mlx must declare the mlx runtime, not coreAI."])
        let warnings = try #require(object["warnings"] as? [String])
        #expect(warnings.contains("local://raw#local://raw: gguf is conversion-required and not runnable."))
        #expect(warnings.contains("local://exp#local://exp: experimental until runtime, output, and device validation pass."))
        #expect(warnings.contains("local://unsized#local://unsized: no size metadata; disk preflight cannot be proven."))

        let text = try cli(["catalog-lint", "--local-path", root])
        #expect(text.status == 1)
        #expect(text.stdout.hasPrefix("descriptors: 4 runnable: 2 raw: 1 experimental: 1"))
    }

    @Test("catalog-lint on an empty directory succeeds with zero descriptors")
    func catalogLintEmpty() throws {
        let dir = try TemporaryDirectory()
        let result = try cli(["catalog-lint", "--local-path", dir.url.path])
        #expect(result.status == 0)
        #expect(result.stdout.trimmingCharacters(in: .whitespacesAndNewlines) == "descriptors: 0 runnable: 0 raw: 0 experimental: 0")
    }

    // MARK: device-fit

    @Test("device-fit --list-profiles prints the five built-in profiles in order")
    func deviceFitProfiles() throws {
        let result = try cli(["device-fit", "--list-profiles"])
        #expect(result.status == 0)
        #expect(result.stdout.split(separator: "\n") == ["current", "mac-16gb", "mac-8gb", "iphone-8gb", "ipad-8gb"])
    }

    @Test("device-fit reports a small manifest as loadable on mac-16gb with stable JSON keys")
    func deviceFitFits() throws {
        let dir = try TemporaryDirectory()
        let path = try dir.write(try manifestJSON(Self.mlx), to: "archon-model.json")
        let result = try cli(["device-fit", "--manifest", path.path, "--device-profile", "mac-16gb", "--json"])
        #expect(result.status == 0)
        let object = try jsonObject(result.stdout)
        #expect(object["variant"] as? String == "local/mlx-demo")
        #expect(object["family"] as? String == "qwen")
        #expect(object["canLoad"] as? Bool == true)
        #expect(object["budgetBytes"] is String)
        #expect(Set(object.keys).isSuperset(of: ["variant", "status", "fit", "canLoad", "canDownload", "reasons", "budgetBytes"]))
    }

    @Test("device-fit rejects a 200 GB model on iphone-8gb with reasons")
    func deviceFitTooLarge() throws {
        let dir = try TemporaryDirectory()
        let huge = ArchonModelManifest(modelID: "huge", modelName: "Huge", runtime: .mlx, format: .mlx, supportedDeviceArchitectures: ["arm64"], modelSizeBytes: 200_000_000_000, estimatedMemoryBytes: 200_000_000_000)
        let path = try dir.write(try manifestJSON(huge), to: "archon-model.json")
        let object = try jsonObject(try cli(["device-fit", "--manifest", path.path, "--device-profile", "iphone-8gb", "--json"]).stdout)
        #expect(object["canLoad"] as? Bool == false)
        #expect((object["reasons"] as? [String])?.isEmpty == false)
        let text = try cli(["device-fit", "--manifest", path.path, "--device-profile", "iphone-8gb"])
        #expect(text.status == 0)
        #expect(text.stdout.contains("canLoad: false"))
        #expect(text.stdout.contains("reason: "))
    }

    @Test("device-fit input errors: no source, unknown profile, unknown task, unknown variant")
    func deviceFitErrors() throws {
        let dir = try TemporaryDirectory()
        let path = try dir.write(try manifestJSON(Self.mlx), to: "archon-model.json")
        let noSource = try cli(["device-fit"])
        #expect(noSource.status == 64)
        #expect(noSource.stderr.contains("Pass --manifest or --variant-id"))
        let profile = try cli(["device-fit", "--manifest", path.path, "--device-profile", "mac-1tb"])
        #expect(profile.status == 64)
        #expect(profile.stderr.contains("Unknown --device-profile mac-1tb"))
        let task = try cli(["device-fit", "--manifest", path.path, "--device-profile", "mac-8gb", "--task", "telepathy"])
        #expect(task.status == 64)
        #expect(task.stderr.contains("Unknown task telepathy"))
        let variant = try cli(["device-fit", "--variant-id", "local://missing", "--local-path", dir.url.path, "--device-profile", "mac-8gb"])
        #expect(variant.status == 64)
        #expect(variant.stderr.contains("No local variant matches --variant-id local://missing"))
    }

    @Test("device-fit --variant-id resolves a local catalog variant")
    func deviceFitVariantLookup() throws {
        let dir = try TemporaryDirectory()
        try catalog(dir)
        let result = try cli(["device-fit", "--variant-id", "local://alpha", "--local-path", dir.url.appendingPathComponent("catalog").path, "--device-profile", "mac-16gb"])
        #expect(result.status == 0)
        #expect(result.stdout.contains("variant: local://alpha"))
        #expect(result.stdout.contains("family: qwen"))
    }

    @Test("device-fit accepts every known task name and emits a report for it", arguments: ["textGeneration", "vision", "audio", "embedding", "imageGeneration", "classification"])
    func deviceFitKnownTasks(task: String) throws {
        let dir = try TemporaryDirectory()
        let path = try dir.write(try manifestJSON(Self.mlx), to: "archon-model.json")
        let result = try cli(["device-fit", "--manifest", path.path, "--device-profile", "mac-16gb", "--task", task, "--json"])
        #expect(result.status == 0)
        #expect(try jsonObject(result.stdout)["variant"] as? String == "local/mlx-demo")
    }

    @Test("search --compatible-only never returns a model that cannot fit on any device")
    func searchCompatibleOnly() throws {
        let dir = try TemporaryDirectory()
        try catalog(dir)
        let huge = ArchonModelManifest(modelID: "huge", modelName: "Huge", runtime: .mlx, format: .mlx, supportedDeviceArchitectures: ["arm64"], modelSizeBytes: 900_000_000_000_000, estimatedMemoryBytes: 900_000_000_000_000)
        try dir.write(try manifestJSON(huge), to: "catalog/huge/archon-model.json")
        let root = dir.url.appendingPathComponent("catalog").path
        let unfiltered = try cli(["search", "--offline", "--local-path", root])
        #expect(unfiltered.stdout.contains("local://huge"))
        let compatible = try cli(["search", "--offline", "--compatible-only", "--local-path", root])
        #expect(compatible.status == 0)
        #expect(!compatible.stdout.contains("local://huge"))
    }

    @Test("catalog-lint --limit bounds the number of linted descriptors")
    func catalogLintLimit() throws {
        let dir = try TemporaryDirectory()
        try catalog(dir)
        let result = try cli(["catalog-lint", "--local-path", dir.url.appendingPathComponent("catalog").path, "--limit", "1", "--json"])
        #expect(result.status == 0)
        #expect(try jsonObject(result.stdout)["descriptors"] as? Int == 1)
    }

    // MARK: prep-recipe

    @Test("prep-recipe prints gguf->mlx steps and JSON")
    func prepRecipe() throws {
        let text = try cli(["prep-recipe", "--from", "GGUF", "--to", "mlx"])
        #expect(text.status == 0)
        #expect(text.stdout.contains("recipe: gguf -> mlx"))
        #expect(text.stdout.contains("step 1: "))
        let object = try jsonObject(try cli(["prep-recipe", "--from", "gguf", "--to", "mlx", "--json"]).stdout)
        #expect(object["target"] as? String == "mlx")
        #expect(object["sources"] as? [String] == ["gguf"])
        #expect((object["steps"] as? [String])?.isEmpty == false)
        #expect(object["family"] == nil)
    }

    @Test("prep-recipe normalizes core-ai and adds a family prelude for known families")
    func prepRecipeFamily() throws {
        let object = try jsonObject(try cli(["prep-recipe", "--from", "safetensors", "--to", "Core-AI", "--family", "Qwen", "--json"]).stdout)
        #expect(object["target"] as? String == "coreAI")
        #expect(object["family"] as? String == "Qwen")
        #expect((object["steps"] as? [String])?.first?.contains("Qwen-family") == true)
    }

    @Test("prep-recipe fails closed for unknown formats, runtimes, families and runnable sources")
    func prepRecipeErrors() throws {
        let from = try cli(["prep-recipe", "--from", "onnx", "--to", "mlx"])
        #expect(from.status == 64)
        #expect(from.stderr.contains("Unknown --from format onnx"))
        let to = try cli(["prep-recipe", "--from", "gguf", "--to", "llama"])
        #expect(to.status == 64)
        #expect(to.stderr.contains("Unknown --to runtime llama"))
        let family = try cli(["prep-recipe", "--from", "gguf", "--to", "mlx", "--family", "nosuchfamily"])
        #expect(family.status != 0)
        #expect(family.stdout.isEmpty)
        let runnable = try cli(["prep-recipe", "--from", "mlx", "--to", "mlx"])
        #expect(runnable.status != 0)
        #expect(runnable.stdout.isEmpty)
    }

    // MARK: convert (exporter mocked)

    private func fakeUV(_ dir: TemporaryDirectory, script: String) throws -> String {
        let bin = dir.url.appendingPathComponent("bin")
        let uv = try dir.write("#!/bin/sh\n" + script, to: "bin/uv")
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: uv.path)
        return bin.path + ":/usr/bin:/bin"
    }

    @Test("convert fails with guidance when the developer-side uv tool is absent")
    func convertWithoutUV() throws {
        let dir = try TemporaryDirectory()
        let result = try cli(["convert", "qwen", "--coreai-models", dir.url.path], env: ["PATH": dir.url.appendingPathComponent("empty").path])
        #expect(result.status == 64)
        #expect(result.stderr.contains("requires the developer-side 'uv' tool"))
    }

    @Test("convert validates its directory, destination, and context-length inputs before exporting")
    func convertInputValidation() throws {
        let dir = try TemporaryDirectory()
        let path = try fakeUV(dir, script: "echo should-not-run > \"$PWD/ran\"; exit 0\n")
        let notDir = try cli(["convert", "qwen", "--coreai-models", dir.url.appendingPathComponent("missing").path], env: ["PATH": path])
        #expect(notDir.status == 64)
        #expect(notDir.stderr.contains("is not an existing directory"))

        let existing = try dir.write("x", to: "taken.aimodel")
        let exists = try cli(["convert", "qwen", "--coreai-models", dir.url.path, "--output", existing.path], env: ["PATH": path])
        #expect(exists.status == 64)
        #expect(exists.stderr.contains("Destination already exists"))

        let zero = try cli(["convert", "qwen", "--coreai-models", dir.url.path, "--output", dir.url.appendingPathComponent("o.aimodel").path, "--max-context-length", "0"], env: ["PATH": path])
        #expect(zero.status == 64)
        #expect(zero.stderr.contains("--max-context-length must be greater than zero."))
        #expect(!FileManager.default.fileExists(atPath: dir.url.appendingPathComponent("ran").path))
        let leftovers = try FileManager.default.contentsOfDirectory(atPath: dir.url.path).filter { $0.hasPrefix(".archon-convert-") }
        #expect(leftovers.isEmpty, "scratch directories must be cleaned up")
    }

    @Test("convert surfaces exporter failure output and cleans up scratch state")
    func convertExporterFailure() throws {
        let dir = try TemporaryDirectory()
        let path = try fakeUV(dir, script: "echo 'exporter exploded' >&2; exit 3\n")
        let destination = dir.url.appendingPathComponent("out.aimodel")
        let result = try cli(["convert", "qwen", "--coreai-models", dir.url.path, "--output", destination.path], env: ["PATH": path])
        #expect(result.status == 64)
        #expect(result.stderr.contains("Apple Core AI conversion failed: exporter exploded"))
        #expect(!FileManager.default.fileExists(atPath: destination.path))
        #expect(try FileManager.default.contentsOfDirectory(atPath: dir.url.path).filter { $0.hasPrefix(".archon-convert-") }.isEmpty)
    }

    @Test("convert passes the documented exporter arguments and moves the produced .aimodel into place")
    func convertSuccess() throws {
        let dir = try TemporaryDirectory()
        let argsLog = dir.url.appendingPathComponent("args.txt")
        // Fake exporter: record argv, then create <output-dir>/<output-name>.aimodel.
        let path = try fakeUV(dir, script: """
        printf '%s\\n' "$@" > '\(argsLog.path)'
        out=''; name=''
        while [ $# -gt 0 ]; do
          case "$1" in --output-dir) out="$2"; shift;; --output-name) name="$2"; shift;; esac
          shift
        done
        mkdir -p "$out/$name.aimodel" && echo weights > "$out/$name.aimodel/model.bin"
        """)
        let destination = dir.url.appendingPathComponent("final.aimodel")
        let result = try cli(["convert", "org/model", "--coreai-models", dir.url.path, "--output", destination.path, "--platform", "iOS", "--compression", "int4", "--max-context-length", "2048"], env: ["PATH": path])
        #expect(result.status == 0, "\(result.stderr)")
        #expect(result.stdout.contains("converted: \(destination.path)"))
        #expect(!result.stdout.contains("status: Experimental"))
        #expect(FileManager.default.fileExists(atPath: destination.appendingPathComponent("model.bin").path))
        let args = try String(contentsOf: argsLog, encoding: .utf8).split(separator: "\n").map(String.init)
        #expect(Array(args.prefix(5)) == ["run", "coreai.llm.export", "org/model", "--platform", "iOS"])
        #expect(args.contains("--output-name") && args.contains("final"))
        #expect(args.suffix(4) == ["--compression", "int4", "--max-context-length", "2048"])
        #expect(try FileManager.default.contentsOfDirectory(atPath: dir.url.path).filter { $0.hasPrefix(".archon-convert-") }.isEmpty)
    }

    // MARK: benchmark (pre-runtime contract only)

    @Test("benchmark rejects manifests without artifactPath, escaping paths, and missing artifacts before preparing any runtime")
    func benchmarkPreconditions() throws {
        let dir = try TemporaryDirectory()
        let noPath = try dir.write(try manifestJSON(Self.mlx), to: "a/archon-model.json")
        let missingPath = try cli(["benchmark", noPath.path])
        #expect(missingPath.status == 64)
        #expect(missingPath.stderr.contains("Pass --artifact when the manifest does not declare artifactPath."))

        let escaping = ArchonModelManifest(modelID: "e", modelName: "E", runtime: .mlx, format: .mlx, artifactPath: "../outside")
        let escapePath = try dir.write(try manifestJSON(escaping), to: "b/archon-model.json")
        let escaped = try cli(["benchmark", escapePath.path])
        #expect(escaped.status == 64)
        #expect(escaped.stderr.contains("The manifest artifactPath escapes the manifest directory."))

        let absent = try cli(["benchmark", noPath.path, "--artifact", dir.url.appendingPathComponent("nope").path])
        #expect(absent.status == 64)
        #expect(absent.stderr.contains("Artifact does not exist"))
    }
}
#endif
