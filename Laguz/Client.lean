import Laguz.Decode
import Laguz.Transport

/-!
# Client

`Client.fromEnv` reads the configuration from the environment, `Client.systemOne` asks typed
questions and `Client.models` lists the model names. `Client.systemOneRaw` is the same call on the
untyped `Raw` layer.

Every call returns `IO (Except Error α)`. `IO.ofExcept` turns that into a plain `IO α`:

```
let r ← IO.ofExcept (← client.systemOne state questions)
```
-/

namespace Laguz

open Lean (Json)

/-- Client configuration. -/
structure Config where
  /-- The API key. Sent as a bearer token and nowhere else. -/
  apiKey : String
  /-- API root, without a trailing slash. -/
  baseUrl : String := "https://api.typesafe.ai"
  /-- Model name. -/
  model : String := "jev-latest"
  /-- Timeout for one request, in seconds. Used by the default curl transport. -/
  timeoutS : Nat := 30
  /-- How many times to try again after a transport failure, a `429` or a `5xx`. There is no
  backoff. -/
  retries : Nat := 1
  /-- Send `TypeSafe-Danger-Zone-Long-Context: true`. -/
  longContext : Bool := false
  /-- The transport. `none` means `Transport.curl timeoutS`. -/
  transport : Option Transport := none

/-- A configured client. -/
structure Client where
  /-- The configuration this client was built from. -/
  config : Config

namespace Client

/-- A client for `apiKey` with the default configuration. -/
def ofKey (apiKey : String) : Client := { config := { apiKey } }

/--
Read the configuration from the environment:

* `TYPESAFE_API_KEY` (required),
* `TYPESAFE_BASE_URL` (default `https://api.typesafe.ai`),
* `TYPESAFE_MODEL` (default `jev-latest`).

Returns `Error.missingApiKey` when the key is unset or empty.
-/
def fromEnv? : IO (Except Error Client) := do
  let nonEmpty (name : String) : IO (Option String) := do
    return (← IO.getEnv name).filter (!·.trimAscii.isEmpty)
  match ← nonEmpty "TYPESAFE_API_KEY" with
  | none => return .error .missingApiKey
  | some apiKey =>
    let dflt : Config := { apiKey }
    let baseUrl := ((← nonEmpty "TYPESAFE_BASE_URL").getD dflt.baseUrl)
    let baseUrl := (baseUrl.dropEndWhile (· == '/')).toString
    let model := (← nonEmpty "TYPESAFE_MODEL").getD dflt.model
    return .ok { config := { apiKey, baseUrl, model } }

/-- `Client.fromEnv?`, throwing an `IO` error when the key is missing. -/
def fromEnv : IO Client := do
  IO.ofExcept (← fromEnv?)

/-- The transport in use. -/
def transport (c : Client) : Transport :=
  c.config.transport.getD (Transport.curl c.config.timeoutS)

/-- Request headers. This is the only place the API key is used. -/
def headers (c : Client) : List (String × String) :=
  [("Authorization", s!"Bearer {c.config.apiKey}"),
   ("Content-Type", "application/json"),
   ("Accept", "application/json")]
  ++ (if c.config.longContext then [("TypeSafe-Danger-Zone-Long-Context", "true")] else [])

private def ok (status : Nat) : Bool := 200 ≤ status ∧ status < 300

/-- Run `request`, trying again up to `retries` times while it fails in a way worth retrying. -/
private def withRetry (retries : Nat) (request : IO (Except Error (Nat × String))) :
    IO (Except Error (Nat × String)) := do
  let result ← request
  let again := match result with
    | .error (.transport _) => true
    | .ok (status, _) => status == 429 || status ≥ 500
    | _ => false
  match retries with
  | n + 1 => if again then withRetry n request else return result
  | 0 => return result

/--
`POST /v1/systemone` on the untyped layer: the questions are whatever `questions` holds, and the
answers come back unchecked. `model` defaults to the configured one.
-/
def systemOneRaw (c : Client) (state : Json) (questions : List (String × Raw.Question))
    (model : Option String := none) : IO (Except Error Raw.Response) := do
  let req : Raw.Request := { model := model.getD c.config.model, state, questions }
  let send := c.transport.post s!"{c.config.baseUrl}/v1/systemone" c.headers req.toJson.compress
  match ← withRetry c.config.retries send with
  | .error e => return .error e
  | .ok (status, body) =>
    if ok status then return Raw.Response.parse body
    else return .error (Error.ofHttp status body)

/--
Ask the questions `qs` about `state`. The response type is computed from the questions:

```
let r ← IO.ofExcept (← client.systemOne "I was charged twice." (questions! { tone := toneQ }))
(r.get "tone").choice   -- one of toneQ's options, with the proof
```

`h` says that there is at least one question and that the names are distinct. `decide` finds it
when the names are literals. For names known only at runtime use `Client.systemOne?`.
-/
def systemOne {ss : Named} (c : Client) (state : Json) (qs : Questions ss)
    (_h : ss ≠ [] ∧ (ss.map Prod.fst).Nodup := by decide) : IO (Except Error (Response ss)) := do
  match ← c.systemOneRaw state qs.toRaw with
  | .error e => return .error e
  | .ok raw => return Response.ofRaw ss raw

/-- Runtime-checked `Client.systemOne`: `Error.invariant` when there are no questions or two share
a name. -/
def systemOne? {ss : Named} (c : Client) (state : Json) (qs : Questions ss) :
    IO (Except Error (Response ss)) :=
  if h : ss ≠ [] ∧ (ss.map Prod.fst).Nodup then c.systemOne state qs h
  else pure (.error (.invariant "systemOne needs at least one question and distinct names"))

/--
Pull model names out of the `GET /v1/models` body. The shape is undocumented, so this accepts an
array, or an object holding one under `data` or `models`, whose entries are strings or objects
with an `id` or `name`.
-/
def decodeModels (j : Json) : Except Error (Array String) := do
  let entries ← match j with
    | .arr xs => pure xs
    | other =>
      match (other.getObjVal? "data").toOption <|> (other.getObjVal? "models").toOption with
      | some (.arr xs) => pure xs
      | _ => throw (.decode [] "expected a list of models")
  entries.mapM fun
    | .str s => pure s
    | entry =>
      match (entry.getObjVal? "id").toOption <|> (entry.getObjVal? "name").toOption with
      | some (.str s) => pure s
      | _ => throw (.decode [] s!"expected a model name, got {entry.compress}")

/-- `GET /v1/models`: the model names. -/
def models (c : Client) : IO (Except Error (Array String)) := do
  match ← withRetry c.config.retries (c.transport.get s!"{c.config.baseUrl}/v1/models" c.headers) with
  | .error e => return .error e
  | .ok (status, body) =>
    if ok status then
      return do decodeModels (← Error.liftDecode [] (Json.parse body))
    else return .error (Error.ofHttp status body)

end Client

end Laguz
