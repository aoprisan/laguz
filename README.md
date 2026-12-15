# laguz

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
  let client ← Client.fromEnv            -- TYPESAFE_API_KEY, TYPESAFE_BASE_URL
  let r ← client.systemOne "I was charged twice. Please refund the extra charge."
            [("tone", tone), ("urgency", urgent), ("refund", refund)]
  IO.println s!"tone    = {r.get "tone" |>.choice.val}"     -- : {s // s ∈ ["angry","calm","excited"]}
  IO.println s!"urgency = {r.get "urgency" |>.score}"       -- expected value over Fin 3
  IO.println s!"refund  = {r.get "refund" |>.noul}"         -- probability of true
```

*(The snippet shows the target API. See `docs/design.md`.)*

## Status

Pre-alpha, unofficial, community. The official SDKs are Python and TypeScript.

## Build

```sh
just build
just test          # offline: uses the mock transport
just example       # live: needs TYPESAFE_API_KEY
```

Requires `elan`. The HTTP transport shells out to `curl` (see `docs/design.md`, "Transport").

## License

Apache-2.0
