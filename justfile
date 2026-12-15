default: check

build:
    lake build Laguz triage

test:
    lake build tests && lake exe tests

example:
    lake exe triage

# Live API run; skipped without a key. Never in CI.
live:
    @if [ -z "${TYPESAFE_API_KEY:-}" ]; then echo "TYPESAFE_API_KEY not set, skipping"; else lake exe triage; fi

lint:
    @! grep -rn "sorry" Laguz/ Laguz.lean || (echo "sorry found in Laguz/" && exit 1)

check: build test lint

clean:
    lake clean
