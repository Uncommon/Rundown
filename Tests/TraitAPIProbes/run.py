#!/usr/bin/env python3
"""Check trait APIs and condition evaluation with the selected Xcode; no SwiftPM resolution."""

import argparse
import json
import os
from pathlib import Path
import platform
import re
import subprocess
import tempfile


def run(arguments, *, expect_success=True):
    result = subprocess.run(arguments, text=True, stdout=subprocess.PIPE, stderr=subprocess.STDOUT)
    if expect_success and result.returncode:
        raise SystemExit(f"Command failed: {arguments!r}\n{result.stdout}")
    return result


def check_negatives(sources, compiler_arguments):
    for source in sorted(sources):
        expected = [(number, line.split("// expected-error: ", 1)[1])
                    for number, line in enumerate(source.read_text().splitlines(), 1)
                    if "// expected-error: " in line]
        if not expected:
            raise SystemExit(f"No expected diagnostic in {source}")
        result = run(compiler_arguments + ["-typecheck", str(source)], expect_success=False)
        diagnostics = re.findall(r"^" + re.escape(str(source)) + r":(\d+):\d+: error: (.*)$",
                                 result.stdout, re.MULTILINE)
        if result.returncode == 0 or len(diagnostics) != len(expected):
            raise SystemExit(f"Unexpected diagnostic count for {source.name}:\n{result.stdout}")
        for number, pattern in expected:
            if not any(int(line) == number and re.search(pattern, message)
                       for line, message in diagnostics):
                raise SystemExit(f"Missing expected diagnostic at {source.name}:{number}:\n{result.stdout}")
        print(f"PASS: {source.parent.name}/{source.name} rejects the unsupported composition", flush=True)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--require-swift", help="Require this compiler version prefix, e.g. 6.2")
    parser.add_argument("--rundown-modules", type=Path,
                        help="Also typecheck real DSL probes against this existing Rundown Modules directory")
    parser.add_argument("--rundown-macro-plugin", type=Path,
                        help="Also check real DSL probes, freshly emitting unchanged Rundown sources with this existing macro executable")
    args = parser.parse_args()
    root = Path(__file__).resolve().parent
    swiftc = run(["xcrun", "--sdk", "macosx", "--find", "swiftc"]).stdout.strip()
    sdk = Path(run(["xcrun", "--sdk", "macosx", "--show-sdk-path"]).stdout.strip())
    if not sdk.is_dir():
        raise SystemExit(f"macOS SDK not found at {sdk}")
    version = run([swiftc, "--version"]).stdout.strip()
    print(version, flush=True)
    print(f"SDK: {sdk}", flush=True)
    if args.require_swift and not re.search(r"Swift version " + re.escape(args.require_swift) + r"(?:\.|\s)", version):
        raise SystemExit(f"Expected Swift {args.require_swift}; refusing to claim baseline coverage")
    developer = Path(run(["xcode-select", "-p"]).stdout.strip())
    developer = Path(os.environ.get("DEVELOPER_DIR", developer))
    frameworks = developer / "Platforms/MacOSX.platform/Developer/Library/Frameworks"
    if not (frameworks / "Testing.framework").exists():
        raise SystemExit(f"Testing.framework not found in {frameworks}")
    with tempfile.TemporaryDirectory(prefix="rundown-trait-api-") as temporary:
        output = Path(temporary)
        common = [swiftc, "-swift-version", "6", "-warnings-as-errors",
                  "-sdk", str(sdk),
                  "-module-cache-path", str(output / "cache"),
                  "-target", f"{platform.machine()}-apple-macosx15.0", "-I", str(output)]
        testing = ["-F", str(frameworks)]
        # Use the actual retained API declarations, not a shadow protocol hierarchy.
        production = root.parents[1] / "Sources/Rundown"
        core_sources = [production / name for name in
                        ("Trait.swift", "DeclarationLocation.swift", "TraitMetadata.swift", "Traits/SpecTag.swift", "Traits/ConditionTraits.swift", "Traits/Conditions.swift")]
        core_sources += [root / name for name in ("Core.swift", "ScopeSignatures.swift")]
        for module, sources, extra in [("TraitProbeCore", core_sources, []),
                                       ("TraitProbeIntegration", [root / "Integration.swift"], testing)]:
            run(common + ["-package-name", "RundownTraitAPIProbes"] + extra +
                ["-parse-as-library", "-whole-module-optimization", "-emit-module", "-emit-object",
                 "-module-name", module] + [str(source) for source in sources] +
                ["-emit-module-path", str(output / f"{module}.swiftmodule"),
                 "-o", str(output / f"{module}.o")])
            print(f"PASS: {module} compiles", flush=True)
        executable = output / "client"
        run(common + testing + ["-parse-as-library", str(root / "Client.swift"),
                                str(output / "TraitProbeCore.o"), str(output / "TraitProbeIntegration.o"),
                                "-Xlinker", "-rpath", "-Xlinker", str(frameworks),
                                "-o", str(executable)])
        print(run([str(executable)]).stdout.strip(), flush=True)
        check_negatives((root / "Negative").glob("*.swift"), common + testing)
        if args.rundown_modules or args.rundown_macro_plugin:
            actual = common + testing + ["-disable-sandbox",
                                         "-I", str(developer / "Platforms/MacOSX.platform/Developer/usr/lib"),
                                         "-plugin-path", str(Path(swiftc).parent.parent / "lib/swift/host/plugins/testing")]
            if args.rundown_macro_plugin:
                plugin = args.rundown_macro_plugin.resolve()
                if not plugin.is_file():
                    raise SystemExit(f"No existing macro executable at {plugin}")
                # Outer execution permissions still apply. Avoid nesting the
                # compiler's optional subprocess sandbox inside that sandbox.
                run(actual + ["-package-name", "rundown", "-parse-as-library",
                              "-emit-module", "-module-name", "Rundown",
                              "-load-plugin-executable", f"{plugin}#RundownMacros"] +
                    [str(source) for source in sorted((root.parents[1] / "Sources/Rundown").rglob("*.swift"))] +
                    ["-emit-module-path", str(output / "Rundown.swiftmodule")])
            else:
                modules = args.rundown_modules.resolve()
                if not (modules / "Rundown.swiftmodule").exists():
                    raise SystemExit(f"No existing Rundown.swiftmodule in {modules}")
                actual += ["-I", str(modules)]
                plugin = next((directory / name
                               for directory in (modules, modules.parent)
                               for name in ("RundownMacros-tool", "RundownMacros")
                               if (directory / name).is_file()), None)
                if plugin is None:
                    raise SystemExit("Rundown macro executable required beside cached modules for @SpecTag checks")
            actual += ["-load-plugin-executable", f"{plugin}#RundownMacros"]
            # Check the real core before emitting any integration module. Scan
            # transitive dependencies even though Testing is available on -F.
            core_client = str(root / "CoreOnlyClient.swift")
            run(actual + ["-typecheck", core_client])
            dependencies = json.loads(run(actual + ["-scan-dependencies", "-module-name", "CoreOnlyClient",
                                                     core_client]).stdout)
            module_names = {name for module in dependencies["modules"] for kind, name in module.items()
                            if kind in ("swift", "swiftPrebuiltExternal", "clang") and isinstance(name, str)}
            if "Rundown" not in module_names or module_names & {"Testing", "RundownSwiftTesting"}:
                raise SystemExit(f"Unexpected core-only client dependencies: {sorted(module_names)}")
            print("PASS: core-only public client has no Testing or RundownSwiftTesting module dependency", flush=True)
            # Emit the standard adapters and production condition conformance.
            # Experimental @Spec registration is outside this syntax check.
            adapter_sources = ["Suite.swift", "MainActorSuite.swift",
                               "SwiftTestingReporter.swift", "AssertionPaths.swift", "ConditionTrait.swift", "Tag.swift"]
            run(actual + ["-package-name", "rundown", "-parse-as-library", "-emit-module",
                          "-module-name", "RundownSwiftTesting"] +
                [str(root.parents[1] / "Sources/RundownSwiftTesting" / file) for file in adapter_sources] +
                ["-emit-module-path", str(output / "RundownSwiftTesting.swiftmodule")])
            run(actual + ["-package-name", "rundown", "-parse-as-library", "-emit-module",
                          "-module-name", "TraitProbeDSLIntegration", str(root / "DSLIntegration.swift"),
                          "-emit-module-path", str(output / "TraitProbeDSLIntegration.swiftmodule")])
            run(actual + ["-typecheck", str(root / "DSLClient.swift")])
            run(actual + ["-typecheck", str(root / "PublicAPIClient.swift")])
            print("PASS: implemented Rundown public capability API from an external client", flush=True)
            check_negatives((root / "DSLNegative").glob("*.swift"), actual)
            print("PASS: real global/main-actor DSL and Swift Testing suite entry points", flush=True)


if __name__ == "__main__":
    main()
