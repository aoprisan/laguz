# laguz: design

## Goal

An idiomatic Lean 4 SDK for Jev where **the type of the response is computed from the request**, and
the invariants that the other SDKs check at runtime are enforced in the types wherever that is cheap.
No dependencies beyond Lean core (`Lean.Data.Json`) and `curl` on PATH.

Non-goals for 0.1: images/`assets`/`box`, multipart, async/streaming, retries with backoff (only a
simple retry), Mathlib.

## Core types (target shape: refine, don't fight the elaborator)

```lean
namespace Laguz

/-- Type-level description of one question. -/
inductive Spec where
  | noul
  | choice (opts : List String)        -- names, in order
  | score  (n : Nat)                    -- number of levels

/-- A question whose spec is in its type. -/
inductive Q : Spec → Type where
  | noul   (instructions : Lean.Json) (onTrue onFalse : Option Lean.Json := none) : Q .noul
  | choice (opts : List (String × Option String)) (instructions : Lean.Json)
           (h : opts.length ∈ [1:256] ∧ (opts.map Prod.fst).Nodup) : Q (.choice (opts.map Prod.fst))
  | score  (levels : Vector String n) (instructions : Lean.Json)
           (h : 1 ≤ n ∧ n ≤ 10) : Q (.score n)

/-- The answer type for a spec. -/
def Answer : Spec → Type
  | .noul       => NoulAnswer                 -- p : Float  (0 ≤ p ≤ 1 checked at decode)
  | .choice os  => ChoiceAnswer os            -- choice : {s // s ∈ os}, confidence, probs : os → Float
  | .score n    => ScoreAnswer n              -- score : Float, confidence, probs : Fin n → Float
```

Notes:
- Provide smart constructors (`Q.choice ["a","b"] "instr"`, `Q.score #v[...] "instr"`) that discharge
  `h` with `by decide` for literals. Expose a `Q.choice?` returning `Except` for runtime-built lists.
- Plain `String` instructions should coerce to `Lean.Json` (`Coe String Lean.Json` or an `ToInstr` class).
- `Float` is fine for probabilities. Don't pull in `Real`.

## Heterogeneous request → typed response

```lean
abbrev Named := List (String × Spec)

inductive Questions : Named → Type where
  | nil  : Questions []
  | cons (name : String) (q : Q s) (rest : Questions ss) : Questions ((name, s) :: ss)

inductive Answers : Named → Type where
  | nil  : Answers []
  | cons (a : Answer s) (rest : Answers ss) : Answers ((name, s) :: ss)

/-- Lookup by name with the answer type computed at compile time. -/
def Answers.get (r : Answers ss) (name : String) (h : name ∈ ss.map Prod.fst := by decide) :
    Answer (lookup ss name h)
```

- Unique names: require `(ss.map Prod.fst).Nodup` at `systemOne` (decidable for literals).
- Users should be able to write a list-literal syntax. A small `macro`/`syntax` like
  `questions! { tone := tone, urgency := urgent }` is welcome but optional. Get the plain
  `Questions.cons` version working first.
- Decoding is the dependent part: `decodeAnswers : (ss : Named) → Json → Except DecodeError (Answers ss)`,
  by recursion on `ss`. For `choice os`, the returned name must be in `os` (produce the membership proof
  via `List.decidableMem` / `if h : s ∈ os`). For `score n`, the probability keys must be `"0".."n-1"`.

## Escape hatch

`Laguz.Raw`: an untyped `Request`/`Response` with `Lean.Json` answers keyed by name, for dynamic
question sets (e.g. a law-formalization pipeline that generates questions from a corpus). The typed
layer is built on top of Raw: encode via Raw, then decode Raw answers into `Answers ss`.

## Errors

```lean
inductive Error where
  | missingApiKey
  | transport (msg : String)                         -- curl failed / not found
  | http (status : Nat) (body : String)              -- 401, 429, 5xx, unknown
  | badRequest (detail : Lean.Json)                  -- 400
  | validation (items : Array ValidationItem)        -- 422: loc, msg, type, input?, ctx?
  | decode (path : List String) (msg : String)       -- response didn't match the spec
  | invariant (msg : String)                         -- runtime check for non-literal inputs
```

Public functions return `IO (Except Error α)`, with an `ExceptT Error IO` convenience layer.

## Transport

```lean
structure Transport where
  post : (url : String) → (headers : List (String × String)) → (body : String) → IO (Except Error (Nat × String))
  get  : (url : String) → (headers : List (String × String)) → IO (Except Error (Nat × String))
```

- `Transport.curl`: spawn `curl` with `IO.Process.spawn`. **The API key must not appear in argv**
  (it would be visible in `ps`). Feed a curl config on stdin (`curl -K -`) containing the `header`
  lines and `data-binary`, or write the body to a temp file. Use `-sS --max-time`,
  `-w '\n%{http_code}'` and split the status off the last line.
