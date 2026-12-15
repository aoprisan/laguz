# Kickoff prompt for Claude Code

Paste this into Claude Code from the repo root:

---

Read `CLAUDE.md`, `docs/api-contract.md` and `docs/design.md`. Then build laguz, the Lean 4 SDK for
TypeSafe's Jev, in these milestones. Commit after each one. Each commit must pass `just check`.

**M0: toolchain.** Run `elan` to find the latest stable Lean 4 release. Pin it exactly in
`lean-toolchain`, then make `lake build` pass on the skeleton. Check whether this toolchain's `Std`
ships a usable HTTP client and record the answer in `docs/design.md` under "Decisions".

**M1: Raw layer.** `Laguz/Raw.lean` and `Laguz/Error.lean`: untyped request/response types with
`Lean.Json` encode/decode covering noul/choice/score, plus 400 and 422 error bodies. Add golden tests
against the example request/response in `tests/fixtures/` (copy them from api-contract.md).

**M2: transport.** `Transport.mock` and `Transport.curl`. The key goes to curl via stdin config
(`curl -K -`), never argv. Add a test that the generated argv contains no key. Also: timeout, status
parsing, and a missing curl reported as `Error.transport`.

**M3: typed layer.** `Spec`, `Q`, `Answer`, `Questions`/`Answers`, `Answers.get` by name with a
`decide` proof, and `decodeAnswers (ss : Named) : Json → Except Error (Answers ss)` producing
membership proofs for choice answers. Smart constructors for literals, `?` variants for runtime lists.
Offline tests with the mock transport, including a mismatch case (server returns a choice not in the
options → `Error.decode`).

**M4: client + example.** `Client.fromEnv`, `systemOne`, `models`. `examples/Triage.lean` matches the
README. Add `just live`, which runs the example against the real API only if `TYPESAFE_API_KEY` is set.

**M5: polish.** Docstrings, `Laguz/Theorems.lean` (the three small ones in design.md), README badges,
a GitHub Actions workflow running `just check` with `leanprover/lean-action`, and a `CHANGELOG.md`
with 0.1.0.

Stop and ask me before: adding any dependency, changing the public API shape in design.md in a way that
drops a type-level guarantee, or touching anything under `.github/` beyond the CI workflow.

---
