import Laguz.Error

/-!
# Transport

How bytes get to the API and back. `Transport.curl` shells out to `curl`; `Transport.mock` answers
from a pure function and is what every offline test uses.

The pinned toolchain's `Std.Http` has a server but no client and no TLS, so there is no
`Transport.std` (see `docs/design.md`, "Decisions").
-/

namespace Laguz

/--
An HTTP transport. Both functions return the status code and the response body, or
`Error.transport` when the exchange did not complete. A non-2xx status is *not* an error at this
level: the client turns it into one.
-/
structure Transport where
  /-- `POST url` with the given headers and body. -/
  post : (url : String) → (headers : List (String × String)) → (body : String) →
    IO (Except Error (Nat × String))
  /-- `GET url` with the given headers. -/
  get : (url : String) → (headers : List (String × String)) →
    IO (Except Error (Nat × String))

namespace Transport

/--
A transport that never touches the network. `f url body` returns the status and response body;
`get` calls it with an empty body.
-/
def mock (f : (url : String) → (body : String) → Nat × String) : Transport where
  post url _ body := pure (.ok (f url body))
  get url _ := pure (.ok (f url ""))

/-! ## curl -/

/--
The complete argument vector passed to `curl`. It is a constant: URL, headers (and so the API key)
and body all travel in a config read from stdin (`-K -`), so nothing request-specific shows up in
`ps`. `-q` keeps a user's `~/.curlrc` out of the picture.
-/
def curlArgs : Array String := #["-q", "-sS", "-K", "-"]

#guard curlArgs == #["-q", "-sS", "-K", "-"]

/-- Quote a value for a curl config file. -/
def curlQuote (s : String) : String :=
  let escaped := s.foldl (init := "") fun acc c =>
    match c with
    | '\\' => acc ++ "\\\\"
    | '"' => acc ++ "\\\""
    | '\n' => acc ++ "\\n"
    | '\r' => acc ++ "\\r"
    | '\t' => acc ++ "\\t"
    | c => acc.push c
  "\"" ++ escaped ++ "\""

#guard curlQuote "a\"b\\c\nd" == "\"a\\\"b\\\\c\\nd\""

/--
The curl config fed on stdin. `body? = none` means `GET`. The response is followed by a newline and
the status code, which `parseCurlOutput` splits off again.

A header containing a line break is rejected with `Error.invariant`, since it would inject headers.
-/
def curlConfig (url : String) (headers : List (String × String)) (body? : Option String)
    (timeoutS : Nat) : Except Error String := do
  for (name, value) in headers do
    if (name ++ value).any (fun c => c == '\n' || c == '\r') then
      throw (.invariant s!"header '{name}' contains a line break")
  let headerLines := headers.map fun (name, value) => s!"header = {curlQuote s!"{name}: {value}"}"
  let bodyLines := match body? with
    | some body => ["request = \"POST\"", s!"data-binary = {curlQuote body}"]
    | none => ["request = \"GET\""]
  let lines := [s!"url = {curlQuote url}", s!"max-time = {timeoutS}"]
    ++ headerLines ++ bodyLines ++ ["write-out = \"\\n%{http_code}\""]
  return "\n".intercalate lines ++ "\n"

/-- Split curl's stdout into status code and body. The status is on the last line. -/
def parseCurlOutput (out : String) : Except Error (Nat × String) :=
  match (out.splitOn "\n").reverse with
  | status :: rest@(_ :: _) =>
    match status.trimAscii.toString.toNat? with
    | some code => .ok (code, "\n".intercalate rest.reverse)
    | none => .error (.transport s!"could not read the HTTP status from curl's output")
  | _ => .error (.transport "curl produced no status line")

#guard (parseCurlOutput "{\"a\":1}\n200").toOption == some (200, "{\"a\":1}")
#guard (parseCurlOutput "line1\nline2\n\n422").toOption == some (422, "line1\nline2\n")
#guard (parseCurlOutput "\n204").toOption == some (204, "")
#guard (parseCurlOutput "garbage").toOption.isNone

private def runCurl (bin : String) (timeoutS : Nat) (config : Except Error String) :
    IO (Except Error (Nat × String)) := do
  match config with
  | .error e => return .error e
  | .ok config =>
    try
      let out ← IO.Process.output { cmd := bin, args := curlArgs } (input? := some config)
      if out.exitCode == 0 then
        return parseCurlOutput out.stdout
      else if out.exitCode == 28 then
        return .error (.transport s!"request timed out after {timeoutS}s")
      else
        return .error (.transport
          s!"curl exited with code {out.exitCode}: {out.stderr.trimAscii}")
    catch e =>
      return .error (.transport s!"could not run '{bin}': {e}")

/--
The default transport: spawn `curl` once per request.

* The API key never appears in the process arguments (see `curlArgs`).
* `timeoutS` bounds the whole request (`--max-time`).
* A missing `curl` binary, a non-zero exit and a timeout are all `Error.transport`.

`bin` exists so that a different curl can be chosen, and so tests can point at a missing one.
-/
def curl (timeoutS : Nat := 30) (bin : String := "curl") : Transport where
  post url headers body := runCurl bin timeoutS (curlConfig url headers (some body) timeoutS)
  get url headers := runCurl bin timeoutS (curlConfig url headers none timeoutS)

end Transport

end Laguz
