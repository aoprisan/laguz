import Lean.Data.Json

/-!
# Question specs

Skeleton only: M3 in PROMPT.md fills this in. Kept compiling so that M0 has something to build.
-/

namespace Laguz

/-- Type-level description of one Jev question. -/
inductive Spec where
  | noul
  | choice (opts : List String)
  | score (n : Nat)
  deriving Repr, DecidableEq

end Laguz
