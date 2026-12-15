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

def main : IO UInt32 := do
  let tests : TestM Unit := do
    rawTests
    errorTests
    transportTests
    curlTests
  let ((), t) ← tests.run {}
  IO.println s!"laguz tests: {t.passed} passed, {t.failed} failed"
  return if t.failed == 0 then 0 else 1
