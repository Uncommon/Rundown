# Trait API probes

Compile and interoperability checks for [the traits roadmap](../../TRAITS_PLAN.md). The fixture checks the retained condition/metadata API, direct Swift Testing reuse, factory lookup, and callback isolation. Runtime condition lifecycles are verified in production package tests.

The standalone core compiles `Trait.swift`, `DeclarationLocation.swift`, `TraitMetadata.swift`, `Traits/SpecTag.swift`, `Traits/ConditionTraits.swift`, and `Traits/Conditions.swift` directly from production into `TraitProbeCore`, without a Testing framework search path. There is no duplicate protocol hierarchy or lifecycle runner. Body overload sketches remain fixture-only; condition factories use their production implementations. Applicability, recursive traits, descriptors, attachment/invocation IDs, scope-boundary selection, and erased-trait conversion are omitted.

## Running the checks

Run from the repository root:

```sh
python3 Tests/TraitAPIProbes/run.py
```

To select a compiler and verify its actual version:

```sh
DEVELOPER_DIR=/Applications/Xcode_26.0.1.app/Contents/Developer \
  python3 Tests/TraitAPIProbes/run.py --require-swift 6.2
```

Swift 6 language mode on a newer compiler is not Swift 6.2 baseline validation. The CI matrix runs standalone checks before resolving SwiftSyntax, then production API checks after building the package with each selected compiler/SwiftSyntax pair. The script uses the selected Xcode's installed Testing module, Swift 6 language mode, warnings as errors, and the package's macOS 15 deployment minimum.

The runner resolves the compiler and SDK with `xcrun --sdk macosx`, respecting `DEVELOPER_DIR`, prints both, and passes `-sdk` to every compilation. It creates temporary build/module-cache directories and does not download dependencies, resolve packages, or modify Git state.

For additional checks against the actual DSL and production module, supply an existing macro executable built for the selected compiler:

```sh
python3 Tests/TraitAPIProbes/run.py --require-swift 6.4 \
  --rundown-macro-plugin .build/out/Products/Debug/RundownMacros
```

Alternatively, `--rundown-modules <path>` accepts an existing matching `Modules` directory containing `Rundown.swiftmodule`. The matching macro executable must be in that directory or its parent for the client `@SpecTag` declarations. Incompatible cached modules fail explicitly. Artifact locations vary with SwiftPM/toolchain versions.

The optional mode emits the full current Rundown sources when a macro executable is supplied, the four standard Swift Testing adapter files plus the production `ConditionTrait.swift` and `Tag.swift` conformances, and a temporary bridge for the shared fixture value into its scratch directory. It checks clients with no testable import or package access, using Xcode's Testing macro plugin. The compiler's nested subprocess sandbox is disabled for these optional compilations; outer execution permissions still apply. Experimental `@Spec` registration is checked separately by package tests and the downstream discovery fixture.

Before emitting the integration module, optional mode also typechecks `CoreOnlyClient.swift` and scans its compiler-reported module dependencies. The graph must include `Rundown` and exclude both `Testing` and `RundownSwiftTesting`, even though the Testing framework is available on the search path. This check runs with either freshly emitted core sources or an existing core module.

## Probe structure

| File/module | Purpose |
| --- | --- |
| Production API files / `TraitProbeCore` | Actual marker, condition protocols/factories, metadata, and source-location declarations |
| `Core.swift` / `TraitProbeCore` | Fixture-only callback aliases and sync/async body overload sketches |
| `ScopeSignatures.swift` / `TraitProbeCore` | Original callback compatibility sketches; no target/context or selection policy |
| `Integration.swift` / `TraitProbeIntegration` | Standalone concrete-conformance feasibility check against `TraitProbeCore`, shared custom condition, and a task-local wrapper helper |
| `Client.swift` / external executable | Native/imported condition dispatch, factory lookup, and callback isolation |
| `Negative/` | Six expected compiler failures for async/sync, callback isolation, erased Testing values, and Testing-only shorthand |
| `DSLIntegration.swift`, `DSLClient.swift`, `DSLNegative/` | Optional temporary bridge, actual global/main-actor/hosted DSL checks, and ten expected diagnostics, including three against production scope callbacks and five rejecting undeclared/string tags |
| `PublicAPIClient.swift` | Optional external client mixing condition factories, imported tags and filters, shared scope helpers, dual Rundown/Testing conformances, and hosted `@Test` usage through the production DSL |
| `CoreOnlyClient.swift` | Optional external client importing only `Rundown`: native groups, custom condition/metadata, all four scope capabilities and read-only context, and plain run entry points; dependency scan rejects Testing/integration modules |

Only core and integration share an explicit package name, verifying same-package concrete conformance. Executable/negative clients have no package identity. The standalone mode needs no macro plugin: source locations are explicit and task-local storage is constructed directly.

## Production lifecycle coverage

Conditions are stable observational predicates. Rundown may evaluate a condition multiple times or concurrently; evaluation count and timing are unspecified. Selection and short-circuiting can leave a condition unevaluated. Counters and traces in tests are instrumentation, not condition setup.

The former `Lifecycle.swift` reference runner was removed after its behavior gained production coverage. The standalone probes now test APIs and interoperability; they do not claim to validate runner execution. Production condition execution is covered by:

