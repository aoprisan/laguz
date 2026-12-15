# laguz

[![CI](https://github.com/aoprisan/laguz/actions/workflows/ci.yml/badge.svg)](https://github.com/aoprisan/laguz/actions/workflows/ci.yml)
[![Lean](https://img.shields.io/badge/Lean-v4.37.0-blue)](lean-toolchain)
[![License](https://img.shields.io/badge/license-Apache--2.0-blue)](LICENSE)

A Lean 4 client for [TypeSafe](https://typesafe.ai)'s System One API and its model, **Jev**.

> ᛚ *Laguz*: the rune for water, or lake. Lean builds with Lake, and Jev answers with probabilities,
> not prose. The name sits next to `fehu` and `norn`.

Jev answers typed questions (`noul`, `choice`, `score`) about a piece of state. A Lean SDK can
make the typing go all the way down. In laguz, a `choice` answer is a **proof-carrying member of the
options you asked for**. A `score` answer is indexed by the **number of levels you defined**. The
response type is **computed from the request** you built.

```lean
import Laguz
open Laguz

def tone   := Q.choice ["angry", "calm", "excited"] "What is the tone of this message?"
def urgent := Q.score  #v["Can wait", "This week", "Today"] "How urgent is this?"
def refund := Q.noul   "Does the message ask for a refund?"

def main : IO Unit := do
  let client ← Client.fromEnv            -- TYPESAFE_API_KEY, TYPESAFE_BASE_URL, TYPESAFE_MODEL
  let r ← IO.ofExcept <| ← client.systemOne
    "I was charged twice. Please refund the extra charge."
    (questions! { tone := tone, urgency := urgent, refund := refund })
  IO.println s!"tone    = {r.get "tone" |>.choice.val}"     -- : {s // s ∈ ["angry","calm","excited"]}
  IO.println s!"urgency = {r.get "urgency" |>.score}"       -- expected value over 3 levels
  IO.println s!"refund  = {r.get "refund" |>.noul}"         -- probability of true
```

This is `examples/Triage.lean`. What the types buy you:

- `r.get "tone"` has type `ChoiceAnswer ["angry", "calm", "excited"]`, computed from the request.
  `r.get "tome"` does not compile.
- `Q.choice ["a", "a"] "..."` and `Q.score #v[] "..."` do not compile either: 1 to 255 distinct
  options and 1 to 10 levels are checked by `decide`.
- If the server answers with an option you did not ask for, you get `Error.decode`, not a bad value.

For lists that only exist at runtime there are checked constructors (`Q.choice?`, `Q.score?`,
`Questions.ofList`, `Client.systemOne?`) that return `Error.invariant` instead of failing to
compile. `Laguz.Raw` and `Client.systemOneRaw` are the untyped layer underneath.

Calls return `IO (Except Error α)`. `IO.ofExcept` turns that into a plain `IO` action that throws.

## Status

Pre-alpha (0.1.0), unofficial, community. The official SDKs are Python and TypeScript.

0.1.0 is tested offline against the examples in `docs/api-contract.md`. It has not been run against
the live API yet. Images (`assets`, `box`) are out of scope for 0.1.

## Build

```sh
just build
just test          # offline: uses the mock transport
just check         # build + test + lint
just live          # runs the example against the real API, only if TYPESAFE_API_KEY is set
```

Requires `elan`. The HTTP transport shells out to `curl` (see `docs/design.md`, "Transport").

## License

[Apache-2.0](LICENSE)
