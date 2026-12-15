import Laguz.Raw

/-!
# Question specs, questions and answers

`Spec` describes a question at the type level. `Q s` is a question whose spec is `s`, and
`Answer s` is the type of its answer, so the answer type is computed from the question:

* a `choice` answer is a member of the options that were asked, with the membership proof,
* a `score` answer has exactly one probability per level.

Literals are checked at compile time by `decide`. The `?`-suffixed constructors do the same checks
at runtime for lists that are only known then.
-/

namespace Laguz

open Lean (Json)

/-- Type-level description of one Jev question. -/
inductive Spec where
  /-- A true/false question. -/
  | noul
  /-- Pick one of `opts`. The order is the order they were asked in. -/
  | choice (opts : List String)
  /-- Rate on a scale of `n` levels, numbered `0` to `n - 1`. -/
  | score (n : Nat)
  deriving Repr, DecidableEq

/-- What the API accepts as `choice` options: between 1 and 255 distinct names. -/
abbrev ChoiceOk (opts : List String) : Prop :=
  1 ≤ opts.length ∧ opts.length ≤ 255 ∧ opts.Nodup

/-- What the API accepts as a `score` scale: between 1 and 10 levels. -/
abbrev ScoreOk (n : Nat) : Prop := 1 ≤ n ∧ n ≤ 10

/--
A question whose spec is part of its type.

`instructions`, and the descriptions, are JSON values. A string literal coerces:

```
def refund := Q.noul "Does the message ask for a refund?"
def tone   := Q.choice ["angry", "calm", "excited"] "What is the tone of this message?"
def urgent := Q.score #v["Can wait", "This week", "Today"] "How urgent is this?"
```

The validity proofs are found by `decide` when the options are literals. An invalid literal is a
compile error. For options built at runtime use `Q.choice?` and `Q.score?`.
-/
inductive Q : Spec → Type where
  /-- A true/false question. `onTrue` and `onFalse` optionally say what each outcome means. -/
  | noul (instructions : Json) (onTrue onFalse : Option Json := none) : Q .noul
  /-- Pick one of `opts`. `descriptions` optionally explains options by name; entries for names
  that are not in `opts` are ignored. -/
  | choice (opts : List String) (instructions : Json)
      (descriptions : List (String × Json) := []) (h : ChoiceOk opts := by decide) :
      Q (.choice opts)
  /-- Rate on a scale. `levels[i]` describes score `i`. -/
  | score {n : Nat} (levels : Vector String n) (instructions : Json)
      (h : ScoreOk n := by decide) : Q (.score n)

namespace Q

/-- A `choice` question from `(name, description)` pairs. -/
def choiceWith (opts : List (String × Json)) (instructions : Json)
    (h : ChoiceOk (opts.map Prod.fst) := by decide) : Q (.choice (opts.map Prod.fst)) :=
  .choice (opts.map Prod.fst) instructions opts h

/-- Runtime-checked `Q.choice`: `Error.invariant` unless there are 1 to 255 distinct options. -/
def choice? (opts : List String) (instructions : Json)
    (descriptions : List (String × Json) := []) : Except Error (Q (.choice opts)) :=
  if h : ChoiceOk opts then .ok (.choice opts instructions descriptions h)
  else .error (.invariant
    s!"a choice question needs 1 to 255 distinct options, got {opts.length}{
      if opts.length ≤ 255 ∧ 1 ≤ opts.length then " with duplicates" else ""}")

/-- Runtime-checked `Q.score`: `Error.invariant` unless there are 1 to 10 levels. -/
def score? (levels : Array String) (instructions : Json) :
    Except Error (Q (.score levels.size)) :=
  if h : ScoreOk levels.size then .ok (.score levels.toVector instructions h)
  else .error (.invariant s!"a score question needs 1 to 10 levels, got {levels.size}")

/-- The wire form of a question. -/
def toRaw : {s : Spec} → Q s → Raw.Question
  | _, .noul instructions none none => .noul instructions none
  | _, .noul instructions onTrue onFalse =>
    .noul instructions (some (onTrue.getD .null, onFalse.getD .null))
  | _, .choice opts instructions descriptions _ =>
    .choice instructions (opts.map fun o => (o, (descriptions.lookup o).getD .null))
  | _, .score levels instructions _ =>
    .score instructions (levels.toArray.map Json.str)

end Q

/-- Answer to a `noul` question. -/
structure NoulAnswer where
  /-- Probability that the answer is "true", in `[0, 1]`. -/
  noul : Float
  deriving Inhabited

/-- Answer to a `choice` question over `opts`. -/
structure ChoiceAnswer (opts : List String) where
  /-- The most likely option, with the proof that it is one of the options asked. -/
  choice : { s : String // s ∈ opts }
  /-- The model's confidence in `choice`. -/
  confidence : Float
  /-- One probability per option, in the order of `opts`. -/
  probs : Vector Float opts.length

namespace ChoiceAnswer

/-- Probability of the option at position `i`. -/
def probAt {opts : List String} (a : ChoiceAnswer opts) (i : Fin opts.length) : Float :=
  a.probs[i]

/-- Options paired with their probabilities, in the order they were asked. -/
def probabilities {opts : List String} (a : ChoiceAnswer opts) : List (String × Float) :=
  opts.zip a.probs.toList

/-- Probability of a named option. The proof that it is an option is found by `decide` for
literals. -/
def prob {opts : List String} (a : ChoiceAnswer opts) (s : String) (h : s ∈ opts := by decide) :
    Float :=
  a.probs[opts.idxOf s]'(List.idxOf_lt_length_of_mem h)

end ChoiceAnswer

/-- Answer to a `score` question with `n` levels. -/
structure ScoreAnswer (n : Nat) where
  /-- Expected score: a fractional value between `0` and `n - 1`. -/
  score : Float
  /-- The model's confidence. -/
  confidence : Float
  /-- One probability per level. -/
  probs : Vector Float n

namespace ScoreAnswer

/-- Probability of level `i`. -/
def prob {n : Nat} (a : ScoreAnswer n) (i : Fin n) : Float := a.probs[i]

end ScoreAnswer

/-- The answer type for a spec. It reduces by computation, so `(r.get "tone").choice` typechecks
when `"tone"` names a choice question. -/
@[reducible] def Answer : Spec → Type
  | .noul => NoulAnswer
  | .choice opts => ChoiceAnswer opts
  | .score n => ScoreAnswer n

/-- The wire form of a typed answer. Score answers come back without a legend. -/
def Answer.toRaw : (s : Spec) → Answer s → Raw.Answer
  | .noul, a => .noul a.noul
  | .choice opts, a => .choice a.choice.val a.confidence (opts.zip a.probs.toList)
  | .score n, a =>
    .score a.score a.confidence [] ((List.range n).map toString |>.zip a.probs.toList)

end Laguz
