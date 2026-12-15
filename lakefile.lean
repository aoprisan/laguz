import Lake
open Lake DSL

package laguz where
  version := v!"0.1.0"
  description := "Lean 4 client for TypeSafe's System One API (Jev), with answer types computed from the questions."
  keywords := #["typesafe", "jev", "api-client", "sdk", "llm"]
  homepage := "https://github.com/aoprisan/laguz"
  license := "Apache-2.0"
  licenseFiles := #["LICENSE"]
  readmeFile := "README.md"
  leanOptions := #[⟨`autoImplicit, false⟩, ⟨`relaxedAutoImplicit, false⟩]

@[default_target]
lean_lib Laguz

lean_exe triage where
  root := `examples.Triage

lean_exe tests where
  root := `tests.Main
