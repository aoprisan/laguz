import Laguz
open Laguz

/-!
The README example. Run it against the real API with `just live` (needs `TYPESAFE_API_KEY`).
-/

def tone   := Q.choice ["angry", "calm", "excited"] "What is the tone of this message?"
def urgent := Q.score  #v["Can wait", "This week", "Today"] "How urgent is this?"
def refund := Q.noul   "Does the message ask for a refund?"

def main : IO Unit := do
  let client ← Client.fromEnv            -- TYPESAFE_API_KEY, TYPESAFE_BASE_URL, TYPESAFE_MODEL
  let r ← IO.ofExcept <| ← client.systemOne
    "I was charged twice. Please refund the extra charge."
    (questions! { tone := tone, urgency := urgent, refund := refund })
  IO.println s!"tone    = {r.get "tone" |>.choice.val}"     -- : {s // s ∈ ["angry","calm","excited"]}
  IO.println s!"urgency = {r.get "urgency" |>.score}"       -- expected value over 3 levels
  IO.println s!"refund  = {r.get "refund" |>.noul}"         -- probability of true