- First check whether the pinned toolchain's `Std` ships an HTTP client. If it does and it is usable,
  add `Transport.std` and make it the default. Keep curl as the fallback.
- `Transport.mock (f : String → String → Nat × String)`: used by every offline test.

## Client

```lean
structure Config where
  apiKey   : String
  baseUrl  : String := "https://api.typesafe.ai"
  model    : String := "jev-latest"
  timeoutS : Nat := 30
  longContext : Bool := false
  transport : Transport := .curl

def Client.fromEnv : IO Client     -- TYPESAFE_API_KEY (required), TYPESAFE_BASE_URL, TYPESAFE_MODEL
def Client.systemOne (c : Client) (state : Lean.Json) (qs : Questions ss) (h : nodup) : IO (Except Error (Response ss))
def Client.models (c : Client) : IO (Except Error (Array String))
```

`Response ss` = `{ model : String, answers : Answers ss, usage : Usage }`.

## Proofs worth having (small, in `Laguz/Theorems.lean`)

- encode → Raw JSON → decode round-trips on mock data (as `#guard`/tests, plus a theorem where cheap)
- `Answers.get` on `cons name a rest` with the head's name returns `a`
- smart constructors never produce a choice with 0 or >255 options

Don't sink days into proofs. They are garnish, not the product.

## Decisions

- **Toolchain (M0, 2026-12-15):** pinned to `leanprover/lean4:v4.37.0`, the latest stable release.
- **Std HTTP client (M0, 2026-12-15):** not usable. In v4.37.0 `Std.Http` ships an HTTP/1.1 *server*
  and the sans-I/O protocol layer (`Std.Http.Server`, `Std.Http.Protocol.H1`, `Std.Http.Transport`),
  but no client module and no TLS anywhere in `Std`. The API is HTTPS-only, so there is no
  `Transport.std`. `Transport.curl` is the default and only real transport. Re-check on toolchain bumps.
- **Question lists (M3):** a list literal cannot hold questions of different types, so the request
  is written `questions! { tone := toneQ, urgency := urgencyQ }` (a macro over `Questions.cons`)
  instead of the `[("tone", tone), ...]` sketched in the first README.
- **`Q.choice` takes names (M3):** the constructor is `Q.choice (opts : List String) instructions
  (descriptions := [])`, so its type is `Q (.choice opts)` with the literal list in it.
  `Q.choiceWith` takes `(name, description)` pairs and has the type `Q (.choice (opts.map Prod.fst))`
  from the first sketch. That index is equal to the list of names only up to computation: `decide`
  and field access still work, but a numeral cannot be used as a `Fin` index into it
  (`probAt ⟨2, by decide⟩` instead of `probAt 2`). `prob "name"` is unaffected.
- **`Answers.get` (M3):** the result type is `Answer (ss.spec name)` where `Named.spec` is a plain
  lookup that falls back to `Spec.noul`. The membership proof (found by `decide`) makes the fallback
  unreachable. This keeps the type computable by `whnf`, which is what makes `(r.get "tone").choice`
  elaborate.
- **Choice probabilities (M3):** stored as `Vector Float opts.length` in option order rather than a
  function `opts → Float`. `ChoiceAnswer.prob`, `probAt` and `probabilities` read it.
- **Strict decoding (M3):** a `choice` answer must have a probability for exactly the options asked
  and a `score` answer for exactly levels `0` to `n - 1`. Only `noul` is range-checked (`[0, 1]`).
  Answers to questions that were not asked are ignored. The `legend` of a score answer is not kept
  in the typed layer, since it repeats the request.
- **Timeout and transport (M2, M4):** `Transport` keeps the two-function shape. The timeout is an
  argument of `Transport.curl`, and `Config.transport` is an `Option`: `none` means
  `Transport.curl timeoutS`. curl's argv is the constant `-q -sS -K -`; URL, headers and body all
  go through the stdin config.
- **Return types (M4):** calls return `IO (Except Error α)`. There is no separate `ExceptT` layer:
  `IO.ofExcept` covers the throwing style and `ExceptT.mk` wraps a call when it is wanted.
  `Client.fromEnv` throws on a missing key, as sketched; `Client.fromEnv?` returns the `Except`.
- **Not verified against the live API (M4):** no key and no network route to the API were available
  while 0.1.0 was built, so everything is tested against the examples in `api-contract.md` only.
  Run `just live` before relying on it.
- **Retry (M5):** the "simple retry" is `Config.retries` (default 1): one more attempt after a
  transport failure, a `429` or a `5xx`, with no backoff. Other statuses are never retried.
