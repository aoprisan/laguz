import Lean.Data.Json

/-!
# Errors

One error type for the whole SDK. HTTP error bodies are decoded here: `400` into
`Error.badRequest`, `422` into `Error.validation`, anything else is kept as status plus raw body.
-/

namespace Laguz

open Lean (Json)

/-- One entry of a `422` response's `detail` array. -/
structure ValidationItem where
  /-- Path to the offending field, e.g. `["body", "questions", "tone"]`. Entries are strings or
  array indices, so they stay as JSON. -/
  loc : Array Json
  /-- Human-readable message. -/
  msg : String
  /-- Machine-readable error kind, e.g. `"missing"`. -/
  type : String
  /-- The rejected input, when the server echoes it. -/
  input? : Option Json := none
  /-- Extra context, when the server sends it. -/
  ctx? : Option Json := none
  deriving BEq, Inhabited

namespace ValidationItem

/-- Decode one `detail` entry. `input` and `ctx` are optional. -/
def fromJson? (j : Json) : Except String ValidationItem := do
  let loc ← (← j.getObjVal? "loc").getArr?
  let msg ← (← j.getObjVal? "msg").getStr?
  let type ← (← j.getObjVal? "type").getStr?
  return { loc, msg, type,
           input? := (j.getObjVal? "input").toOption,
           ctx? := (j.getObjVal? "ctx").toOption }

/-- Encode back to the wire shape. -/
def toJson (v : ValidationItem) : Json :=
  Json.mkObj <|
    [("loc", Json.arr v.loc), ("msg", Json.str v.msg), ("type", Json.str v.type)]
    ++ (v.input?.map fun i => [("input", i)]).getD []
    ++ (v.ctx?.map fun c => [("ctx", c)]).getD []

instance : ToString ValidationItem where
  toString v :=
    let loc := ".".intercalate (v.loc.toList.map fun
      | .str s => s
      | j => j.compress)
    s!"{loc}: {v.msg} ({v.type})"

end ValidationItem

/-- Everything that can go wrong. No constructor ever carries the API key. -/
inductive Error where
  /-- `TYPESAFE_API_KEY` is unset or empty. -/
  | missingApiKey
  /-- The HTTP exchange did not complete: curl missing, curl failed, timeout, garbled output. -/
  | transport (msg : String)
  /-- A non-2xx status with no documented body shape (401, 429, 5xx, ...). -/
  | http (status : Nat) (body : String)
  /-- `400`: application-level validation. `detail` is a string or an object. -/
  | badRequest (detail : Json)
  /-- `422`: request validation. -/
  | validation (items : Array ValidationItem)
  /-- The response did not match what the request asked for. `path` locates the mismatch. -/
  | decode (path : List String) (msg : String)
  /-- A runtime check on non-literal input failed (the `?` constructors). -/
  | invariant (msg : String)
  deriving BEq, Inhabited

namespace Error

instance : ToString Error where
  toString
    | .missingApiKey => "TYPESAFE_API_KEY is not set"
    | .transport msg => s!"transport error: {msg}"
    | .http status body => s!"HTTP {status}: {body}"
    | .badRequest detail => s!"bad request (400): {detail.compress}"
    | .validation items =>
      "validation error (422): " ++ "; ".intercalate (items.toList.map toString)
    | .decode path msg => s!"decode error at {".".intercalate path}: {msg}"
    | .invariant msg => s!"invariant violated: {msg}"

/-- Prefix the path of a `decode` error. Other errors pass through. -/
def atPath (seg : String) : Error → Error
  | .decode path msg => .decode (seg :: path) msg
  | e => e

/-- Turn a `String` failure from `Lean.Json` accessors into `Error.decode` at `path`. -/
def liftDecode {α : Type} (path : List String) : Except String α → Except Error α
  | .ok a => .ok a
  | .error msg => .error (.decode path msg)

/--
Classify a non-2xx response. `400` and `422` bodies are decoded when they have the documented
shape. Everything else, including a `400`/`422` with an unexpected body, keeps status and raw body.
-/
def ofHttp (status : Nat) (body : String) : Error :=
  let detail? : Option Json := do
    let j ← (Json.parse body).toOption
    (j.getObjVal? "detail").toOption
  match status, detail? with
  | 400, some detail => .badRequest detail
  | 422, some (.arr items) =>
    match items.mapM ValidationItem.fromJson? with
    | .ok items => .validation items
    | .error _ => .http status body
  | _, _ => .http status body

end Error

end Laguz
