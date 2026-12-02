# Trait API probes

Signatures, a lifecycle reference model, and optional real-DSL compile checks for T0 in [the traits roadmap](../../TRAITS_PLAN.md). The roadmap selects names and shapes from this fixture for later implementation. These files are not Rundown's public API and do not implement trait execution in Rundown. They compile against the selected Xcode's installed Swift Testing module, with Swift 6 language mode, warnings treated as errors, and the package's macOS 15 deployment minimum.

Run from the repository root:

```sh
python3 Tests/TraitAPIProbes/run.py
```

To check a particular installed Xcode/compiler combination:

```sh
DEVELOPER_DIR=/Applications/Xcode_26.0.1.app/Contents/Developer \
  python3 Tests/TraitAPIProbes/run.py --require-swift 6.2
```

`--require-swift` checks the actual compiler version. Swift 6 language mode on a newer compiler is not Swift 6.2 baseline validation. The existing CI matrix runs these probes before resolving SwiftSyntax, using its selected Swift 6.2, 6.3, and 6.4 toolchains. Local execution needs Xcode and Python 3; it does not download dependencies, resolve packages, or modify Git state. Build artifacts and the module cache are created in a temporary directory and removed on exit.

The runner resolves both the compiler and macOS SDK through `xcrun --sdk macosx`, respecting `DEVELOPER_DIR`, and passes `-sdk` to every compiler invocation. It prints the SDK path alongside the compiler version. This avoids relying on implicit SDK discovery when invoking `swiftc` directly.

For the additional checks against real Rundown entry points, use an existing macro executable:

```sh
python3 Tests/TraitAPIProbes/run.py --require-swift 6.4 \
  --rundown-macro-plugin .build/arm64-apple-macosx/debug/RundownMacros-tool
```

This emits the unchanged Rundown sources, four standard Swift Testing adapter files, and a temporary conformance bridge into the probe's scratch directory. It then typechecks external clients against them. Xcode's Testing macro plugin is also used; the compiler's nested subprocess sandbox is disabled for these optional compilations while outer execution permissions still apply. No production files, package dependencies, or CI configuration are edited. Experimental `@Spec` registration is not included in this syntax check.

Alternatively, `--rundown-modules <path>` accepts an existing `Modules` directory containing a Rundown module built with the selected compiler. Incompatible cached modules fail explicitly; they are not treated as successful validation. The existing CI step runs the standalone signatures/model by default, without either optional real-DSL flag.

## Probe structure

| File/module | Purpose |
| --- | --- |
| `Core.swift` / `TraitProbeCore` | Testing-independent conditions, metadata, applicability, inheritance, context descriptors, and four scope capabilities; native factory/body overloads |
| `Lifecycle.swift` / `TraitProbeCore` | Sequential executable reference model for gates, scopes, peer/example hooks, fixtures, and local disabling |
| `Integration.swift` / `TraitProbeIntegration` | Direct `Testing.ConditionTrait` conformance; user-owned traits conforming to both frameworks; a shared task-local scope helper |
| `Client.swift` / external executable | Consumes both modules; checks inferred overloads, scope behavior, the model, and all-or-nothing erased-trait conversion |
| `Negative/` | Separately compiled invalid clients; each must fail at its annotated line with the expected diagnostic pattern |
| `DSLIntegration.swift`, `DSLClient.swift`, `DSLNegative/` | Optional temporary bridge and external clients exercising unchanged real DSL/standard host entry points; two additional expected compiler failures |

The core module is compiled without a Testing framework search path. The integration and client modules use the real installed Testing module. Only core and integration share an explicit package name, checking the intended same-package conformance arrangement; the executable and negative clients compile without that package identity, verifying public access from outside the package. The standalone mode needs no macro plugins: source locations are explicit, and the task-local binding uses its storage API directly.

## Evidence from the initial local run

Swift 6.4.2 passed the initial positive/runtime probes and all six initial expected-failure probes on December 1, 2026. The second T0 task extends the fixture with the selected context/applicability signatures and a seventh negative client; the extended positive/runtime probes and all seven negative clients pass locally as well. Swift 6.2 and 6.3 were not installed locally; their CI results remain pending.

On December 2, the completed T0 fixture passed the extended executable, seven standalone expected-failure cases, the real-DSL typecheck, and both real-DSL expected-failure cases on Swift 6.4.2. The source availability audit below is separate evidence from actual Swift 6.2 compiler execution, which remains pending.

The subsequent Swift 6.2 CI attempt failed before compiling the core module with `unable to load standard library for target 'arm64-apple-macosx15.0'`. Its command omitted `-sdk`. The runner now supplies the selected macOS SDK explicitly; Swift 6.2 validation still requires a CI rerun with that fix.

