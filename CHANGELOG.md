# Changelog

## 0.1.0 (2026-12-15)

First release. Lean `v4.37.0`, no dependencies beyond Lean core and `curl` on PATH.

- Typed layer: `Spec`, `Q`, `Answer`. A `choice` answer is a member of the options asked, with the
  proof. A `score` answer has one probability per level.
- `Questions` and `Answers` indexed by name and spec, the `questions! { ... }` macro, and
  `Answers.get` by name with a `decide` proof.
- Compile-time checks for literals (1 to 255 distinct options, 1 to 10 levels, distinct question
  names) and runtime-checked variants: `Q.choice?`, `Q.score?`, `Questions.ofList`,
  `Client.systemOne?`.
- `Raw`: untyped request and response with JSON encode and decode for `noul`, `choice` and `score`.
- `Error`: `400` and `422` bodies decoded, other statuses kept with their body, decode errors with
  the path to the mismatch.
- `Transport.curl` (the API key goes to curl through stdin, never argv) and `Transport.mock`.
- `Client.fromEnv`, `Client.systemOne`, `Client.systemOneRaw`, `Client.models`. One retry by
  default on transport failures, `429` and `5xx` (`Config.retries`), without backoff.
- `Laguz.Theorems`: questions are valid by construction, lookup of the head name returns the head,
  a decoded choice is the name the server sent.

Not in this release: images (`assets`, `box`), multipart, streaming, retry backoff. Not yet run against
the live API.
