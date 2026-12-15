import Laguz

/-!
Offline test runner: no network, no API key. Run from the repo root with `just test`.
-/

open Lean (Json)
open Laguz

/-- Collects results so that every test runs even after a failure. -/
structure T where
  passed : Nat := 0
  failed : Nat := 0

abbrev TestM := StateT T IO

def check (name : String) (ok : Bool) (detail : String := "") : TestM Unit := do
  if ok then
    modify fun t => { t with passed := t.passed + 1 }
  else
    modify fun t => { t with failed := t.failed + 1 }
    IO.eprintln s!"FAIL {name}{if detail.isEmpty then "" else ": " ++ detail}"

def fixture (name : String) : IO String :=
  IO.FS.readFile (System.FilePath.mk "tests" / "fixtures" / name)

def fixtureJson (name : String) : IO Json := do
  IO.ofExcept (Json.parse (← fixture name))

def approx (x y : Float) : Bool := (x - y).abs < 1e-9

/-! ## M1: Raw layer -/

def exampleRequest : Raw.Request where
  model := "jev-latest"
  state := "I was charged twice for my subscription this month. Please refund the extra charge."
  questions := [
    ("tone", .choice "What is the tone of this message?"
      [("angry", "An upset or hostile message"),
       ("calm", "A neutral or polite message"),
       ("excited", "An enthusiastic or eager message")]),
    ("urgency", .score "How urgent is this message?"
      #["Can wait", "Needs attention this week", "Needs attention today"])]

def rawTests : TestM Unit := do
  -- golden: request
  let want ← fixtureJson "request.json"
  check "raw: request encodes to the fixture" (exampleRequest.toJson == want)
    exampleRequest.toJson.compress
  match Raw.Request.fromJson? want with
  | .ok r => check "raw: request round-trips" (r.toJson == want)
  | .error e => check "raw: request decodes" false e
  -- golden: response
  let body ← fixture "response.json"
  match Raw.Response.parse body with
  | .error e => check "raw: response decodes" false (toString e)
  | .ok r =>
    check "raw: response model" (r.model == "jev-latest")
    check "raw: response usage" (r.usage == { inputTokens := 120, outputTokens := 12 })
    check "raw: response answer count" (r.answers.length == 2)
    match r.answer? "tone" with
    | some (.choice c conf probs) =>
      check "raw: tone choice" (c == "calm")
      check "raw: tone confidence" (approx conf 0.7)
      check "raw: tone probabilities"
        ((probs.lookup "calm").any (approx · 0.8) && probs.length == 3)
    | _ => check "raw: tone is a choice" false
    match r.answer? "urgency" with
    | some (.score s conf legend probs) =>
      check "raw: urgency score" (approx s 1.7 && approx conf 0.55)
      check "raw: urgency legend" (legend.lookup "2" == some "Needs attention today")
      check "raw: urgency probabilities" ((probs.lookup "2").any (approx · 0.8))
    | _ => check "raw: urgency is a score" false
    -- compared as text: `JsonNumber` equality is on mantissa/exponent, not on value
    check "raw: response round-trips"
      (r.toJson.compress == (← fixtureJson "response.json").compress)
      r.toJson.compress
  -- noul, both directions
  let nq := Raw.Question.noul "Is it a refund request?" (some ("asks for money back", "does not"))
  check "raw: noul question round-trips" ((Raw.Question.fromJson? nq.toJson).toOption == some nq)
  let bare := Raw.Question.noul "Is it?"
  check "raw: noul without criteria has no criteria key"
    ((bare.toJson.getObjVal? "criteria").toOption.isNone)
  match Raw.Answer.fromJson? (Json.mkObj [("type", "noul"), ("noul", (0.25 : Float) |> Lean.toJson)]) with
  | .ok (.noul p) => check "raw: noul answer" (approx p 0.25)
  | _ => check "raw: noul answer decodes" false
  -- decode failures carry a path
  match Raw.Response.parse "{\"model\":\"m\",\"answers\":{\"q\":{\"type\":\"box\"}}}" with
  | .error (.decode path _) => check "raw: unsupported answer type path" (path == ["answers", "q"])
  | _ => check "raw: unsupported answer type is a decode error" false
  match Raw.Response.parse "not json" with
  | .error (.decode _ _) => check "raw: invalid JSON is a decode error" true
  | _ => check "raw: invalid JSON is a decode error" false

def errorTests : TestM Unit := do
  match Error.ofHttp 400 (← fixture "error-400.json") with
  | .badRequest detail =>
    check "error: 400 detail" (detail == Json.str "questions must contain at least one entry")
  | e => check "error: 400 is badRequest" false (toString e)
  match Error.ofHttp 400 "{\"detail\": {\"code\": \"too_long\"}}" with
  | .badRequest detail =>
    check "error: 400 object detail" (detail == Json.mkObj [("code", "too_long")])
  | e => check "error: 400 object detail is badRequest" false (toString e)
  match Error.ofHttp 422 (← fixture "error-422.json") with
  | .validation items =>
    check "error: 422 item count" (items.size == 2)
    check "error: 422 first item"
      (items[0]!.msg == "Field required" && items[0]!.type == "missing"
        && items[0]!.loc == #[Json.str "body", "questions", "tone", "criteria"]
        && items[0]!.input?.isSome && items[0]!.ctx?.isNone)
    check "error: 422 second item"
      (items[1]!.input? == some (3 : Json)
        && items[1]!.ctx? == some (Json.mkObj [("expected", "string")]))
    check "error: 422 message"
      ((toString (Error.validation items)).startsWith
        "validation error (422): body.questions.tone.criteria: Field required (missing)")
  | e => check "error: 422 is validation" false (toString e)
  check "error: 401 keeps status and body" (Error.ofHttp 401 "nope" == .http 401 "nope")
  check "error: 400 with a non-JSON body falls back" (Error.ofHttp 400 "<html>" == .http 400 "<html>")
  check "error: 422 with an odd shape falls back"
    (Error.ofHttp 422 "{\"detail\":[1]}" == .http 422 "{\"detail\":[1]}")

/-! ## M2: transport -/

def secretKey := "sk-test-DO-NOT-LEAK-1234567890"

def transportTests : TestM Unit := do
  let headers := [("Authorization", s!"Bearer {secretKey}"), ("Content-Type", "application/json")]
  -- the key reaches curl through the stdin config and nowhere else
  check "transport: argv has no key"
    (Transport.curlArgs.all fun a => (a.splitOn secretKey).length == 1)
  check "transport: argv has no URL, header or body"
    (Transport.curlArgs == #["-q", "-sS", "-K", "-"])
  match Transport.curlConfig "https://api.example/v1/systemone" headers (some "{\"a\":\"b\\n\"}") 7 with
  | .error e => check "transport: config builds" false (toString e)
  | .ok cfg =>
    let has (needle : String) : Bool := (cfg.splitOn needle).length > 1
    check "transport: config carries the key" (has s!"header = \"Authorization: Bearer {secretKey}\"")
    check "transport: config url" (has "url = \"https://api.example/v1/systemone\"")
    check "transport: config timeout" (has "max-time = 7")
    check "transport: config POST" (has "request = \"POST\"")
    check "transport: config body is escaped"
      (has "data-binary = \"{\\\"a\\\":\\\"b\\\\n\\\"}\"") cfg
    check "transport: config asks for the status" (has "write-out = \"\\n%{http_code}\"")
  match Transport.curlConfig "u" headers none 30 with
  | .ok cfg =>
    check "transport: GET has no body"
      ((cfg.splitOn "request = \"GET\"").length > 1 && (cfg.splitOn "data-binary").length == 1)
  | .error e => check "transport: GET config builds" false (toString e)
  match Transport.curlConfig "u" [("X-Evil", "a\r\nInjected: 1")] none 30 with
  | .error (.invariant _) => check "transport: header injection rejected" true
  | _ => check "transport: header injection rejected" false
  -- status parsing
  check "transport: status split" ((Transport.parseCurlOutput "{}\n200").toOption == some (200, "{}"))
  check "transport: body keeps its newlines"
    ((Transport.parseCurlOutput "a\nb\n\n500").toOption == some (500, "a\nb\n"))
  check "transport: missing status"
    (match Transport.parseCurlOutput "oops" with | .error (.transport _) => true | _ => false)
  -- a missing binary is a transport error, and the message does not echo the key
  match ← (Transport.curl (bin := "laguz-no-such-curl")).post "http://127.0.0.1:1/" headers "{}" with
  | .error (.transport msg) =>
    check "transport: missing curl" ((msg.splitOn "laguz-no-such-curl").length > 1)
    check "transport: missing curl message has no key" ((msg.splitOn secretKey).length == 1)
  | _ => check "transport: missing curl is Error.transport" false
  -- mock
  let m := Transport.mock fun url body => (201, s!"{url}|{body}")
  check "transport: mock post" ((← m.post "u" [] "b").toOption == some (201, "u|b"))
  check "transport: mock get" ((← m.get "u" []).toOption == some (201, "u|"))

/-- Needs a real `curl` on PATH but no network: reads a local file through the stdin config. -/
def curlTests : TestM Unit := do
  let cwd ← IO.currentDir
  let url := s!"file://{cwd}/tests/fixtures/error-400.json"
  match ← (Transport.curl (timeoutS := 5)).get url [("Authorization", s!"Bearer {secretKey}")] with
  | .ok (status, body) =>
    check "curl: file URL has no HTTP status" (status == 0)
    check "curl: body comes back intact" (body == (← fixture "error-400.json"))
  | .error e => check "curl: local read works" false (toString e)
  match ← (Transport.curl (timeoutS := 5)).post "http://127.0.0.1:1/" [] "{}" with
  | .error (.transport msg) =>
    check "curl: connection failure is Error.transport" ((msg.splitOn "curl exited").length > 1) msg
  | _ => check "curl: connection failure is Error.transport" false

/-! ## M3: typed layer -/

def toneQ := Q.choiceWith
  [("angry", "An upset or hostile message"),
   ("calm", "A neutral or polite message"),
   ("excited", "An enthusiastic or eager message")]
  "What is the tone of this message?"
def urgencyQ := Q.score #v["Can wait", "Needs attention this week", "Needs attention today"]
  "How urgent is this message?"
def refundQ := Q.noul "Does the message ask for a refund?"

def triage := questions! { tone := toneQ, urgency := urgencyQ }

/-- Send `qs` through `t` and decode against the same index, like the client does. -/
def ask {ss : Named} (t : Transport) (qs : Questions ss) : IO (Except Error (Response ss)) := do
  let req : Raw.Request := { model := "jev-latest", state := "s", questions := qs.toRaw }
  match ← t.post "mock://v1/systemone" [] req.toJson.compress with
  | .error e => return .error e
  | .ok (200, body) => return Response.parse ss body
  | .ok (status, body) => return .error (Error.ofHttp status body)

/-- Typed answers to the wire form and back. -/
def viaRaw {ss : Named} (as : Answers ss) : Except Error (Answers ss) :=
  Answers.ofRaw ss as.toRaw

def isDecodeAt {α : Type} (path : List String) : Except Error α → Bool
  | .error (.decode p _) => p == path
  | _ => false

def typedTests : TestM Unit := do
  -- the typed request is the fixture request
  let req : Raw.Request :=
    { model := "jev-latest",
      state := "I was charged twice for my subscription this month. Please refund the extra charge.",
      questions := triage.toRaw }
  check "typed: request encodes to the fixture" (req.toJson == (← fixtureJson "request.json"))
  -- the fixture response decodes into typed answers
  let body ← fixture "response.json"
  let seen ← IO.mkRef ""
  let t : Transport :=
    { post := fun _ _ b => do seen.set b; pure (.ok (200, body)),
      get := fun _ _ => pure (.ok (200, body)) }
  match ← ask t triage with
  | .error e => check "typed: fixture response decodes" false (toString e)
  | .ok r =>
    check "typed: model and usage" (r.model == "jev-latest" && r.usage.inputTokens == 120)
    -- `.choice` is a subtype of the options; `.val` forgets the proof
    let tone : { s : String // s ∈ ["angry", "calm", "excited"] } := (r.get "tone").choice
    check "typed: tone choice" (tone.val == "calm")
    check "typed: tone confidence" (approx (r.get "tone").confidence 0.7)
    check "typed: tone prob by name" (approx ((r.get "tone").prob "angry") 0.15)
    check "typed: tone probabilities are in option order"
      ((r.get "tone").probabilities.map Prod.fst == ["angry", "calm", "excited"]
        && approx ((r.get "tone").probAt ⟨2, by decide⟩) 0.05)
    check "typed: urgency score" (approx (r.get "urgency").score 1.7)
    check "typed: urgency prob by level" (approx ((r.get "urgency").prob 2) 0.8)
    -- typed → raw → typed
    match viaRaw r.answers with
    | .ok again =>
      check "typed: answers round-trip through Raw"
        ((again.get "tone").choice.val == "calm" && approx (again.get "urgency").score 1.7
          && approx ((again.get "urgency").prob 0) 0.1)
    | .error e => check "typed: answers round-trip through Raw" false (toString e)
  check "typed: mock saw the encoded questions" (((← seen.get).splitOn "\"urgency\"").length > 1)
  -- mismatches
  let answering (answers : String) : Transport :=
    Transport.mock fun _ _ => (200, "{\"model\":\"m\",\"answers\":" ++ answers ++ "}")
  let toneOnly := questions! { tone := toneQ }
  check "typed: a choice outside the options is a decode error"
    (isDecodeAt ["answers", "tone", "choice"] (← ask (answering
      "{\"tone\":{\"type\":\"choice\",\"choice\":\"furious\",\"confidence\":0.9,\"probabilities\":{\"angry\":0.1,\"calm\":0.8,\"excited\":0.1}}}") toneOnly))
  check "typed: a missing option probability is a decode error"
    (isDecodeAt ["answers", "tone", "probabilities"] (← ask (answering
      "{\"tone\":{\"type\":\"choice\",\"choice\":\"calm\",\"confidence\":0.9,\"probabilities\":{\"angry\":0.1,\"calm\":0.9}}}") toneOnly))
  check "typed: an extra option probability is a decode error"
    (isDecodeAt ["answers", "tone", "probabilities"] (← ask (answering
      "{\"tone\":{\"type\":\"choice\",\"choice\":\"calm\",\"confidence\":0.9,\"probabilities\":{\"angry\":0.1,\"calm\":0.8,\"excited\":0.05,\"bored\":0.05}}}") toneOnly))
  check "typed: a missing answer is a decode error"
    (isDecodeAt ["answers", "tone"] (← ask (answering "{}") toneOnly))
  check "typed: the wrong answer type is a decode error"
    (isDecodeAt ["answers", "tone", "type"] (← ask (answering
      "{\"tone\":{\"type\":\"noul\",\"noul\":0.5}}") toneOnly))
  let urgencyOnly := questions! { "urgency" := urgencyQ }
  check "typed: score levels must match the scale"
    (isDecodeAt ["answers", "urgency", "probabilities"] (← ask (answering
      "{\"urgency\":{\"type\":\"score\",\"score\":1,\"confidence\":0.5,\"probabilities\":{\"0\":0.5,\"1\":0.5}}}") urgencyOnly))
  check "typed: an extra score level is a decode error"
    (isDecodeAt ["answers", "urgency", "probabilities"] (← ask (answering
      "{\"urgency\":{\"type\":\"score\",\"score\":1,\"confidence\":0.5,\"probabilities\":{\"0\":0.25,\"1\":0.25,\"2\":0.25,\"3\":0.25}}}") urgencyOnly))
  let refundOnly := questions! { refund := refundQ }
  check "typed: a noul outside [0, 1] is a decode error"
    (isDecodeAt ["answers", "refund", "noul"] (← ask (answering
      "{\"refund\":{\"type\":\"noul\",\"noul\":1.5}}") refundOnly))
  match ← ask (answering "{\"refund\":{\"type\":\"noul\",\"noul\":0.9},\"other\":{\"type\":\"noul\",\"noul\":0.1}}") refundOnly with
  | .ok r => check "typed: noul decodes, unasked answers are ignored" (approx (r.get "refund").noul 0.9)
  | .error e => check "typed: noul decodes" false (toString e)
  check "typed: HTTP errors pass through"
    ((← ask (Transport.mock fun _ _ => (422, "{\"detail\":[]}")) refundOnly).toOption.isNone)
  -- decodeAnswers on the bare `answers` object
  let answersJson ← IO.ofExcept ((← fixtureJson "response.json").getObjVal? "answers")
  match decodeAnswers [("urgency", .score 3), ("tone", .choice ["angry", "calm", "excited"])] answersJson with
  | .ok as => check "typed: decodeAnswers" ((as.get "tone").choice.val == "calm")
  | .error e => check "typed: decodeAnswers" false (toString e)
  check "typed: decodeAnswers mismatch"
    (isDecodeAt ["tone", "choice"] (decodeAnswers [("tone", .choice ["yes", "no"])] answersJson))
  -- wire form of the questions
  check "typed: bare noul has no criteria" (refundQ.toRaw == .noul "Does the message ask for a refund?" none)
  check "typed: noul criteria"
    ((Q.noul "q" (onTrue := some "yes")).toRaw == .noul "q" (some ("yes", .null)))
  check "typed: choice without descriptions sends nulls"
    ((Q.choice ["a", "b"] "q").toRaw == .choice "q" [("a", .null), ("b", .null)])
  -- runtime constructors
  check "typed: choice? accepts a valid list" (Q.choice? ["a", "b"] "q").toOption.isSome
  let isInvariant {α : Type} : Except Error α → Bool
    | .error (.invariant _) => true
    | _ => false
  check "typed: choice? rejects no options" (isInvariant (Q.choice? [] "q"))
  check "typed: choice? rejects duplicates" (isInvariant (Q.choice? ["a", "b", "a"] "q"))
  check "typed: choice? accepts 255 options"
    (Q.choice? ((List.range 255).map toString) "q").toOption.isSome
  check "typed: choice? rejects 256 options"
    (isInvariant (Q.choice? ((List.range 256).map toString) "q"))
  check "typed: score? accepts 10 levels"
    (Q.score? ((Array.range 10).map toString) "q").toOption.isSome
  check "typed: score? rejects 0 and 11 levels"
    (isInvariant (Q.score? #[] "q") && isInvariant (Q.score? ((Array.range 11).map toString) "q"))
  -- question sets assembled at runtime
  match Q.choice? ["x", "y"] "Which?" with
  | .error e => check "typed: runtime question builds" false (toString e)
  | .ok q =>
    let ⟨ss, qs⟩ := Questions.ofList [("pick", ⟨_, q⟩), ("refund", ⟨_, refundQ⟩)]
    check "typed: ofList index" (ss == [("pick", .choice ["x", "y"]), ("refund", .noul)])
    check "typed: ofList wire form" (qs.toRaw.map Prod.fst == ["pick", "refund"])

/-! ## M4: client -/

/-- A transport that records what it was asked and answers with a fixed status and body. -/
def recorder (status : Nat) (body : String) :
    IO (Transport × IO.Ref (List (String × List (String × String) × String))) := do
  let log ← IO.mkRef []
  let t : Transport :=
    { post := fun url hs b => do log.modify (· ++ [(url, hs, b)]); pure (.ok (status, body)),
      get := fun url hs => do log.modify (· ++ [(url, hs, "")]); pure (.ok (status, body)) }
  return (t, log)

def clientWith (t : Transport) (longContext := false) : Client :=
  { config := { apiKey := secretKey, baseUrl := "https://api.test", transport := some t,
                longContext } }

def clientTests : TestM Unit := do
  let state : Json :=
    "I was charged twice for my subscription this month. Please refund the extra charge."
  let (t, log) ← recorder 200 (← fixture "response.json")
  match ← (clientWith t).systemOne state triage with
  | .error e => check "client: systemOne decodes" false (toString e)
  | .ok r =>
    check "client: systemOne answers"
      ((r.get "tone").choice.val == "calm" && approx (r.get "urgency").score 1.7)
  match ← log.get with
  | [(url, hs, body)] =>
    check "client: systemOne URL" (url == "https://api.test/v1/systemone")
    check "client: bearer header" (hs.lookup "Authorization" == some s!"Bearer {secretKey}")
    check "client: JSON content type" (hs.lookup "Content-Type" == some "application/json")
    check "client: no long-context header by default"
      (hs.lookup "TypeSafe-Danger-Zone-Long-Context" == none)
    check "client: body is the fixture request"
      ((Json.parse body).toOption == some (← fixtureJson "request.json"))
  | calls => check "client: exactly one request" false s!"{calls.length} requests"
  -- long context
  let (t, log) ← recorder 200 (← fixture "response.json")
  discard <| (clientWith t (longContext := true)).systemOne state triage
  check "client: long-context header"
    (((← log.get).head?.bind fun (_, hs, _) => hs.lookup "TypeSafe-Danger-Zone-Long-Context")
      == some "true")
  -- errors
  let failing (status : Nat) (body : String) : IO (Except Error (Response _)) :=
    (clientWith (Transport.mock fun _ _ => (status, body))).systemOne state triage
  check "client: 400 is badRequest"
    (match ← failing 400 (← fixture "error-400.json") with
      | .error (.badRequest _) => true | _ => false)
  check "client: 422 is validation"
    (match ← failing 422 (← fixture "error-422.json") with
      | .error (.validation items) => items.size == 2 | _ => false)
  check "client: 401 keeps status and body"
    (match ← failing 401 "{\"error\":\"unauthorized\"}" with
      | .error (.http 401 body) => body == "{\"error\":\"unauthorized\"}" | _ => false)
  check "client: a 200 that is not JSON is a decode error"
    (match ← failing 200 "<html>" with | .error (.decode _ _) => true | _ => false)
  let down : Transport :=
    { post := fun _ _ _ => pure (.error (.transport "connection refused")),
      get := fun _ _ => pure (.error (.transport "connection refused")) }
  match ← (clientWith down).systemOne state triage with
  | .error e =>
    check "client: transport errors pass through" (e == .transport "connection refused")
    check "client: error text has no key" (((toString e).splitOn secretKey).length == 1)
  | .ok _ => check "client: transport errors pass through" false
  -- one retry by default, on transport failures, 429 and 5xx only
  let flaky (failure : Except Error (Nat × String)) : IO (Transport × IO.Ref Nat) := do
    let calls ← IO.mkRef 0
    let body ← fixture "response.json"
    let answer : IO (Except Error (Nat × String)) := do
      calls.modify (· + 1)
      return if (← calls.get) == 1 then failure else .ok (200, body)
    return ({ post := fun _ _ _ => answer, get := fun _ _ => answer }, calls)
  let (t, calls) ← flaky (.ok (503, "busy"))
  check "client: a 503 is retried" ((← (clientWith t).systemOne state triage).toOption.isSome)
  check "client: the retry is a second request" ((← calls.get) == 2)
  let (t, _) ← flaky (.error (.transport "reset"))
  check "client: a transport failure is retried"
    ((← (clientWith t).systemOne state triage).toOption.isSome)
  let (t, calls) ← flaky (.ok (400, "{\"detail\":\"no\"}"))
  check "client: a 400 is not retried"
    ((← (clientWith t).systemOne state triage).toOption.isNone && (← calls.get) == 1)
  let (t, calls) ← recorder 500 "boom"
  discard <| (clientWith t).systemOne state triage
  check "client: retries are bounded" ((← calls.get).length == 2)
  -- runtime-checked variant
  let dup := questions! { a := refundQ, a := refundQ }
  let (t, log) ← recorder 200 "{}"
  check "client: systemOne? rejects duplicate names"
    (match ← (clientWith t).systemOne? state dup with | .error (.invariant _) => true | _ => false)
  check "client: systemOne? rejects an empty question list"
    (match ← (clientWith t).systemOne? state Questions.nil with
      | .error (.invariant _) => true | _ => false)
  check "client: rejected requests are never sent" ((← log.get).isEmpty)
  let (t, _) ← recorder 200 (← fixture "response.json")
  check "client: systemOne? accepts a valid list"
    ((← (clientWith t).systemOne? state triage).toOption.isSome)
  -- raw call
  let (t, log) ← recorder 200 (← fixture "response.json")
  match ← (clientWith t).systemOneRaw state exampleRequest.questions (model := some "jev-next") with
  | .ok raw => check "client: systemOneRaw answers" (raw.answers.length == 2)
  | .error e => check "client: systemOneRaw decodes" false (toString e)
  check "client: systemOneRaw model override"
    (((← log.get).head?.map fun (_, _, b) => (b.splitOn "\"model\":\"jev-next\"").length > 1)
      == some true)
  -- models
  let models (body : String) : IO (Option (Array String)) := do
    let (t, _) ← recorder 200 body
    return (← (clientWith t).models).toOption
  check "client: models as strings" ((← models "[\"jev-latest\",\"jev-1\"]") == some #["jev-latest", "jev-1"])
  check "client: models under data with ids"
    ((← models "{\"object\":\"list\",\"data\":[{\"id\":\"jev-latest\"},{\"id\":\"jev-1\"}]}")
      == some #["jev-latest", "jev-1"])
  check "client: models under models with names"
    ((← models "{\"models\":[{\"name\":\"jev-latest\"}]}") == some #["jev-latest"])
  check "client: models with an unknown shape" ((← models "{\"count\":2}") == none)
  let (t, log) ← recorder 200 "[]"
  discard <| (clientWith t).models
  check "client: models URL"
    (((← log.get).head?.map fun (url, _, _) => url) == some "https://api.test/v1/models")
  check "client: models error"
    (match ← (clientWith (Transport.mock fun _ _ => (500, "boom"))).models with
      | .error (.http 500 "boom") => true | _ => false)

def main : IO UInt32 := do
  let tests : TestM Unit := do
    rawTests
    errorTests
    transportTests
    curlTests
    typedTests
    clientTests
  let ((), t) ← tests.run {}
  IO.println s!"laguz tests: {t.passed} passed, {t.failed} failed"
  return if t.failed == 0 then 0 else 1
