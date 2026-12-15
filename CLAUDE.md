# CLAUDE.md: laguz

Lean 4 SDK for TypeSafe's Jev (System One API). Unofficial, community, Apache-2.0.
Repo: `aoprisan/laguz`. Sibling SDKs by the same author: `typesafe-rs` (Rust), `typesafe-scala`.
When a design question comes up, check how those SDKs handled it, but keep this one idiomatic Lean.

## Source of truth
- `docs/api-contract.md`: the HTTP contract. If the live API disagrees, update the doc in the same commit.
- `docs/design.md`: types, layering, transport, error model.

## Workflow
- Use `just` for everything: `just build`, `just test`, `just example`, `just check` (build + test + lint).
- Work in small commits that build. Never leave `sorry` in `Laguz/` on main. In `scratch/` it's fine.
- Offline tests use `Transport.mock` and fixtures in `tests/fixtures/`. Live tests (`just live`) run
  only when `TYPESAFE_API_KEY` is set, and must never run in CI.
- Pin `lean-toolchain` to an exact stable release (`leanprover/lean4:vX.Y.Z`), never `stable`.

## Rules
- No dependencies beyond Lean core and `curl` on PATH. Mathlib is off-limits.
- Never put the API key in process arguments, logs, error messages or test fixtures.
- Prefer `decide`-able invariants for literals plus `?`-suffixed runtime constructors for dynamic input.
- If dependent types make the elaborator miserable, simplify the type and record the trade-off in
  `docs/design.md` ("Decisions" section). Don't fight it for hours.
- Public API gets docstrings. `#eval`/`#guard` examples in docstrings are encouraged.
- Keep `Raw` (untyped JSON layer) public. The typed layer is built on it.

## Layout
```
Laguz.lean              -- re-exports
Laguz/Spec.lean         -- Spec, Q, Answer, smart constructors
Laguz/Questions.lean    -- Questions/Answers HLists, get-by-name
Laguz/Raw.lean          -- untyped request/response + JSON encode/decode
Laguz/Decode.lean       -- Raw → typed Answers ss
Laguz/Error.lean
Laguz/Transport.lean    -- Transport, curl, mock
Laguz/Client.lean       -- Config, Client.fromEnv, systemOne, models
Laguz/Theorems.lean
examples/Triage.lean    -- the README example
tests/                  -- LSpec-free: plain `#guard` + an `IO` test runner exe
```