| Question | Observed result on Swift 6.4.2 |
| --- | --- |
| Can a concrete Testing condition conform directly in the integration module? | Yes; the existing `evaluate()` satisfies the async witness without a wrapper or `@retroactive` annotation |
| Can mixed native/imported conditions dispatch through `[any Trait]`? | Yes, via a checked cast to the condition capability |
| Can a synchronous capability also support async traversal? | Yes; a default async `evaluate()` delegates to a distinctly named synchronous witness |
| Can one custom type satisfy Testing and Rundown-style requirements? | Yes, for both conditions and scopes; a separate metadata accessor avoids colliding with Testing's comments |
| Can a shared scope helper keep its task-local binding through suspension? | Yes, using the native scope existential; the binding is restored afterward |
| Can sync and async main-actor scope existentials retain actor-local non-Sendable values? | Yes; the positive client captures and mutates one actor-confined value through both continuation types |
| Does body overload inference reject async-only traits in sync examples? | No; the trait parameter is still `any Trait`. A sync body selects the sync body overload even with an imported async-only condition. Rundown must validate selected capabilities before setup |
| Do async-only conditions expose the synchronous capability? | No; compile-time use through the sync-only entry point is rejected |
| Can a synchronous scope wrap an async continuation? | No; the negative client is rejected |
| Can a main-actor callback lose its isolation, or a sync main-actor scope be called off actor? | No; both negative clients are rejected in Swift 6 mode |
| Does a Testing-only custom shorthand become available in a Rundown context? | No; `.requiresService` fails while `Testing.ConditionTrait.requiresService` is directly usable |
| Does `any Testing.TestTrait` statically satisfy the independent trait protocol? | No, even if its runtime value might be a supported concrete type |
| Can the context retain original values and attachment provenance without exposing the runtime tree? | Yes; external clients inspect read-only descriptor/attachment arrays and cast the original trait value |
| Can repeated names and repeated hook invocations have distinct identities? | Yes; synthetic descriptors use run/structural identity and combine hook/served-element identity for invocations |
| Can optional target restrictions preserve legacy marker conformances? | Yes; an unrestricted legacy `ExampleTrait` stays accepted, while a hook-only condition exposes an explicit target set |
| Can `GroupTrait.isRecursive` coexist with `Testing.SuiteTrait.isRecursive`? | Yes, including Testing's default witness, provided the native protocol does not add a competing default. Without native conformance a trait is already nonrecursive |
| Can a scope's context-aware opt-out coexist with Testing's provider APIs? | Yes; `ScopeTrait.providesScope(for:)` selects default local/group/inherited-example boundaries independently of Testing's provider methods |
| Can an external client mutate a context field? | No; the seventh negative client must fail even with an `inout` context |

The second T0 task selects these capability names, separate sync/async and main-actor scope protocols, optional `TraitApplicability`, `GroupTrait` inheritance, the read-only descriptor/context shape, and `traitMetadata` conversion. Descriptor construction helpers in this fixture are explicitly fixture-only; runtime-created contexts will not require public initializers. Tags/bugs, final native factory details, production trait resolution, and production lifecycle integration remain later work.

## Lifecycle model results

`Lifecycle.swift` asserts a full nested trace: root gate/scope/setup; nested-group gate/scope/parent peer hooks; example gate/scope; inherited around/setup; fixture/body/cleanup; and then scope/peer/group unwinding. The executable prints that trace after verifying it. Running the same tree again reevaluates every gate; reusing one gate value at two group attachments evaluates both attachments independently.

Additional scenarios verify:

- Disabled group/example gates precede parent peer hooks and prevent that target's setup/fixture work. Active ancestor cleanup and unrelated siblings still run.
- Multiple conditions short-circuit. Exclusion/unfocused selection prevents evaluation, and disabling a focused target does not fall back to unfocused siblings.
- Hook gates run per invocation. Setup and cleanup can be independently omitted, and disabled `aroundEach`/`aroundEachPeer` wrappers still pass execution inward. An enabled around hook evaluates its gate once for both halves.
- Sync-mode preflight rejects an imported async-only condition on selected cleanup before any user gate or setup runs. It does not try to evaluate conditions to hide incompatibilities inside dynamically disabled groups.
- Gate, scope-entry, body, and scope-exit failures preserve the cleanup that was entered and allow siblings to run under the model's record-and-continue policy.

This is a reference model, not a test of new behavior in `NodeTraversal`. Its async driver models synchronous condition dispatch/preflight but does not adapt synchronous scope continuations; the separate typed scope probes cover those callback contracts. It does not cover real host cancellation, hook-body skip policies, reporter issue metadata, concurrent discovery, or complete inherited-trait resolution. T1/T2/T4 still require those production integration checks. The model's local failure trace is not a promise of host-level issue counts.

## Real DSL results

The optional mode confirms that the existing global `describe`/`it`/hook result builders accept direct Testing condition values and native-style factories for both sync and async bodies. It also checks `MainActorSuite` with actor-confined non-Sendable captures, standard `SwiftTestingSuite` and `MainActorSwiftTestingSuite` sync/async `spec` overloads, qualified custom Testing factories, and a shared scope helper used from `aroundEach`.