| Behavior | Production tests |
| --- | --- |
| Nested condition/peer/each/fixture order, fresh repeated runs, duplicate hook values, combined cleanup failures | `RundownTests/ConditionLifecycleTests.swift` |
| Original values, duplicates, short-circuiting, selection, target paths and pre-lifecycle boundaries | `RundownTests/ConditionResultTests.swift` |
| Stable concurrent results, caller context, repeated runs and cancellation | `RundownTests/ConditionEvaluationTests.swift` |
| Independent hook disabling, around-wrapper pass-through, failures and main-actor execution | `RundownTests/ConditionalHookTests.swift` |
| Local disabled metadata, original errors, attribution and actual XCTest issues | `RundownTests/ConditionReportingTests.swift`, `ConditionReportingXCTests.swift` |
| Selected async-only conditions rejected before predicates/setup, including cleanup and hidden descendants | `ConditionPreflightTests.swift` in both test targets |
| Native hosted reporting, cancellation, concurrent enabled/disabled branches and fixture ownership | `RundownSwiftTestingTests/ConditionReportingTests.swift`, `ConditionalHookTests.swift` |
| Root/case ownership, filtering, repeated runs and function-scope cancellation in experimental discovery | `RundownSwiftTestingTests/DiscoveryConditionTests.swift` (Swift 6.4+) |
| Imported root/group/example gates, synchronous preflight, converted declarations, hook failures and repeated/concurrent runs with independent fixtures | `RundownSwiftTestingTests/ImportedConditionTests.swift` |

The standalone client retains direct evaluation of both enabled and unconditional disabled Swift Testing conditions. Production `RundownSwiftTestingTests/ConditionTraitTests.swift` verifies the concrete async witness, absence of synchronous support, comment/location conversion, both results of synchronous/asynchronous factories, unconditional disabling, original thrown errors, custom factories, and user-owned dual conformers. `ImportedConditionTests.swift` executes imported conditions through plain and hosted runners using their production traversal.

`RundownTests/ScopeExecutionTests.swift` covers initial native scope execution: all four callback flavors, local ordering around complete lifecycles, hook wrapping, task-local context, preflight rejection, and basic error propagation.

It also checks execution through `any ScopeTrait` and rejection of a parent-only conformer before setup. The core-only external client passes an erased parent value through the public DSL.

`RundownTests/ScopeBoundaryTests.swift` verifies scope traits attached to groups enter once around their descendants, repeated attachments retain local declaration order, focus/exclusion prevents scope entry, and all eight hook phases retain their invocation boundaries and actual paths. It shares the recording scope in `ScopeTestSupport.swift` with the initial execution tests.

`ScopeBodyCallTests.swift` checks callback omission/repetition across all four execution flavors, caught violations, concurrent calls, and retry after an inner failure. `ScopeLifecycleTests.swift` checks hook/fixture/body failure cleanup under both reporter policies and traversal modes, plus suspended async-fixture cleanup inside scopes.

`ScopeCompositionTests.swift` checks all four flavors against incompatible scopes and entry/exit failures at roots, groups, examples, and every hook phase. `ScopeConcurrencyTests.swift` covers GCD-local bindings and concurrent/reused async trees with independent task locals and fixtures. Hosted `ScopeCancellationTests.swift` covers suspended scope entry/exit, cleanup scopes, and child cancellation; `ScopeReportingTests.swift` checks actual issue paths and declaration locations.

`DiscoveryScopeTests.swift` covers registered top-level/leaf scopes, filtered case plans, concurrent/reused owners, root failures/cancellation, and empty/disabled roots. `SharedScopeTests.swift` executes a dual-conforming trait and reuses its helper in an around hook; the public client independently typechecks the same pattern. Filtered-case checks use production planning/execution, not IDE automation.

`TagTraitTests.swift` checks imported tag identity, namespace/escaped names, original list order and duplicates, native/imported shorthand and filters, empty calls, mixed-list deduplication, reusable mixed arrays, and unchanged host tags. The external public client typechecks original `Testing.Tag.List` values through the metadata protocol, mixed inner tag lists and filters, and public identity conversion. The core-only client exercises `SpecTagConvertible` arrays without importing Testing.

The final integration checks add concurrent async tree reuse with fresh fixtures and XCTest activity execution with imported tags, actor-confined values, and an unmatched async condition. The downstream platform fixture exercises native/imported/mixed filtering through scopes and fixtures in all four execution flavors. The discovery fixture checks filtered case generation, shared root ownership, and unchanged host tags.

## Compile-time compatibility

Concrete Testing conditions reuse the public `evaluate()` witness without a wrapper, while remaining async-only. Custom conditions can conform to both frameworks, and `traitMetadata` avoids a conflicting second `comments` requirement. Neither the capability protocols nor the runner cache evaluation results.

Fixture body overloads demonstrate that a synchronous body can syntactically accept an async-only trait. Production synchronous run entry now rejects selected async-only conditions before evaluating predicates or entering setup, including cleanup-hook conditions. Synchronous declarations remain usable in an asynchronous run. Qualified Testing-only custom factories work; their shorthand does not automatically become available in a Rundown trait argument. Erased `any Testing.TestTrait` values do not statically guarantee native conformance; a public conversion API remains deferred.

