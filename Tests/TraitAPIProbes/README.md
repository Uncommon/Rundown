# Trait API probes

Isolated signatures for the first two tasks of T0 in [the traits roadmap](../../TRAITS_PLAN.md). The roadmap selects names and shapes from this fixture for later implementation. These files are not Rundown's public API and do not implement trait execution in Rundown. They compile against the selected Xcode's installed Swift Testing module, with Swift 6 language mode, warnings treated as errors, and the package's macOS 15 deployment minimum.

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

## Probe structure

| File/module | Purpose |
| --- | --- |
| `Core.swift` / `TraitProbeCore` | Testing-independent conditions, metadata, applicability, inheritance, context descriptors, and four scope capabilities; native factory/body overloads |
| `Integration.swift` / `TraitProbeIntegration` | Direct `Testing.ConditionTrait` conformance; user-owned traits conforming to both frameworks; a shared task-local scope helper |
| `Client.swift` / external executable | Consumes both modules, dispatches through existentials, and checks inferred overloads and scope behavior |
| `Negative/` | Separately compiled invalid clients; each must fail at its annotated line with the expected diagnostic pattern |

The core module is compiled without a Testing framework search path. The integration and client modules use the real installed Testing module. Only core and integration share an explicit package name, checking the intended same-package conformance arrangement; the executable and negative clients compile without that package identity, verifying public access from outside the package. No macro plugins are required: source locations are explicit, and the task-local binding uses its storage API directly.

## Evidence from the initial local run

Swift 6.4.2 passed the initial positive/runtime probes and all six initial expected-failure probes on December 1, 2026. The second T0 task extends the fixture with the selected context/applicability signatures and a seventh negative client; the extended positive/runtime probes and all seven negative clients pass locally as well. Swift 6.2 and 6.3 were not installed locally; their CI results remain pending.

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

The second T0 task selects these capability names, separate sync/async and main-actor scope protocols, optional `TraitApplicability`, `GroupTrait` inheritance, the read-only descriptor/context shape, and `traitMetadata` conversion. Descriptor construction helpers in this fixture are explicitly fixture-only; runtime-created contexts will not require public initializers. Tags/bugs, native factory details, real DSL integration, and lifecycle resolution remain later tasks. The snapshots and scope-selection checks do not validate real hook execution or inheritance traversal.

## Remaining validation

Run this exact fixture on Swift 6.2 before marking the first T0 task complete. CI is configured to do so; no baseline pass is claimed yet. The later T0 tasks still cover actual Rundown DSL/result-builder and `MainActorSuite` overloads, attachment identities, gate counts, hook bypass behavior, lifecycle ordering, and the final public signatures. These probes do not implement or validate those execution semantics.
