#!/usr/bin/env python3
"""Check public API compatibility and expected compiler errors against a built package."""

import argparse
import json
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
    sources = sorted(sources)
    if not sources:
        raise SystemExit("No compile-failure fixtures found")
    diagnostic_count = 0

    for source in sources:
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
        diagnostic_count += len(expected)
        print(f"PASS: {source.name} rejects the unsupported API usage", flush=True)
    print(f"PASS: {len(sources)} invalid clients ({diagnostic_count} expected diagnostics)", flush=True)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--build-path", type=Path, required=True,
                        help="Built package products directory, as printed by swift build --show-bin-path")
    parser.add_argument("--require-swift", help="Require this compiler version prefix, e.g. 6.2")
    args = parser.parse_args()
    root = Path(__file__).resolve().parent
    build_path = args.build_path.resolve()
    modules = next((directory for directory in (build_path / "Modules", build_path)
                    if all((directory / f"{name}.swiftmodule").exists()
                           for name in ("Rundown", "RundownSwiftTesting"))), None)
    if modules is None:
        raise SystemExit(f"Build Rundown and RundownSwiftTesting before running these checks: {build_path}")
    plugin = next((directory / name
                   for directory in (build_path, modules, build_path.parent)
                   for name in ("RundownMacros-tool", "RundownMacros")
                   if (directory / name).is_file()), None)
    if plugin is None:
        raise SystemExit(f"Rundown macro executable not found beside built products: {build_path}")
    swiftc = Path(run(["xcrun", "--sdk", "macosx", "--find", "swiftc"]).stdout.strip())
    sdk = Path(run(["xcrun", "--sdk", "macosx", "--show-sdk-path"]).stdout.strip())
    version = run([str(swiftc), "--version"]).stdout.strip()

    print(version, flush=True)
    print(f"SDK: {sdk}", flush=True)
    print(f"Modules: {modules}", flush=True)
    if args.require_swift and not re.search(r"Swift version " + re.escape(args.require_swift) + r"(?:\.|\s)", version):
        raise SystemExit(f"Expected Swift {args.require_swift}; refusing to claim baseline coverage")
    if not sdk.is_dir():
        raise SystemExit(f"macOS SDK not found at {sdk}")
    platform_developer = sdk.parent.parent
    frameworks = platform_developer / "Library/Frameworks"
    if not (frameworks / "Testing.framework").is_dir():
        raise SystemExit(f"Testing.framework not found in {frameworks}")

    with tempfile.TemporaryDirectory(prefix="rundown-api-compatibility-") as temporary:
        common = [str(swiftc), "-swift-version", "6", "-warnings-as-errors",
                  "-sdk", str(sdk), "-target", f"{platform.machine()}-apple-macosx15.0",
                  "-module-cache-path", str(Path(temporary) / "cache"),
                  "-I", str(modules), "-F", str(frameworks),
                  "-I", str(platform_developer / "usr/lib"),
                  "-plugin-path", str(swiftc.parent.parent / "lib/swift/host/plugins/testing"),
                  "-load-plugin-executable", f"{plugin}#RundownMacros",
                  "-disable-sandbox"]
        # No package identity or testable imports: clients see only the public API.
        core_client = str(root / "CoreOnlyClient.swift")
        run(common + ["-typecheck", core_client])
        dependencies = json.loads(run(common + ["-scan-dependencies", "-module-name", "CoreOnlyClient",
                                                core_client]).stdout)
        module_names = {name for module in dependencies["modules"] for kind, name in module.items()
                        if kind in ("swift", "swiftPrebuiltExternal", "clang") and isinstance(name, str)}
        if "Rundown" not in module_names or module_names & {"Testing", "RundownSwiftTesting"}:
            raise SystemExit(f"Unexpected core-only client dependencies: {sorted(module_names)}")
        print("PASS: core-only public API and dependency isolation", flush=True)
        run(common + ["-typecheck", str(root / "SwiftTestingClient.swift")])
        print("PASS: Swift Testing public API and factory lookup", flush=True)
        check_negatives((root / "Negative").glob("*.swift"), common)


if __name__ == "__main__":
    main()
