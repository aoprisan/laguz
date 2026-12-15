import Laguz.Questions

/-!
# Decoding: raw answers into typed answers

This is where the type-level promises get their evidence. For a `choice` question the returned
name is checked against the options that were asked, and the membership proof is kept. For a
`score` question the probabilities must be keyed by exactly `"0"` to `"n-1"`. Anything else is
`Error.decode` with the path to the mismatch.
-/

namespace Laguz

open Lean (Json)

private def kind : Raw.Answer → String
  | .noul .. => "noul"
  | .choice .. => "choice"
  | .score .. => "score"

/-- Check a raw `noul` answer: the probability must be in `[0, 1]`. -/
def NoulAnswer.decode (p : Float) : Except Error NoulAnswer :=
  if 0 ≤ p ∧ p ≤ 1 then .ok { noul := p }
  else .error (.decode ["noul"] s!"expected a probability in [0, 1], got {p}")

/-- Check a raw `choice` answer against the options asked: the choice must be one of them, and
there must be a probability for exactly those options. -/
def ChoiceAnswer.decode (opts : List String) (c : String) (confidence : Float)
    (probs : List (String × Float)) : Except Error (ChoiceAnswer opts) :=
  if h : c ∈ opts then
    match opts.find? fun o => (probs.lookup o).isNone with
    | some missing =>
      .error (.decode ["probabilities"] s!"no probability for option '{missing}'")
    | none =>
      match probs.find? fun (k, _) => !opts.contains k with
      | some (extra, _) =>
        .error (.decode ["probabilities"] s!"'{extra}' is not one of the options asked")
      | none =>
        .ok { choice := ⟨c, h⟩, confidence,
              probs := Vector.ofFn fun i => (probs.lookup opts[i]).getD 0 }
  else
    .error (.decode ["choice"] s!"'{c}' is not one of the options asked: {opts}")

/-- Check a raw `score` answer against an `n`-level scale: there must be a probability for
exactly the levels `"0"` to `"n-1"`. -/
def ScoreAnswer.decode (n : Nat) (score confidence : Float) (probs : List (String × Float)) :
    Except Error (ScoreAnswer n) :=
  let keys := (List.range n).map toString
  match keys.find? fun k => (probs.lookup k).isNone with
  | some missing => .error (.decode ["probabilities"] s!"no probability for level {missing}")
  | none =>
    match probs.find? fun (k, _) => !keys.contains k with
    | some (extra, _) =>
      .error (.decode ["probabilities"] s!"'{extra}' is not a level of a {n}-level scale")
    | none =>
      .ok { score, confidence,
            probs := Vector.ofFn fun i => (probs.lookup (toString i.val)).getD 0 }

/-- Check one raw answer against the spec of its question. -/
def Answer.ofRaw : (s : Spec) → Raw.Answer → Except Error (Answer s)
  | .noul, .noul p => NoulAnswer.decode p
  | .choice opts, .choice c confidence probs => ChoiceAnswer.decode opts c confidence probs
  | .score n, .score score confidence _ probs => ScoreAnswer.decode n score confidence probs
  | s, raw =>
    let want := match s with
      | .noul => "noul"
      | .choice _ => "choice"
      | .score _ => "score"
    .error (.decode ["type"] s!"expected a {want} answer, got {kind raw}")

/-- Check raw answers against `ss`, by name. Answers to questions that were not asked are
ignored; a missing one is an error. -/
def Answers.ofRaw : (ss : Named) → List (String × Raw.Answer) → Except Error (Answers ss)
  | [], _ => .ok .nil
  | (name, s) :: ss, raw => do
    let a ← match raw.lookup name with
      | some r => (Answer.ofRaw s r).mapError (·.atPath name)
      | none => .error (.decode [name] "no answer for this question")
    return .cons a (← Answers.ofRaw ss raw)

/--
Decode the `answers` object of a response (question name to answer) into `Answers ss`.

The result type depends on `ss`: a `choice` answer comes back with the proof that the choice is
one of the options in `ss`.
-/
def decodeAnswers : (ss : Named) → Json → Except Error (Answers ss)
  | [], _ => .ok .nil
  | (name, s) :: ss, j => do
    let aj ← Error.liftDecode [name] (j.getObjVal? name)
    let raw ← Error.liftDecode [name] (Raw.Answer.fromJson? aj)
    let a ← (Answer.ofRaw s raw).mapError (·.atPath name)
    return .cons a (← decodeAnswers ss j)

/-- A decoded `200` response for the questions `ss`. -/
structure Response (ss : Named) where
  /-- The model that answered. -/
  model : String
  /-- The answers, typed by the request. -/
  answers : Answers ss
  /-- Token usage. -/
  usage : Raw.Usage := {}

namespace Response

/-- Shorthand for `r.answers.get name`. See `Answers.get`. -/
def get {ss : Named} (r : Response ss) (name : String)
    (h : name ∈ ss.map Prod.fst := by decide) : Answer (ss.spec name) :=
  r.answers.get name h

/-- Check a raw response against `ss`. Paths in errors start at `answers`. -/
def ofRaw (ss : Named) (raw : Raw.Response) : Except Error (Response ss) := do
  let answers ← (Answers.ofRaw ss raw.answers).mapError (·.atPath "answers")
  return { model := raw.model, answers, usage := raw.usage }

/-- Parse and check a response body. -/
def parse (ss : Named) (body : String) : Except Error (Response ss) := do
  ofRaw ss (← Raw.Response.parse body)

end Response

end Laguz
