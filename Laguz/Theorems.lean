import Laguz.Decode

/-!
# Small theorems

Facts about the typed layer that are cheap to prove. They are documentation that the compiler
checks, not the product.
-/

namespace Laguz

/-! ## Questions are valid by construction -/

/-- Every `choice` question has between 1 and 255 options, however it was built. -/
theorem Q.choice_bounds {opts : List String} (q : Q (.choice opts)) :
    1 ≤ opts.length ∧ opts.length ≤ 255 := by
  cases q with
  | choice _ _ _ h => exact ⟨h.1, h.2.1⟩

/-- The options of a `choice` question are distinct. -/
theorem Q.choice_nodup {opts : List String} (q : Q (.choice opts)) : opts.Nodup := by
  cases q with
  | choice _ _ _ h => exact h.2.2

/-- Every `score` question has between 1 and 10 levels. -/
theorem Q.score_bounds {n : Nat} (q : Q (.score n)) : 1 ≤ n ∧ n ≤ 10 := by
  cases q with
  | score _ _ h => exact h

/-- The wire form of a `choice` question lists exactly the options in its type, in order. -/
theorem Q.toRaw_choice_names {opts : List String} (q : Q (.choice opts)) :
    ∃ instructions criteria,
      q.toRaw = .choice instructions criteria ∧ criteria.map Prod.fst = opts := by
  cases q with
  | choice _ instructions descriptions h =>
    exact ⟨instructions, _, rfl, by simp [Function.comp_def]⟩

/-- A request carries exactly the names in its index, in order. -/
theorem Questions.toRaw_names {ss : Named} (qs : Questions ss) :
    qs.toRaw.map Prod.fst = ss.map Prod.fst := by
  induction qs with
  | nil => rfl
  | cons name q rest ih => simp [Questions.toRaw, ih]

/-! ## Lookup -/

/-- Looking up the head's name returns the head. The two sides have types that are equal only
after computing `Named.spec`, hence `HEq`. -/
theorem Answers.get_cons_head {name : String} {s : Spec} {ss : Named} (a : Answer s)
    (rest : Answers ss) (h : name ∈ ((name, s) :: ss).map Prod.fst) :
    HEq ((Answers.cons (name := name) a rest).get name h) a := by
  simp [Answers.get, Answers.getAux]

/-- With literal names the types compute, and the statement is a plain equation. -/
example (a : Answer (.score 3)) (rest : Answers [("refund", .noul)]) :
    (Answers.cons (name := "urgency") a rest).get "urgency" = a := rfl

/-! ## Decoding -/

/-- A decoded `choice` is the name the server sent, and it is one of the options asked. -/
theorem ChoiceAnswer.decode_choice {opts : List String} {c : String} {confidence : Float}
    {probs : List (String × Float)} {a : ChoiceAnswer opts}
    (h : ChoiceAnswer.decode opts c confidence probs = .ok a) :
    a.choice.val = c ∧ c ∈ opts := by
  unfold ChoiceAnswer.decode at h
  split at h
  · rename_i hmem
    split at h
    · cases h
    · split at h
      · cases h
      · cases h
        exact ⟨rfl, hmem⟩
  · cases h

/-- The same fact through `Answer.ofRaw`, the entry point the client uses. -/
theorem Answer.ofRaw_choice {opts : List String} {c : String} {confidence : Float}
    {probs : List (String × Float)} {a : ChoiceAnswer opts}
    (h : Answer.ofRaw (.choice opts) (.choice c confidence probs) = .ok a) :
    a.choice.val = c ∧ c ∈ opts :=
  ChoiceAnswer.decode_choice h

/-- A decoded `noul` is the probability the server sent. -/
theorem NoulAnswer.decode_noul {p : Float} {a : NoulAnswer}
    (h : NoulAnswer.decode p = .ok a) : a.noul = p := by
  unfold NoulAnswer.decode at h
  split at h
  · cases h; rfl
  · cases h

end Laguz
