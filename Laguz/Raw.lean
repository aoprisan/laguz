import Lean.Data.Json
import Laguz.Error

/-!
# Raw layer

Untyped request and response types that mirror the wire format, with `Lean.Json` encode and decode.
Use this layer directly when the question set is only known at runtime. The typed layer
(`Laguz.Spec`, `Laguz.Questions`, `Laguz.Decode`) is built on top of it.
-/

namespace Laguz.Raw

open Lean (Json)

/-- A question as it goes on the wire. No invariants are checked here. -/
inductive Question where
  /-- A true/false question. `criteria` optionally describes what "true" and "false" mean. -/
  | noul (instructions : Json) (criteria : Option (Json × Json) := none)
  /-- Pick one of the named options. Each option has a description, or `Json.null`. -/
  | choice (instructions : Json) (criteria : List (String × Json))
  /-- Rate on a scale. The position of a level in `criteria` is its score. -/
  | score (instructions : Json) (criteria : Array Json)
  deriving BEq, Inhabited

namespace Question

/-- Encode to the wire shape, with the `type` discriminator. -/
def toJson : Question → Json
  | .noul instructions none =>
    Json.mkObj [("type", "noul"), ("instructions", instructions)]
  | .noul instructions (some (t, f)) =>
    Json.mkObj [("type", "noul"), ("instructions", instructions),
                ("criteria", Json.mkObj [("true", t), ("false", f)])]
  | .choice instructions criteria =>
    Json.mkObj [("type", "choice"), ("instructions", instructions),
                ("criteria", Json.mkObj criteria)]
  | .score instructions criteria =>
    Json.mkObj [("type", "score"), ("instructions", instructions),
                ("criteria", Json.arr criteria)]

/-- Decode from the wire shape. Option order of a `choice` is the JSON object's key order. -/
def fromJson? (j : Json) : Except String Question := do
  let type ← (← j.getObjVal? "type").getStr?
  let instructions := (j.getObjVal? "instructions").toOption.getD Json.null
  match type with
  | "noul" =>
    match (j.getObjVal? "criteria").toOption with
    | none | some .null => return .noul instructions none
    | some c => return .noul instructions (some (← c.getObjVal? "true", ← c.getObjVal? "false"))
  | "choice" =>
    let c ← (← j.getObjVal? "criteria").getObj?
    return .choice instructions c.toList
  | "score" =>
    return .score instructions (← (← j.getObjVal? "criteria").getArr?)
  | other => throw s!"unknown question type '{other}'"

instance : Lean.ToJson Question := ⟨toJson⟩
instance : Lean.FromJson Question := ⟨fromJson?⟩

end Question

/-- The body of `POST /v1/systemone`. -/
structure Request where
  /-- Model name, e.g. `"jev-latest"`. -/
  model : String
  /-- The state the questions are about: a JSON string, object or array. -/
  state : Json
  /-- Questions by name. The API requires at least one. -/
  questions : List (String × Question)
  deriving BEq, Inhabited

namespace Request

/-- Encode to the wire shape. -/
def toJson (r : Request) : Json :=
  Json.mkObj [("model", r.model), ("state", r.state),
              ("questions", Json.mkObj (r.questions.map fun (n, q) => (n, q.toJson)))]

/-- Decode from the wire shape. Question order is the JSON object's key order. -/
def fromJson? (j : Json) : Except String Request := do
  let model ← (← j.getObjVal? "model").getStr?
  let state ← j.getObjVal? "state"
  let qs ← (← j.getObjVal? "questions").getObj?
  let questions ← qs.toList.mapM fun (n, q) => do
    match Question.fromJson? q with
    | .ok q => pure (n, q)
    | .error e => throw s!"questions.{n}: {e}"
  return { model, state, questions }

instance : Lean.ToJson Request := ⟨toJson⟩
instance : Lean.FromJson Request := ⟨fromJson?⟩

end Request

/-- An answer as it comes off the wire. Probabilities are not checked against the question. -/
inductive Answer where
  /-- Probability that the answer is "true". -/
  | noul (p : Float)
  /-- The most likely option, the model's confidence, and a probability per option name. -/
  | choice (choice : String) (confidence : Float) (probabilities : List (String × Float))
  /-- Expected score (fractional), confidence, the level texts and a probability per level index.
  Keys of `legend` and `probabilities` are the level indices as decimal strings. -/
  | score (score : Float) (confidence : Float) (legend : List (String × String))
      (probabilities : List (String × Float))
  deriving Inhabited

namespace Answer

private def num (j : Json) (key : String) : Except String Float := do
  match ← j.getObjVal? key with
  | .num n => return n.toFloat
  | other => throw s!"'{key}': expected a number, got {other.compress}"

