# AI Providers (Phase 2)

## Supported providers
| Kind | Adapter | Default base URL | Connection test |
|---|---|---|---|
| Google Gemini | `GeminiProvider` | generativelanguage.googleapis.com/v1beta | `GET /models/{model}` |
| OpenAI | `OpenAiCompatProvider` | api.openai.com/v1 | `GET /models` |
| Groq | `OpenAiCompatProvider` | api.groq.com/openai/v1 | `GET /models` |
| OpenRouter | `OpenAiCompatProvider` | openrouter.ai/api/v1 | `GET /auth/key` (its `/models` is public and would hide a bad key) |
| Anthropic Claude | `AnthropicProvider` | api.anthropic.com/v1 | `GET /models` |
| Custom OpenAI-compatible | `OpenAiCompatProvider` | user-defined | `GET /models` (key optional) |

Adding a provider = one `ProviderSpec` in `provider_config.dart` + (if its wire format is new) one adapter implementing `AiProvider` + one case in `provider_factory.dart`. The agent never changes.

## Configuration
Providers screen: add, enable/disable, drag to reorder. **Position #1 is primary; the rest are fallbacks in order.** Each provider has a model (picker loads the key's real model list after *Test*, or type any id), base URL, timeout and data-sharing switches.

## Storage and secrets
* Non-secret settings: JSON in the secure store (`providers.config`). It never contains a key.
* API keys: one entry each (`providers.key.<id>`) in `flutter_secure_storage` (Android Keystore-backed).
* The UI never shows a saved key (field says "saved - type to replace"). Keys are sent only in request headers; error messages are built from the response body, never from request headers, so keys cannot reach history or logs.

## Failure policy (`ProviderRouter`)
| Failure | Action |
|---|---|
| auth (401/403, invalid key) | no retry; provider parked until its config is edited; next provider |
| rate limit (429), timeout | up to 2 retries with exponential backoff (1s, 2s), then next provider |
| quota exhausted (402 / insufficient_quota), network, server (5xx, 529), unknown | next provider |
| bad request / unsupported model (400/404/422) | stop - falling back would not fix our request; error shown |

## Privacy rule for fallback
Each request carries the set of private-data categories it contains (`DataClass`). A provider is used only if the user allowed **every** category for **that** provider (default: none). Otherwise it is skipped and a visible notice is shown - never silent. Today's requests carry no private data (that arrives with notifications/contacts skills); the check is in place and unit-tested.

Provider-specific conversation state (e.g. Gemini thought signatures) is replayed only to the provider that produced it, so a mid-conversation fallback cannot break or leak it.

## Health / usage
In-memory, per session: requests, failures, fallbacks, tokens (as reported by the provider), recent failures. No cost is shown - there is no live pricing source, and estimates would be guesses. Persistent history arrives with the Drift database.

## Not yet implemented
Streaming responses (Phase 3), per-task provider routing, model capability metadata, temperature/max-token settings, persistent usage history.
