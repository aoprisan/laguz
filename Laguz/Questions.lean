import Laguz.Spec

/-!
# Heterogeneous question lists and their answers

`Questions ss` is a list of named questions and `Answers ss` is the matching list of answers, both
indexed by the same `ss : Named`. `Answers.get` looks an answer up by name and its type is the
answer type of that question.
-/

namespace Laguz

/-- Question names with their specs, in request order. -/
abbrev Named := List (String × Spec)

namespace Named

/-- The spec registered under `name`: the first match wins. `Spec.noul` when there is none, which
`Answers.get` rules out with its membership proof. -/
def spec : Named → String → Spec
  | [], _ => .noul
  | (n, s) :: ss, name => if n = name then s else spec ss name

theorem spec_cons_eq {n name : String} (s : Spec) (ss : Named) (e : n = name) :
    spec ((n, s) :: ss) name = s := by
  simp [spec, e]

theorem spec_cons_ne {n name : String} (s : Spec) (ss : Named) (e : ¬ n = name) :
    spec ((n, s) :: ss) name = spec ss name := by
  simp [spec, e]

end Named

/-- Named questions. The index records every name and spec, in order. -/
inductive Questions : Named → Type where
  /-- No questions. -/
  | nil : Questions []
  /-- One more question in front. -/
  | cons {s : Spec} {ss : Named} (name : String) (q : Q s) (rest : Questions ss) :
      Questions ((name, s) :: ss)

namespace Questions

/-- The wire form: questions by name, in order. -/
def toRaw : {ss : Named} → Questions ss → List (String × Raw.Question)
  | _, .nil => []
  | _, .cons name q rest => (name, q.toRaw) :: rest.toRaw

end Questions

/--
A question with its spec packed next to it, for question sets assembled at runtime:

```
let q ← Q.choice? labels "Which label fits?"
let qs := Questions.ofList [("label", ⟨_, q⟩)]   -- : (ss : Named) × Questions ss
```
-/
abbrev SomeQ := (s : Spec) × Q s

/-- Build `Questions` from a runtime list. The index comes back with it. -/
def Questions.ofList : List (String × SomeQ) → (ss : Named) × Questions ss
  | [] => ⟨[], .nil⟩
  | (name, ⟨_, q⟩) :: rest =>
    let ⟨_, qs⟩ := ofList rest
    ⟨_, .cons name q qs⟩

/-- One `name := question` entry of `questions! { ... }`. -/
declare_syntax_cat laguzQuestion
/-- A question named by an identifier: `tone := toneQ`. -/
syntax ident " := " term : laguzQuestion
/-- A question named by a string literal: `"is-refund" := q`. -/
syntax str " := " term : laguzQuestion

/--
`questions! { tone := toneQ, urgency := urgencyQ }` builds a `Questions` value. A key is an
identifier or, for names that are not identifiers, a string literal: `"is-refund" := q`.
-/
syntax "questions! " "{" laguzQuestion,* "}" : term

macro_rules
  | `(questions! { $[$entries:laguzQuestion],* }) => do
    let mut acc ← `(Laguz.Questions.nil)
    for entry in entries.reverse do
      match entry with
      | `(laguzQuestion| $name:ident := $q) =>
        acc ← `(Laguz.Questions.cons $(Lean.quote (toString name.getId)) $q $acc)
      | `(laguzQuestion| $name:str := $q) =>
        acc ← `(Laguz.Questions.cons $name $q $acc)
      | _ => Lean.Macro.throwUnsupported
    return acc

/-- Answers to `Questions ss`, in the same order. -/
inductive Answers : Named → Type where
  /-- No answers. -/
  | nil : Answers []
  /-- One more answer in front. -/
  | cons {name : String} {s : Spec} {ss : Named} (a : Answer s) (rest : Answers ss) :
      Answers ((name, s) :: ss)

namespace Answers

/-- `Answers.get` without the default proof argument. -/
def getAux : {ss : Named} → Answers ss → (name : String) → name ∈ ss.map Prod.fst →
    Answer (ss.spec name)
  | _, .nil, _, h => absurd h List.not_mem_nil
  | _, @cons n s ss a rest, name, h =>
    if e : n = name then
      cast (congrArg Answer (Named.spec_cons_eq s ss e).symm) a
    else
      cast (congrArg Answer (Named.spec_cons_ne s ss e).symm)
        (rest.getAux name (by
          rcases List.mem_cons.mp h with h | h
          · exact absurd h.symm e
          · exact h))

/--
The answer to the question called `name`. Its type is computed from the request:

```
(r.get "tone").choice     -- : { s // s ∈ ["angry", "calm", "excited"] }
(r.get "urgency").score   -- : Float
```

`h` says that `name` is one of the questions. For literal names `decide` finds it, and a typo is a
compile error.
-/
def get {ss : Named} (r : Answers ss) (name : String)
    (h : name ∈ ss.map Prod.fst := by decide) : Answer (ss.spec name) :=
  r.getAux name h

/-- The wire form: answers by name, in order. -/
def toRaw : {ss : Named} → Answers ss → List (String × Raw.Answer)
  | _, .nil => []
  | (name, s) :: _, .cons a rest => (name, Answer.toRaw s a) :: rest.toRaw

end Answers

end Laguz
