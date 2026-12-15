import Lake
open Lake DSL

package laguz where
  version := v!"0.1.0"
  leanOptions := #[⟨`autoImplicit, false⟩, ⟨`relaxedAutoImplicit, false⟩]

@[default_target]
lean_lib Laguz

lean_exe triage where
  root := `examples.Triage

lean_exe tests where
  root := `tests.Main
