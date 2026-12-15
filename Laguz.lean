import Laguz.Client
import Laguz.Decode
import Laguz.Error
import Laguz.Questions
import Laguz.Raw
import Laguz.Spec
import Laguz.Theorems
import Laguz.Transport

/-!
# laguz

Lean 4 client for TypeSafe's System One API and its model, Jev.

* `Laguz.Spec`: `Spec`, the question type `Q` and the answer type `Answer`, computed from the spec.
* `Laguz.Questions`: named question lists, `questions! { ... }`, and `Answers.get` by name.
* `Laguz.Decode`: raw answers checked against the questions that were asked.
* `Laguz.Client`: `Client.fromEnv`, `Client.systemOne`, `Client.models`.
* `Laguz.Raw`: the untyped wire layer, for question sets only known at runtime.
* `Laguz.Transport`: the curl and mock transports.
* `Laguz.Error`: the error type.
* `Laguz.Theorems`: a few facts about the typed layer.

See `docs/design.md` for the design and the decisions behind it.
-/