The optional DSL checks use production native factories and the production `Testing.ConditionTrait` conformance directly. The temporary bridge supplies only a marker conformance for the shared fixture value. It checks global and `MainActorDSL` builders and standard `Rundown.Suite`/`Rundown.MainActorSuite` entry points. These clients are typechecked, not executed; native production gate behavior is checked separately in `ConditionResultTests`. The task-local wrapper is called explicitly from `aroundEach`, without attaching a hypothetical scope trait.

The callback sketches retain one conformer implementing all four sync/async and nonisolated/main-actor signatures. Distinct `performingOnMainActor:` labels avoid the overload collision found in the original T1 probe. Positive calls retain actor-confined non-Sendable captures, and negative clients reject async callbacks in sync scopes, erased main-actor isolation, and off-actor calls. Optional checks now also compile all four production scope witnesses with `TraitContext` from an external client and reject those three invalid callback compositions against the actual APIs.

## Swift Testing availability audit

Reviewed December 2 against release-tagged source, rather than assuming that every API in the newer local checkout exists at the minimum toolchain. Keep the Swift 6.2 baseline and existing platform minimums.

| Surface | Source evidence / implementation consequence |
| --- | --- |
| `ConditionTrait.evaluate()`, comments, source location, recursion and factories | Present in the [Swift 6.2 release source](https://raw.githubusercontent.com/swiftlang/swift-testing/swift-6.2-RELEASE/Sources/Testing/Traits/ConditionTrait.swift); evaluation is public, async-only, and uncached |
| `Trait`, `TestTrait`, `SuiteTrait`, `TestScoping` and provider defaults | Present in the [6.2 trait source](https://raw.githubusercontent.com/swiftlang/swift-testing/swift-6.2-RELEASE/Sources/Testing/Traits/Trait.swift); scope/provider APIs are documented as introduced in Swift 6.1 |
| Comment text conversion | `Comment.rawValue` is public in the [6.2 source](https://raw.githubusercontent.com/swiftlang/swift-testing/swift-6.2-RELEASE/Sources/Testing/Traits/Comment.swift) |
| Reading a Testing source path | [6.2 exposes `_filePath`](https://raw.githubusercontent.com/swiftlang/swift-testing/swift-6.2-RELEASE/Sources/Testing/SourceAttribution/SourceLocation.swift); [6.3 introduces `filePath` and deprecates the alias](https://raw.githubusercontent.com/swiftlang/swift-testing/swift-6.3-RELEASE/Sources/Testing/SourceAttribution/SourceLocation.swift). Both the standalone probe and production conformance branch on `compiler(>=6.3)` |
| Constructing a Testing source location | The `filePath:` initializer label already exists in 6.2; only the getter spelling needs the branch |
| Tags and identity conversion | Public `Tag.codingKey` and mutable `Tag.List.tags` are present in the [6.2 tag source](https://github.com/swiftlang/swift-testing/blob/3fdabe5392108d874abae1c1e58e1328ab46f681/Sources/Testing/Traits/Tags/Tag.swift) and [list source](https://github.com/swiftlang/swift-testing/blob/3fdabe5392108d874abae1c1e58e1328ab46f681/Sources/Testing/Traits/Tags/Tag.List.swift), also checked at the 6.3 release tag. Coding-key availability is below every package deployment minimum, so no runtime guard is needed. Conversion removes the serialized static-member prefix, preserving nested names without SPI or display-text parsing |
| Issue transformation | Public `handleIssue(_:)` exists in [6.2](https://raw.githubusercontent.com/swiftlang/swift-testing/swift-6.2-RELEASE/Sources/Testing/Traits/IssueHandlingTrait.swift). Context-free `provideScope(performing:)` is internal; T6 retains current hosted handling and defers a native policy |
| Time limits | Public `timeLimit: Swift.Duration` exists in [6.2](https://raw.githubusercontent.com/swiftlang/swift-testing/swift-6.2-RELEASE/Sources/Testing/Traits/TimeLimitTrait.swift); T6's assessment defers native enforcement pending budget/cancellation/cleanup decisions |
| Excluded assumptions | Do not use SPI `ConditionTrait.isConstant`, private condition representation, manufactured `Test` values, experimental discovery APIs as a core requirement, or the newer checkout's Swift-6.5 `TaskLocalTrait` |

The source-path branch assumes the Testing module bundled with the supported toolchain; arbitrary combinations of a newer compiler and an independently substituted older Testing module are not validated. Source inspection establishes the API design route, not a Swift 6.2 compile pass. Additional bug/attachment policies still need their own availability checks when those features are implemented.

## Validation evidence and limits

Condition/selection merge (December 17): group/example conditions now finish selection before ancestor hooks, fixtures, or trait scopes. False targets and empty ancestors are omitted; false focused elements do not restore unfocused siblings. Hooks retain invocation-local conditions. `@Spec` prepares candidates in function context and shares the selected tree with generated cases; host case filtering can happen after predicates have been evaluated. Discovery remains observational and records paths/indices without storing execution trees. Local Swift 6.4.2 checks passed 283 XCTest cases, 104 Swift Testing tests with 25 expected known issues, fresh-source and cached-module production probes with all sixteen expected diagnostics and core-only dependency checks, and all 42 separately built invalid-sequence diagnostics. The subprocess wrapper was excluded. Downstream macOS smoke adapters passed two XCTest and three Swift Testing tests; the external discovery fixture passed one function with two cases. No platform builds or Swift 6.2/6.3 execution were rerun; fresh CI confirmation is pending.

Built-in trait investigation (December 17): four focused scratch-package tests passed on Swift 6.4.2 with compiler warnings as errors. They checked scoped issue transformation/suppression and restoration, propagation of an unrecorded thrown error past an issue filter, time-limit data with no scope provider, and a serialized scope leaving a user-created task group concurrent. Release sources and the installed public interface were audited separately from newer/experimental checkout APIs. No real timeout, native scheduler, new production API, or permanent probe-runner check was added. Production tests and Swift 6.2/6.3 execution were not rerun. The [T6 assessment](../../TRAITS_PLAN.md#t6--evaluate-other-compatibility-independently) records each candidate's limits and prerequisites.

Host-context investigation (December 16): a standalone scratch package passed five Swift Testing tests on Swift 6.4.2, including two cases of one parameterized test. It exercised real host identity, separate/nil scope providers, function-only provider selection, no preparation calls, nested task-local restoration, original thrown errors, and an async main-actor callback. A separate executable verified missing-host rejection before its body. The public provider contract/defaults were also inspected in the Swift 6.2/6.3 release sources; those compilers were not executed. No production bridge or permanent probe-runner check was added. See the [T6 assessment](../../TRAITS_PLAN.md#t6--evaluate-other-compatibility-independently) for the limits and deferral.

T5 CI completion (December 16): the user reported the latest build passed after the Swift 6.2/6.3 diagnostic fix below. T5's pending CI validation is complete, including mixed tags on the older supported toolchains. Older-toolchain checks will continue through CI; the local results below use Swift 6.4.2.

Swift 6.2/6.3 diagnostic follow-up: CI reached `UndeclaredTags.swift` after package tests and positive production clients, then rejected the expected diagnostic count. Those compilers recovered from `.tags(.fats)` by considering the instance `tags` property and emitted three cascading errors. The typo check now uses a concrete `SpecTag` context directly, keeping the intended missing-member check separate from factory overload recovery. Other patterns match the supplied older-compiler messages. Both probe modes passed locally on Swift 6.4.2 with all sixteen expected diagnostics. Production APIs and feature availability are unchanged; the subsequent user-reported CI success above closes this follow-up.

Final local T5 checkpoint (December 16): usage guides now cover tag reuse, mixed filters, conversion, and host-tag limits. Expanded integration coverage passed on Xcode 27.2 / Swift 6.4.2 / SwiftSyntax 604.0.0:

| Check | Result |
| --- | --- |
| Package tests | 275 XCTest cases and 103 Swift Testing tests passed, with 25 expected known issues |
| API probes | Fresh-source and cached-module modes passed all sixteen expected diagnostics, public clients, and the core-only dependency check |
| Invalid sequences | All 42 diagnostic locations/messages matched in a separate build; the subprocess wrapper was excluded from the package run |
| Downstream macOS adapters | Two XCTest cases and three Swift Testing tests passed, including tag-filtered fixtures and scope bindings |
| Downstream discovery | One function with two cases passed; the unmatched branch generated no case or predicate execution, and inner tags did not appear on the host |
| Platform builds | iOS Simulator, tvOS Simulator, watchOS Simulator, and Mac Catalyst passed `build-for-testing` with the installed 27.2 SDKs; tests were not executed on those platforms |
| Documentation/static checks | All eleven guide snippets typechecked with warnings as errors; local links/fences, probe syntax, and diff whitespace passed |

T5's implementation tasks are complete. The user-reported CI success above closes the previously pending Swift 6.2/6.3, alternate SwiftSyntax, and Xcode 26 platform checks. IDE discovery/filtering was not reverified.

Mixed tag values checkpoint (December 16): added the core `SpecTagConvertible` protocol, native and optional Testing conformances, and mixed `.tags(...)`/array filter overloads. Mixed values normalize to native identities; concrete overloads retain homogeneous shorthand and original Testing lists. Two new runtime tests cover deduplication, group tags, required lifecycle hooks, reusable arrays, and empty arrays. Local Swift 6.4.2 / SwiftSyntax 604.0.0 checks passed 274 XCTest cases and 102 Swift Testing tests with 25 expected known issues, both production probe modes with all sixteen expected diagnostics and the core-only dependency scan, and all 42 separately built invalid-sequence diagnostics. Its subprocess wrapper was excluded; minimum-toolchain CI and platform builds were not rerun.

Imported tags checkpoint (December 16): directly conformed `Testing.Tag.List` to `MetadataTrait`, added the concrete tag factory, public `SpecTag(Tag)` conversion, and imported-tag filter overload. Original list values retain order and duplicates; only derived filtering metadata uses a set. The factory requires a first tag so its internal empty-list construction unambiguously calls Testing's factory; runtime tests cover that boundary and empty public calls. Five new tests passed, including a parameterized filter test. Full local Swift 6.4.2 / SwiftSyntax 604.0.0 validation passed 274 XCTest cases and 100 Swift Testing tests with 25 expected known issues, both production probe modes with all fourteen expected diagnostics and the core-only dependency check, and all 42 separately built invalid-sequence diagnostics. Its subprocess wrapper was excluded. Swift 6.2/6.3 source APIs were audited; minimum-toolchain CI and platform builds were not rerun. Broader integration coverage and user-facing reuse documentation remain the third T5 task.

SpecTag rename (December 16): renamed the native type, accessor macro, implementation, and source files to `SpecTag`/`SpecTagMacro`. The external mixed-module client now declares both `SpecTag`/`@SpecTag` and Swift Testing's `Tag`/`@Tag` without qualification, using each on its own framework's elements. Local Swift 6.4.2 / SwiftSyntax 604.0.0 checks passed 274 XCTest cases, 95 Swift Testing tests with 25 expected known issues, both production probe modes with all fourteen expected diagnostics, and all 42 separately built invalid-sequence diagnostics. Its subprocess wrapper was excluded; platform builds and minimum-toolchain CI were not rerun.

Named tag declarations (December 16): native tags now use `@SpecTag static var fast: Self` declarations. String-literal construction and `RawRepresentable` conformance are removed; `.tags(.fast)` and `.includingTags([.fast])` require declared members. The macro preserves nested namespaces and escaped identifiers and diagnoses invalid declarations. Local Swift 6.4.2 / SwiftSyntax 604.0.0 validation passed 274 XCTest cases and 95 Swift Testing tests with 25 expected known issues. Fresh-source and cached-module probes passed all fourteen expected compiler diagnostics, including undeclared tags and raw strings in both tag APIs. Public clients use the macro with and without Testing imported; the core-only dependency scan still excludes Testing. All 42 separately built invalid-sequence diagnostics matched; its wrapper was excluded. Minimum-toolchain CI and platform builds were not rerun.

Native tags checkpoint (December 16): added `SpecTag`, `.tags(...)`, metadata tags, and `ExampleGroup.includingTags(_:)`. Six tests cover all four call types, lifecycle preservation, group tags, custom metadata, nested filters, focus/exclusion, empty/unmatched filters, independent copies, renaming, and conversion. Local Swift 6.4.2 / SwiftSyntax 604.0.0 validation passed 270 XCTest cases and 95 Swift Testing tests with 25 expected known issues. Fresh-source production probes passed all eleven expected failures and the core-only client/dependency scan, now including native tags and filtering. All 42 separately built invalid-sequence diagnostics matched; the subprocess wrapper was excluded. Downstream/platform builds and fresh T5 CI were not run. Swift Testing tag conformances remain the next task.

T4 CI completion (December 16): the user reported the CI rerun passed, including the Swift 6.2 fixes. This completes T4's compiler/SwiftSyntax and platform matrix validation and is separate from the local T5 results above.

Swift 6.2 CI follow-up (December 15): simplified an expected trace's array concatenation after a compiler timeout, and replaced implicit sync-to-async fixture callback conversions flagged by that compiler. Local Swift 6.4.2 checks passed 15 focused XCTest cases, five Swift Testing tests with three expected known issues, fresh-source production probes with all eleven expected failures, and all 42 separately built invalid-sequence diagnostics. The subprocess wrapper hit its existing local sandbox limitation; the fixture was checked separately. Swift 6.2 CI confirmation remains pending.

Final local T4 checkpoint (December 15): Xcode 27.2 / Swift 6.4.2, SwiftSyntax 604.0.0, and the installed 27.2 SDKs:

| Check | Result |
| --- | --- |
| Package tests | 264 XCTest cases and 95 Swift Testing tests passed, with 25 expected known issues |
| Invalid-sequence fixture | All 42 annotated diagnostic locations/messages matched in a separate build; its subprocess wrapper was excluded from the package run |
| Production API probes | Fresh-source and cached-module modes passed all eleven expected failures, public clients, and core-only dependency checks; the new CI production-probe step also passed locally |
| Downstream macOS consumers | Two XCTest cases, three Swift Testing tests, and one discovery function with two cases passed, including scope bindings through fixture creation, bodies, and cleanup |
| Platform consumers | iOS Simulator, tvOS Simulator, watchOS Simulator, and Mac Catalyst passed `build-for-testing`; no platform tests were executed |
| Documentation/static checks | All ten guide snippets typechecked with warnings as errors; local links/fences, workflow YAML/shell syntax, and diff whitespace passed |

The CI matrix now runs production API probes for each compiler/SwiftSyntax pair, and the platform fixture exercises all four scope protocols. Fresh Swift 6.2/6.3, alternate SwiftSyntax, and Xcode 26 platform results remain pending CI. Only Swift 6.4.2 is installed locally; IDE discovery was not reverified.

Discovery/shared-scope checkpoint (December 15): 263 core XCTest cases, one mixed-framework XCTest case, and 95 Swift Testing tests passed with 25 expected known issues, including two intentional root-scope failures. Fresh-source optional probes passed all eleven expected compiler failures, the shared public-client scope, and the core-only dependency check. The invalid-sequence fixture, cached-module probes, downstream/platform builds, and CI matrix were not rerun. Local toolchain: Swift 6.4.2 / SwiftSyntax 604.0.0.

Compatibility/cancellation checkpoint (December 15): 263 core XCTest cases, one mixed-framework XCTest case, and 83 Swift Testing tests passed with 23 expected known issues. Fresh-source optional probes passed all eleven expected compiler failures and the core-only dependency check. The invalid-sequence fixture, cached-module probes, downstream/platform builds, and CI matrix were not rerun. Local toolchain: Swift 6.4.2 / SwiftSyntax 604.0.0.

Shared scope-protocol refinement (December 15): 257 core XCTest cases, one mixed-framework XCTest case, and 77 Swift Testing tests passed with 23 expected known issues. Fresh-source optional probes passed all eleven expected compiler failures and the core-only dependency check. The invalid-sequence fixture, cached-module probes, downstream/platform builds, and CI matrix were not rerun. Local toolchain: Swift 6.4.2 / SwiftSyntax 604.0.0.

Body-call guard refinement (December 15): all 21 focused scope tests passed after switching the guard to `OSAllocatedUnfairLock` and naming it `CallTracker`, with diagnostic `ScopeBodyCallError`. The guard and error declarations typechecked with warnings as errors at every deployment minimum (macOS 15, iOS 17, tvOS 17, watchOS 10, Mac Catalyst 17) using Swift 6.4.2 and the installed SDKs. These isolated checks do not establish platform linking or runtime behavior.

Lifecycle/callback checkpoint (December 15): 255 core XCTest cases, one mixed-framework XCTest case, and 77 Swift Testing tests passed with 23 expected known issues. Fresh-source optional probes passed all eleven expected compiler failures and the core-only dependency check. The invalid-sequence fixture, cached-module probe mode, downstream/platform builds, and CI matrix were not rerun for this task. Local toolchain: Swift 6.4.2 / SwiftSyntax 604.0.0.

Boundary checkpoint (December 15): all fourteen focused scope tests passed on Swift 6.4.2 / SwiftSyntax 604.0.0, including four new boundary tests. Runtime behavior already matched the selected policy; production changes were limited to its API comment. The full suite, probes, and CI/platform matrix were not rerun for this task.

Initial T4 checkpoint (December 14): native scopes passed 244 core XCTest cases, one mixed-framework XCTest case, and 77 Swift Testing tests with 23 expected known issues. Fresh-source optional probes passed all eleven expected compiler failures and the core-only dependency check. The invalid-sequence fixture, cached-module probe mode, downstream/platform builds, and CI matrix were not rerun for this task. Local toolchain: Xcode 27.2 / Swift 6.4.2, SwiftSyntax 604.0.0.

Completed condition-milestone checkpoint: December 9, revision `162c55d`, after the condition-cancellation review fixes. Xcode 27.2 / Swift 6.4.2, SwiftSyntax 604.0.0, and the installed 27.2 SDKs:

| Check | Result |
| --- | --- |
| Package tests | 235 XCTest cases and 77 Swift Testing tests passed, with 23 expected known issues |
| Invalid-sequence fixture | All 42 annotated diagnostic locations/messages matched in a separate build with automatic resolution disabled; its subprocess wrapper was excluded from the package run |
| Both optional probe modes | Fresh production sources and cached modules passed, including all eight expected compiler failures, actual DSL/public clients, and the core-only module-dependency check |
| Downstream macOS adapters | Two XCTest cases and three Swift Testing tests passed |
| Downstream discovery | One parameterized test with two cases passed |
| Platform consumer builds | iOS Simulator, tvOS Simulator, watchOS Simulator, and Mac Catalyst passed `build-for-testing`; no tests were executed on these platforms |
| Documentation/static checks | All three current condition-guide snippets typechecked with warnings as errors; probe syntax, local links/fences, and diff whitespace passed |

The user reported a successful milestone CI run on December 9, completing the remaining Swift/SwiftSyntax matrix and minimum-toolchain platform validation. This CI result is user-reported and separate from the local checks above. The T0–T3 condition-traits milestone is complete.

The dated checkpoints below are historical. The probe structure and production coverage above describe the current checks; the lifecycle model used in earlier checkpoints has been removed.

The user reported the complete pre-T1 CI matrix passed on December 2, including Swift 6.2 / SwiftSyntax 604.0.0 and platform smoke jobs. That result covered the earlier standalone fixture, not this revision. Its initial Swift 6.2 failure (`unable to load standard library`) was fixed by passing the selected SDK explicitly. Optional real-DSL checks had local Swift 6.4.2 evidence only.

The original broader T1 checkpoint passed local API/regression checks, including 184 core XCTest cases, one mixed-framework XCTest case, 48 Swift Testing tests, and 42 expected invalid-sequence diagnostics checked separately. Later API reductions retained two trait tests and four declaration-location tests, with local optional-probe success. These historical results do not validate future runtime gate execution.

The final reduced T1 checkpoint passed these local checks on December 5 with Swift 6.4.2, SwiftSyntax 604.0.0, and the macOS 27.2 SDK:

| Check | Result |
| --- | --- |
| Package tests | 179 core XCTest cases, one mixed-framework XCTest case, and 48 Swift Testing tests passed; 22 existing known issues remain expected |
| Invalid-sequence fixture | All 42 annotated error locations/messages matched in a separate build with automatic resolution disabled |
| Full optional probe run | Both modules, condition/lifecycle and callback checks, six standalone plus two DSL expected failures, real-DSL clients, and production public-API client passed |
| Core-only external client | Retained public API typechecked with only `import Rundown`, no testable import or package access |
| Downstream macOS adapters | Two XCTest cases and three Swift Testing tests passed |
| Downstream runtime discovery | One parameterized test with two cases passed; this does not establish Xcode Test Navigator presentation |
| Static checks | Python syntax, documentation links/fences/whitespace, removed API references, and no `import Testing` in core sources passed |

The invalid-sequence wrapper test was skipped in the package run because its nested `swift build` does not disable automatic dependency resolution; its fixture was checked separately against the same annotations. These checks did not change production code. T1 is locally complete; this revision has no new Swift 6.2/6.3, alternate SwiftSyntax, or non-macOS platform smoke CI result. The earlier matrix report applies only to pre-T1 code. Production host cancellation/reporting, concurrent traversal, and experimental discovery ownership remain T2 validation work; scope lifecycle integration remains T4.


For T2's native-factory task, the probes were rerun against production `SyncCondition`/`AsyncCondition` factories, including enabled/disabled forms, reasons, caller metadata, and host `@Test(.enabled(if:))` lookup with both modules imported. The full optional run passed locally on Swift 6.4.2 with all eight expected compiler failures. Twelve focused factory/API/location tests passed, including six new factory tests; the package run passed 185 core XCTest cases, one mixed-framework XCTest case, and 48 Swift Testing tests with 22 existing known issues. The invalid-sequence wrapper was excluded; its fixture was verified during final T1 validation and not rerun for this task. That factory checkpoint preceded runner gate integration; it has no new CI result.


For T2's target-gate boundary task, thirteen new production tests passed for selected condition order/original values, short-circuiting, root/child failures, focused/excluded selection, gate-before-peer/fixture ordering, matching reporter scopes, and main-actor traversal. The package run passed 198 core XCTest cases, one mixed-framework XCTest case, and 48 Swift Testing tests with 22 existing known issues. The separate invalid-sequence fixture matched all 42 annotated diagnostics. The full optional probe run passed all eight expected failures and real-DSL/public-client checks; its warnings-as-errors compilation verified explicit async/sync reporter callback selection for gate failures. Downstream macOS adapters (two XCTest and three Swift Testing tests) and runtime discovery (one parameterized test, two cases) also passed. The compile-failure wrapper was excluded from the package run and checked through its fixture with automatic resolution disabled.

That checkpoint provides local Swift 6.4.2 / SwiftSyntax 604.0.0 evidence for ordinary group/example gates. It does not validate conditional discovery-root setup.

On December 7, the evaluation contract was simplified to permit repeated/concurrent calls without an evaluation-count guarantee. Production gates and this reference model now evaluate predicates directly. Removed the production decision cells, locks, shared evaluation tasks, preparation pass, and preparation diagnostic, along with the model's actor/task cache. `ConditionEvaluationTests` checks changed inputs between runs, concurrent calling contexts, stable hook-copy results, original errors, sync/async dispatch, and cancellation followed by another run. Tests do not require exact evaluation counts. Subsequent hook integration replaced explicit gate requests in inherited-hook traversal tests with automatic gating.

Verification of that simplification passed 27 focused tests, 206 core XCTest cases, one mixed-framework XCTest case, and 48 Swift Testing tests with 22 existing known issues. The full optional probe passed all eight expected compiler failures, real DSL checks, and the external public-API client. The invalid-sequence wrapper was excluded; its separate fixture was not rerun for this change.

The next T2 checkpoint added production gates for all hook phases. Disabled ordinary hooks omit only their own bodies; disabled around wrappers continue through remaining wrappers to the inner lifecycle. Nine new core tests and two Swift Testing tests cover ordinary phases, independent setup/cleanup conditions, nested wrapper/fixture order, errors and cleanup, async predicate paths, main-actor execution, and concurrent hosted execution. Existing inherited-hook concurrency and host-cancellation tests now use automatic conditional hook execution. The package run passed 215 core XCTest cases, one mixed-framework XCTest case, and 50 Swift Testing tests with 22 existing known issues. The full optional probe passed all eight expected failures and actual DSL/public-client checks. The invalid-sequence wrapper was excluded; its separate fixture was not rerun for this task.

The reporter-integration checkpoint added local disabled notifications with available reason/location metadata and condition-specific failure locations. All runners use the Rundown logger for disabled elements, without marking the host test as skipped. XCTest and Swift Testing issues prefer the condition location and retain the original error; conditions lacking a location fall back to their target declaration. Genuine cancellation thrown during a predicate now shares the host stop with parent traversal, including concurrent child cancellation. Six new core XCTest cases and four Swift Testing tests cover these paths and already-reported expectation failures. Local validation passed 221 core XCTest cases, one mixed-framework XCTest case, and 54 Swift Testing tests with 22 existing known issues. The full optional probe passed all eight expected failures and actual DSL/public-client checks. The invalid-sequence wrapper was excluded; its separate fixture was not rerun for this task.

The synchronous-preflight checkpoint added production validation of selected async-only conditions before any user predicate, setup, fixture, or example executes. False conditions cannot conceal selected incompatible conditions, including cleanup hooks. Excluded/unfocused nodes and excluded hooks are ignored; unused hooks in groups without selected children are not validated. `AsynchronousConditionError` identifies the target path, and reporters prefer the condition location with a target-declaration fallback. Nine new core XCTest cases and two Swift Testing tests cover these paths, whole-run record/propagate rejection, main-actor execution, and asynchronous reuse of synchronous declarations. Local validation passed 230 core XCTest cases, one mixed-framework XCTest case, and 56 Swift Testing tests with 22 existing known issues. The full optional probe passed all eight expected failures and actual DSL/public-client checks. The invalid-sequence wrapper was excluded; its separate fixture was not rerun for this task.

The discovery-ownership checkpoint moved root gates into the enclosing discovery function before shared setup. Generated case copies omit the root gate and group hooks while retaining peer/each hooks and descendant gates. Native `@Spec` fixtures cover false/excluded/failing roots, concurrent leaf execution, disabled hooks and wrappers, and cancellation before a case exists. Focused tests use the production case planner and execution paths for filtered top-level/leaf paths and repeated runs; they do not use unavailable Testing runner SPI. IDE case filtering was not reverified. The downstream fixture now checks a root predicate executes outside case scope and before root setup.

Verification passed 230 core XCTest cases, one mixed-framework XCTest case, and 62 Swift Testing tests with 23 expected known issues, including a deliberate new root-condition failure. The downstream discovery fixture passed one parameterized test with two cases. The full optional probe passed all eight expected failures and actual DSL/public-client checks. The invalid-sequence wrapper was excluded; its separate fixture was not rerun for this task.

On December 8, the final T2 coverage audit added four core XCTest cases and one Swift Testing test for complete nested lifecycle order across repeated runs, duplicate conditional hooks, combined fixture/conditional-cleanup failures, and concurrent enabled/disabled branches with fresh fixtures. Removed the duplicate lifecycle runner and its driver/client references. The standalone client retains direct enabled/disabled Swift Testing evaluation and all existing API/interoperability and callback checks.

Final local T2 verification passed 234 core XCTest cases, one mixed-framework XCTest case, and 63 Swift Testing tests with 23 expected known issues. The separately built invalid-sequence fixture matched all 42 expected diagnostic locations/messages; its wrapper was excluded from the package run. The full optional probe passed its executable, all eight expected compiler failures, actual DSL checks, and the external public-API client. Downstream macOS adapters passed two XCTest and three Swift Testing tests; downstream discovery passed one parameterized test with two cases. Probe-driver syntax and removed-runner reference checks also passed.

T2 is locally complete on Swift 6.4.2 / SwiftSyntax 604.0.0 with the macOS 27.2 SDK. No new minimum-toolchain, platform CI, or IDE-discovery result is claimed. Production Swift Testing condition conformance and its compatibility verification remain T3 work.

The user subsequently reported the T2 CI matrix passed apart from a Swift 6.2 compiler timeout in one nested result-builder test. That test is now compiled only on Swift 6.3 and later; a Swift 6.2 rerun after this guard has not been reported. These results precede T3.

The first T3 checkpoint adds the production concrete condition conformance and updates optional probes to use it. Two contract tests passed for public async witness dispatch, async-only capability, and comment/location conversion. The full optional probe passed all eight expected compiler failures, real DSL clients, and the external production witness/metadata check with warnings as errors. The package regression run passed 234 core XCTest cases, one mixed-framework XCTest case, and 65 Swift Testing tests with 23 expected known issues. The invalid-sequence wrapper was excluded, and its separate T2 fixture was not rerun for this additive conformance. This is local Swift 6.4.2 / SwiftSyntax 604.0.0 evidence; the broader imported/custom-condition matrix and fresh T3 CI verification remain pending.

The next T3 checkpoint adds six production condition-reuse tests without changing production code or these probes. All eight tests in `ConditionTraitTests` passed, including four parameterized tests covering both predicate results. The package regression run passed 234 core XCTest cases, one mixed-framework XCTest case, and 71 Swift Testing tests with 23 expected known issues on Swift 6.4.2 / SwiftSyntax 604.0.0. The invalid-sequence wrapper was excluded; its separate fixture and unchanged probes were not rerun. Imported-condition runner integration and new T3 CI results remain pending.

On December 9, five parameterized imported-condition runner tests passed across 20 runner/target cases. They exercise repeated root/group/example gates, rejection of all three imported condition forms before synchronous setup, converted synchronous declarations, hook-error identity and source attribution, and repeated/concurrent hook decisions with task-local inputs and fresh fixtures. No production code or probe changes were needed. The package regression run passed 234 core XCTest cases, one mixed-framework XCTest case, and 76 Swift Testing tests with 23 expected known issues on Swift 6.4.2 / SwiftSyntax 604.0.0. The invalid-sequence wrapper was excluded; its separate fixture and unchanged probes were not rerun. Milestone-wide compatibility checks and new T3 CI results remain pending.

The external-client checkpoint on December 9 expanded the actual mixed-module DSL/host client and added a core-only client with a module-dependency check. Both optional probe modes passed locally on Swift 6.4.2 with warnings as errors: freshly emitted production sources using the existing macro executable, and cached production modules. All eight expected compiler failures and actual DSL/public-client checks passed; the core-only graph contained neither `Testing` nor `RundownSwiftTesting`. These clients are typechecked rather than executed. Production sources were unchanged, and the package suite and invalid-sequence fixture were not rerun. New T3 CI and milestone-wide compatibility results remain pending.
