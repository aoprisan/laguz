# System One API: contract laguz implements

Source: https://docs.typesafe.ai/api (checked 2026-12-14). Re-check it before 0.1: early SDK releases
have had breaking changes in the question types.

## Endpoints

| Method | Path | Purpose |
|---|---|---|
| POST | `/v1/systemone` | Answer ≥1 questions about `state` |
| GET  | `/v1/models` | List model names (response shape undocumented: decode loosely) |

- Base URL: `https://api.typesafe.ai` (override with `TYPESAFE_BASE_URL`; OpenRouter, Vercel AI Gateway
  and others expose compatible endpoints)
- Auth: `Authorization: Bearer $TYPESAFE_API_KEY`
- Content type: `application/json` (multipart is only needed for images, which are out of scope for 0.1)
- Optional headers: `TypeSafe-Danger-Zone-Long-Context: true`;
  `TypeSafe-Danger-Zone-Images: true` (required for `assets` / `box`)

## Request

```json
{
  "model": "jev-latest",
  "state": "<string | object | array>",
  "questions": { "<name>": <Question>, ... },      // ≥ 1 entry
  "assets":    { "<placeholder>": <Asset>, ... }   // optional, ≥ 1 if present (0.2)
}
```

### Question (discriminator `type`)

| type | fields | constraints |
|---|---|---|
| `noul` | `instructions`, optional `criteria: {"true": X, "false": X}` | |
| `choice` | `instructions`, `criteria: {name: description \| null}` | 1–255 entries |
| `score` | `instructions`, `criteria: [level0, level1, ...]` | 1–10 entries; position = score |
| `box` | `instructions` | needs the images header (0.2) |

`instructions` and criteria values are each a JSON string, object, array, or null.

## Response 200

```json
{
  "model": "jev-latest",
  "answers": { "<name>": <Answer> },
  "usage": { "input_tokens": 120, "output_tokens": 12 }
}
```

| type | fields |
|---|---|
| `noul` | `noul`: number in [0,1], P(true) |
| `choice` | `choice`: argmax name; `confidence`; `probabilities: {name: p}` |
| `score` | `score`: expected value (fractional); `confidence`; `legend: {"0": text}`; `probabilities: {"0": p}` |
| `box` | `box: {top,bottom,left,right}` fractions; `confidence`: number \| null |

## Errors

- `400` `{"detail": string | object}`: application-level validation
- `422` `{"detail": [{"loc": [...], "msg", "type", "input"?, "ctx"?}]}`: request validation
- Anything else (401, 429, 5xx) is undocumented. Keep the status and raw body.

## Example

Request:

```json
{
  "model": "jev-latest",
  "state": "I was charged twice for my subscription this month. Please refund the extra charge.",
  "questions": {
    "tone": { "type": "choice", "instructions": "What is the tone of this message?",
              "criteria": { "angry": "An upset or hostile message",
                            "calm": "A neutral or polite message",
                            "excited": "An enthusiastic or eager message" } },
    "urgency": { "type": "score", "instructions": "How urgent is this message?",
                 "criteria": ["Can wait", "Needs attention this week", "Needs attention today"] }
  }
}
```

Response (the values are illustrative):

```json
{
  "model": "jev-latest",
  "answers": {
    "tone": { "type": "choice", "choice": "calm", "confidence": 0.7,
              "probabilities": { "angry": 0.15, "calm": 0.8, "excited": 0.05 } },
    "urgency": { "type": "score", "score": 1.7, "confidence": 0.55,
                 "legend": { "0": "Can wait", "1": "Needs attention this week", "2": "Needs attention today" },
                 "probabilities": { "0": 0.1, "1": 0.1, "2": 0.8 } }
  },
  "usage": { "input_tokens": 120, "output_tokens": 12 }
}
```

Copy both into `tests/fixtures/` verbatim. They are the first golden tests.
