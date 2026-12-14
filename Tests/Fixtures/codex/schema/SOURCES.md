# S1 fixtures: sources

Repo: openai/codex. Ref: tag `rust-v0.177.4` (release published 2026-12-12T21:59:07Z, tag object 14cc20e95e9a22439fdd9a5ae1a52a6b3269263e).
Each file is the raw bytes from `gh api -H "Accept: application/vnd.github.raw" "repos/openai/codex/contents/<path>?ref=rust-v0.177.4"`.
Folder name is the path under `codex-rs/app-server-protocol/schema/` with `/` replaced by `_`, except protocol_common.rs.
Each file was compared byte for byte with the same path on main (commit 55a27cd7bb29b03128eb143a9a3c9c59e1555ce7): all schema files are identical. protocol_common.rs differs (main is 43 lines longer) but not in the three entries.

| Fixture file | Path in repo at the tag |
|---|---|
| protocol_common.rs | codex-rs/app-server-protocol/src/protocol/common.rs |
| json_ClientNotification.json | codex-rs/app-server-protocol/schema/json/ClientNotification.json |
| json_v1_InitializeParams.json | codex-rs/app-server-protocol/schema/json/v1/InitializeParams.json |
| json_v1_InitializeResponse.json | codex-rs/app-server-protocol/schema/json/v1/InitializeResponse.json |
| json_v2_GetAccountParams.json | codex-rs/app-server-protocol/schema/json/v2/GetAccountParams.json |
| json_v2_GetAccountResponse.json | codex-rs/app-server-protocol/schema/json/v2/GetAccountResponse.json |
| json_v2_GetAccountRateLimitsResponse.json | codex-rs/app-server-protocol/schema/json/v2/GetAccountRateLimitsResponse.json |
| json_v2_NullableGetAccountRateLimitsParams.json | codex-rs/app-server-protocol/schema/json/v2/NullableGetAccountRateLimitsParams.json |
| typescript_ClientInfo.ts | .../schema/typescript/ClientInfo.ts |
| typescript_InitializeCapabilities.ts | .../schema/typescript/InitializeCapabilities.ts |
| typescript_InitializeParams.ts | .../schema/typescript/InitializeParams.ts |
| typescript_InitializeResponse.ts | .../schema/typescript/InitializeResponse.ts |
| typescript_v2_GetAccountParams.ts | .../schema/typescript/v2/GetAccountParams.ts |
| typescript_v2_GetAccountResponse.ts | .../schema/typescript/v2/GetAccountResponse.ts |
| typescript_v2_GetAccountRateLimitsParams.ts | .../schema/typescript/v2/GetAccountRateLimitsParams.ts |
| typescript_v2_GetAccountRateLimitsResponse.ts | .../schema/typescript/v2/GetAccountRateLimitsResponse.ts |
| typescript_v2_RateLimitSnapshot.ts | .../schema/typescript/v2/RateLimitSnapshot.ts |
| typescript_v2_RateLimitWindow.ts | .../schema/typescript/v2/RateLimitWindow.ts |

Not saved: json/v2 has no standalone RateLimitWindow or RateLimitSnapshot file (they are only in the TypeScript set and inside the bundled codex_app_server_protocol.v2.schemas.json). Types referenced but not fixtured: PlanType, Account, CreditsSnapshot, SpendControlLimitSnapshot, RateLimitReachedType, RateLimitResetCreditsSummary, AbsolutePathBuf.