Only the temporary bridge declares the production-marker conformances and native factory carriers needed to typecheck those examples. The real runner still has no new trait engine, so the clients are not executed and their compilation does not claim that condition/scope traits already affect production execution. Existing builder phase rules, including placing `aroundEach` before `beforeEach`, remain intact. Native contextual shorthand works; Testing-only custom shorthand and raw erased Testing traits are rejected in the actual DSL as well as the minimal fixture.

## Erased-trait conversion decision

Concrete supported values remain transparent. An existing `any Testing.Trait`/`any Testing.TestTrait` value needs a checked conversion because the existential does not statically promise native conformance. Keep that conversion at an explicit integration boundary rather than adding broad Testing-trait overloads to every DSL entry point.

The probe's `checkedTraits` accepts `[any Testing.Trait]` and either returns the entire native array or throws `UnsupportedTestingTraits`, carrying all unsupported indices and qualified type names. It preserves order, duplicates, and original values; it never calls `prepare(for:)`, evaluates a condition, or silently filters unsupported entries. An executable condition that traps if evaluated verifies the no-evaluation rule. Successful conversion still requires the normal native applicability/execution-mode preflight; it does not make an imported condition synchronous. Final public helper/error spelling belongs to integration implementation.

## Swift Testing availability audit

Reviewed December 2 against release-tagged source, rather than assuming that every API in the newer local checkout exists at the minimum toolchain. Keep the Swift 6.2 baseline and existing platform minimums.

| Surface | Source evidence / implementation consequence |
| --- | --- |
| `ConditionTrait.evaluate()`, comments, source location, recursion and factories | Present in the [Swift 6.2 release source](https://raw.githubusercontent.com/swiftlang/swift-testing/swift-6.2-RELEASE/Sources/Testing/Traits/ConditionTrait.swift); evaluation is public, async-only, and uncached |
| `Trait`, `TestTrait`, `SuiteTrait`, `TestScoping` and provider defaults | Present in the [6.2 trait source](https://raw.githubusercontent.com/swiftlang/swift-testing/swift-6.2-RELEASE/Sources/Testing/Traits/Trait.swift); scope/provider APIs are documented as introduced in Swift 6.1 |
| Comment text conversion | `Comment.rawValue` is public in the [6.2 source](https://raw.githubusercontent.com/swiftlang/swift-testing/swift-6.2-RELEASE/Sources/Testing/Traits/Comment.swift) |
| Reading a Testing source path | [6.2 exposes `_filePath`](https://raw.githubusercontent.com/swiftlang/swift-testing/swift-6.2-RELEASE/Sources/Testing/SourceAttribution/SourceLocation.swift); [6.3 introduces `filePath` and deprecates the alias](https://raw.githubusercontent.com/swiftlang/swift-testing/swift-6.3-RELEASE/Sources/Testing/SourceAttribution/SourceLocation.swift). The probe now branches on `compiler(>=6.3)`; T3 must retain that compatibility conversion |
| Constructing a Testing source location | The `filePath:` initializer label already exists in 6.2; only the getter spelling needs the branch |
| Issue transformation | Public `handleIssue(_:)` exists in [6.2](https://raw.githubusercontent.com/swiftlang/swift-testing/swift-6.2-RELEASE/Sources/Testing/Traits/IssueHandlingTrait.swift). Context-free `provideScope(performing:)` is internal; richer issue integration stays in T6 |
| Time limits | Public `timeLimit: Swift.Duration` exists in [6.2](https://raw.githubusercontent.com/swiftlang/swift-testing/swift-6.2-RELEASE/Sources/Testing/Traits/TimeLimitTrait.swift); native cancellation/cleanup semantics still belong to T6 |
| Excluded assumptions | Do not use SPI `ConditionTrait.isConstant`, private condition representation, manufactured `Test` values, experimental discovery APIs as a core requirement, or the newer checkout's Swift-6.5 `TaskLocalTrait` |

The source-path branch assumes the Testing module bundled with the supported toolchain; arbitrary combinations of a newer compiler and an independently substituted older Testing module are not validated. Source inspection establishes the API design route, not a Swift 6.2 compile pass. Additional tag/bug/attachment policies still need their own availability checks when those features are implemented.

## Remaining validation

Run the completed standalone fixture on Swift 6.2 (and the optional DSL mode against a matching build/macro executable) before treating baseline behavior as verified. The default CI step is configured for the standalone part; these changes have not produced a new CI result here. All T0 design/probe tasks have local evidence on Swift 6.4.2, with release-source availability evidence for the minimum API route. Production implementation, reporter regressions, cancellation/concurrency, and experimental discovery ownership remain T1 and later work. No production source or package/CI configuration changes were made in this T0 continuation.
