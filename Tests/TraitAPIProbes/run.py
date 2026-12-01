#!/usr/bin/env python3
"""Compile isolated T0 signatures with the selected Xcode; no SwiftPM resolution."""

import argparse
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


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--require-swift", help="Require this compiler version prefix, e.g. 6.2")
    args = parser.parse_args()
    root = Path(__file__).resolve().parent
    swiftc = run(["xcrun", "--find", "swiftc"]).stdout.strip()
    version = run([swiftc, "--version"]).stdout.strip()
    print(version, flush=True)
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
                  "-package-name", "RundownTraitAPIProbes",
                  "-module-cache-path", str(output / "cache"),
                  "-target", f"{platform.machine()}-apple-macosx15.0", "-I", str(output)]
        testing = ["-F", str(frameworks)]
        for module, source, extra in [("TraitProbeCore", "Core.swift", []),
                                      ("TraitProbeIntegration", "Integration.swift", testing)]:
            run(common + extra + ["-parse-as-library", "-emit-module", "-emit-object",
                                  "-module-name", module, str(root / source),
                                  "-emit-module-path", str(output / f"{module}.swiftmodule"),
                                  "-o", str(output / f"{module}.o")])
            print(f"PASS: {module} compiles", flush=True)
        executable = output / "client"
        run(common + testing + ["-parse-as-library", str(root / "Client.swift"),
                                str(output / "TraitProbeCore.o"), str(output / "TraitProbeIntegration.o"),
                                "-Xlinker", "-rpath", "-Xlinker", str(frameworks),
                                "-o", str(executable)])
        print(run([str(executable)]).stdout.strip(), flush=True)
        for source in sorted((root / "Negative").glob("*.swift")):
            expected = [(number, line.split("// expected-error: ", 1)[1])
                        for number, line in enumerate(source.read_text().splitlines(), 1)
                        if "// expected-error: " in line]
            if not expected:
                raise SystemExit(f"No expected diagnostic in {source}")
            result = run(common + testing + ["-typecheck", str(source)], expect_success=False)
            diagnostics = re.findall(r"^" + re.escape(str(source)) + r":(\d+):\d+: error: (.*)$",
                                     result.stdout, re.MULTILINE)
            if result.returncode == 0 or len(diagnostics) != len(expected):
                raise SystemExit(f"Unexpected diagnostic count for {source.name}:\n{result.stdout}")
            for number, pattern in expected:
                if not any(int(line) == number and re.search(pattern, message)
                           for line, message in diagnostics):
                    raise SystemExit(f"Missing expected diagnostic at {source.name}:{number}:\n{result.stdout}")
            print(f"PASS: {source.name} rejects the unsupported composition", flush=True)


if __name__ == "__main__":
    main()