private def numMap (j : Json) (key : String) : Except String (List (String × Float)) := do
  let o ← (← j.getObjVal? key).getObj?
  o.toList.mapM fun (k, v) =>
    match v with
    | .num n => pure (k, n.toFloat)
    | other => throw s!"'{key}.{k}': expected a number, got {other.compress}"

/-- Decode from the wire shape. An unknown `type` (for example `box`) is an error. -/
def fromJson? (j : Json) : Except String Answer := do
  let type ← (← j.getObjVal? "type").getStr?
  match type with
  | "noul" => return .noul (← num j "noul")
  | "choice" =>
    return .choice (← (← j.getObjVal? "choice").getStr?) (← num j "confidence")
      (← numMap j "probabilities")
  | "score" =>
    let legend ← match (j.getObjVal? "legend").toOption with
      | none | some .null => pure []
      | some l => do
        (← l.getObj?).toList.mapM fun (k, v) => do pure (k, ← v.getStr?)
    return .score (← num j "score") (← num j "confidence") legend (← numMap j "probabilities")
  | other => throw s!"unsupported answer type '{other}'"

private def floatJson (x : Float) : Json := Lean.toJson x

/-- Encode to the wire shape. -/
def toJson : Answer → Json
  | .noul p => Json.mkObj [("type", "noul"), ("noul", floatJson p)]
  | .choice c conf probs =>
    Json.mkObj [("type", "choice"), ("choice", c), ("confidence", floatJson conf),
                ("probabilities", Json.mkObj (probs.map fun (k, v) => (k, floatJson v)))]
  | .score s conf legend probs =>
    Json.mkObj [("type", "score"), ("score", floatJson s), ("confidence", floatJson conf),
                ("legend", Json.mkObj (legend.map fun (k, v) => (k, Json.str v))),
                ("probabilities", Json.mkObj (probs.map fun (k, v) => (k, floatJson v)))]

instance : Lean.ToJson Answer := ⟨toJson⟩
instance : Lean.FromJson Answer := ⟨fromJson?⟩

end Answer

/-- Token counts reported by the API. -/
structure Usage where
  /-- Tokens read. -/
  inputTokens : Nat := 0
  /-- Tokens produced. -/
  outputTokens : Nat := 0
  deriving BEq, Repr, Inhabited

namespace Usage

/-- Decode `{"input_tokens": n, "output_tokens": m}`. -/
def fromJson? (j : Json) : Except String Usage := do
  return { inputTokens := ← (← j.getObjVal? "input_tokens").getNat?,
           outputTokens := ← (← j.getObjVal? "output_tokens").getNat? }

/-- Encode to the wire shape. -/
def toJson (u : Usage) : Json :=
  Json.mkObj [("input_tokens", u.inputTokens), ("output_tokens", u.outputTokens)]

instance : Lean.ToJson Usage := ⟨toJson⟩
instance : Lean.FromJson Usage := ⟨fromJson?⟩

end Usage

/-- The `200` body of `POST /v1/systemone`. -/
structure Response where
  /-- The model that answered. -/
  model : String
  /-- Answers by question name. -/
  answers : List (String × Answer)
  /-- Token usage. Zero when the server omits it. -/
  usage : Usage := {}
  deriving Inhabited

namespace Response

/-- Decode from the wire shape, reporting where a mismatch is. -/
def fromJson? (j : Json) : Except Error Response := do
  let model ← Error.liftDecode ["model"] do (← j.getObjVal? "model").getStr?
  let as ← Error.liftDecode ["answers"] do (← j.getObjVal? "answers").getObj?
  let answers ← as.toList.mapM fun (n, a) => do
    pure (n, ← Error.liftDecode ["answers", n] (Answer.fromJson? a))
  let usage ← match (j.getObjVal? "usage").toOption with
    | none | some .null => pure {}
    | some u => Error.liftDecode ["usage"] (Usage.fromJson? u)
  return { model, answers, usage }

/-- Parse a response body. -/
def parse (body : String) : Except Error Response := do
  fromJson? (← Error.liftDecode [] (Json.parse body))

/-- Encode to the wire shape. -/
def toJson (r : Response) : Json :=
  Json.mkObj [("model", r.model),
              ("answers", Json.mkObj (r.answers.map fun (n, a) => (n, a.toJson))),
              ("usage", r.usage.toJson)]

/-- Look an answer up by question name. -/
def answer? (r : Response) (name : String) : Option Answer :=
  r.answers.lookup name

instance : Lean.ToJson Response := ⟨toJson⟩

end Response

end Laguz.Raw
