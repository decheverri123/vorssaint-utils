# Ollama Cloud Account Usage Implementation Plan

> **For agentic workers:** Implement this plan task-by-task using TDD discipline. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Add an optional Ollama Cloud source to Vorssaint's AI Agents settings and Dynamic Island, showing official 30-day account usage, model breakdowns, included or legacy plan limits, and credit balances without running inference or double-counting usage already present in local agent logs.

**Architecture:** Add `ollamaCloud` as an account-backed `AgentProvider`, but keep its account-wide API data separate from `AgentUsageStore`, whose records represent local coding-harness activity. A small Keychain-backed credential store, a bounded read-only Ollama API client, and a lifecycle-aware refresh service feed a provider-specific island card. Existing local harness totals remain unchanged; Ollama Cloud settings link to the official dashboard for billing-period and per-request detail.

**Tech Stack:** Swift 5.9, SwiftUI, Combine, Foundation `URLSession`, Security framework Keychain services, Network framework through the existing agent service, the repository's custom `TestSuite`, and Ollama's official JSON APIs.

**Global Constraints**

- Baseline: branch `feat/ollama-cloud-usage` at upstream commit `0f0fdd91eb80e509f737f2c4c1f8630b707f6537`.
- macOS 14 or newer, Apple Silicon, Xcode Command Line Tools, and no external package dependencies.
- This is a read-only account integration. Never call `/api/chat`, `/api/generate`, `/v1`, or any inference endpoint.
- Use only `GET https://ollama.com/api/usage?range=30d&group_by=model` and `GET https://ollama.com/api/balance`; do not scrape the dashboard, use a WebView, or read browser cookies.
- Use `scope=self` only. Team usage, API-key breakdowns, custom ranges, and per-request history are not in this PR.
- Normal refresh cadence is 60 seconds while AI Agents and Ollama Cloud are enabled, a credential exists, the service is not paused, and the Mac is online. Honor every `429 Retry-After` value.
- The API key lives only in Keychain and memory. Never put it in `UserDefaults`, settings backups, source, fixtures, logs, analytics, or the usage archive.
- Ollama responses and derived counters remain in memory and are fetched again after launch. Do not change the usage-archive format.
- Ollama account totals must never be added to Claude, Codex, OpenCode, Copilot, or Cursor totals: local logs can contain the same inference requests.
- Ollama's `30d` response is a rolling UTC range, not the dashboard's billing month. Label it “30 days”; never label it “This month.”
- Model grouping is limited by Ollama to 10 named groups plus `remainder`; preserve the remainder as localized “Other models,” never silently drop it.
- New usage can arrive late. Keep the last successful reading during transient failures and show its age or failure state.
- Ollama Cloud has no local turn, project, prompt, or per-response data in this integration. It must not create fake live sessions, finish notices, project rows, or local-day chart entries.
- Update every locale in `AppLanguage.allCases`, add SPDX/copyright headers to new source files, and keep builds warning-free.
- Do not edit `CHANGELOG.md`, bump versions, publish comments, push, or open a PR without the user's explicit instruction.

---

## 1. What exists and what this PR changes

Vorssaint currently monitors local artifacts from Claude, Codex, OpenCode, GitHub Copilot, and Cursor. `AgentProvider` identifies the harness that produced a local session artifact; `AgentHarnessReader` parses that artifact. Vorssaint does not select models, send prompts, or run an inference agent.

Ollama's official APIs now expose the usage shown in the supplied dashboard screenshots:

- `GET /api/usage?range=30d&group_by=model` returns request count, `usage_usd`, input tokens, cached input tokens, output tokens, and model groups.
- `GET /api/balance` returns either included credits with an allowance and reset period, or legacy session/weekly percentages, plus purchased credits.
- Both endpoints require `Authorization: Bearer <api-key>` and currently allow 10 requests per minute per user, shared across API keys and devices. Ollama recommends polling once per minute.

Authoritative references to recheck immediately before implementation:

- https://docs.ollama.com/api/cloud-usage
- https://docs.ollama.com/api/balance
- https://docs.ollama.com/cloud/api
- https://docs.ollama.com/api/authentication
- Dashboard: https://ollama.com/dashboard
- API-key creation: https://ollama.com/settings/keys

### Deliberate product boundary

Do **not** convert Ollama account buckets into `AgentUsageRecord` values and insert them into `AgentUsageStore`. That would create two correctness problems:

1. OpenCode, Claude, Codex, or another local harness may already have recorded the same Ollama-backed request, so aggregate spend and tokens would be counted twice.
2. Ollama's daily buckets use UTC and contain aggregates, while Vorssaint's history assigns response timestamps to local calendar days. Assigning an aggregate to a fabricated local timestamp would misrepresent activity.

Instead, the new `OllamaCloudCard` presents Ollama's exact rolling-range totals beside the existing harness cards. The existing Spending, Trend, Models, Projects, Activity, Now, budget, and finish-notice pipelines continue to use local harness data only. The Ollama card has its own model rows and balance/limit presentation.

If the maintainer wants one combined total instead, stop before implementation and agree on a deduplication contract. The current public Ollama API does not expose per-request identifiers sufficient to deduplicate local harness records safely.

## 2. File map

### New files

- `Sources/Vorssaint/Services/AgentUsage/OllamaCloud/OllamaCloudCredentials.swift`
  - API-key normalization, credential-store protocol, and production Keychain implementation.
- `Sources/Vorssaint/Services/AgentUsage/OllamaCloud/OllamaCloudModels.swift`
  - API payloads, validated public models, usage-to-`AgentTotals` conversion, model remainder handling, and balance-to-window conversion.
- `Sources/Vorssaint/Services/AgentUsage/OllamaCloud/OllamaCloudClient.swift`
  - Fixed endpoint construction, bounded ephemeral HTTP transport, status handling, cancellation, and decoding.
- `Sources/Vorssaint/Services/AgentUsage/OllamaCloud/OllamaCloudService.swift`
  - Credential state, refresh scheduling, partial success, backoff, lifecycle, and published account state.
- `Sources/Vorssaint/UI/Settings/OllamaCloudSettings.swift`
  - Secure key entry, explicit save/remove actions, status, and official links.
- `Sources/Vorssaint/UI/Notch/OllamaCloudCard.swift`
  - Provider-scoped 30-day usage, balance, limits, model breakdown, freshness, and errors.
- `Sources/Vorssaint/Core/OllamaCloudStrings.swift`
  - Every new user-facing string in all 15 locales.
- `Tests/OllamaCloudTests.swift`
  - Pure mapping tests, fake credential store, fake API client, scheduling/lifecycle contracts, and HTTP fixtures.
- `Tests/OllamaCloudUninstallTests.sh`
  - Test the extracted shell credential-removal helper with a mocked `security` command.

### Existing files to modify

- `Sources/Vorssaint/Services/AgentUsage/AgentUsageModels.swift`
  - Add the provider, metadata, and explicit account-source capabilities.
- `Sources/Vorssaint/Services/AgentUsage/Harness/AgentHarnessReader.swift`
  - Make local-reader lookup optional for an account-backed provider.
- `Sources/Vorssaint/Services/AgentUsage/AgentUsageService.swift`
  - Guard local reads and drive Ollama refresh, pause, stop, resume, and connectivity from existing lifecycle points.
- `Sources/Vorssaint/Services/Notch/NotchAgentSupport.swift`
  - Add preference mapping, configured-account visibility, Ollama card layout, and local-only card filtering.
- `Sources/Vorssaint/Core/Defaults.swift`
  - Add `notchAgentsOllamaCloud`, defaulting to `false`.
- `Sources/Vorssaint/UI/Settings/NotchAgentsSettings.swift`
  - Add the provider toggle, configuration subsection, status caption, and change observation.
- `Sources/Vorssaint/UI/Notch/NotchAgentsView.swift`
  - Observe Ollama state and route the provider-specific tile.
- `Sources/Vorssaint/UI/Notch/NotchAgentComponents.swift`
  - Add tint, symbol fallback behavior, and no installed-app artwork assumption.
- `Sources/Vorssaint/Core/NotchAgentStrings.swift`
  - Update provider-list copy and the card-name switch in every locale.
- `Sources/Vorssaint/Core/NotchEditorStrings.swift`
  - Update `agentsSummary` in every locale.
- `Sources/Vorssaint/Core/FeatureCatalog.swift`
  - Replace the statement that AI Agents never uses Keychain; keep its permission list empty.
- `Sources/Vorssaint/Services/SelfUninstall.swift`
  - Delete only the app-scoped Ollama credential before complete removal, stopping on a real Keychain failure.
- `Tools/uninstall.sh`
  - Apply the same credential-removal contract to script uninstall.
- `Sources/Vorssaint/UI/Settings/SettingsDirectory.swift`
  - Index “Ollama Cloud” and its localized settings labels.
- `build.sh`
  - Add new production sources to `TEST_SOURCES`; app sources already use a recursive glob.
- `Tests/NotchAgentTests.swift`
  - Register Ollama tests and update exhaustive provider expectations.
- `Tests/HarnessReaderContractTests.swift`
  - Assert that Ollama has no local reader while every harness provider still resolves to the correct reader.
- `Tests/AgentUsageReadTests.swift`
  - Cover the account-provider guard in the exhaustive parser switch and prove no file read is attempted.
- `Tests/SettingsSearchCoverageTests.swift`
  - Cover the new searchable destination and labels.
- `Tests/SelfUninstallTests.swift`, `Tests/RepositoryFeatureTests.swift`, and `Tests/generate_sources.py`
  - Cover the in-app credential-removal step and its alignment with script uninstall.
- `README.md`
  - Describe optional Ollama Cloud account usage accurately.
- `docs/PRIVACY.md`
  - Document Keychain, exact network requests, cadence, retained fields, teardown, and data limitations.

### Files deliberately unchanged

- `AgentUsageStore.swift`, `AgentUsageSummary.swift`, and `AgentUsageArchive.swift`: account-wide Ollama data does not enter local response history.
- `Resources/agent-prices.json` and `AgentPricing.swift`: Ollama supplies actual `usage_usd`; no estimated price table is needed.
- `AgentOpenCodeReader.swift` and `Harness/OpenCodeReader.swift`: this PR does not attempt unreliable inference-provider deduplication.
- `Package.swift`: source discovery already covers the new Swift files and no dependency is added.
- `CHANGELOG.md`: maintained by the project maintainer.

---

### Task 1: Confirm the PR contract with the maintainer

**Files:**
- Create externally through the normal GitHub issue flow: a feature proposal linked to the eventual PR.
- Reference: `CONTRIBUTING.md:37-55` and `docs/AI-CONTRIBUTIONS.md:7-21`.

- [ ] **Step 1: Search existing Ollama and AI Agents issues/PRs**

Search both the upstream repository and Ollama documentation for existing Ollama Cloud requests, credential conventions, and recent API changes. Record links in the proposal rather than relying on memory.

- [ ] **Step 2: Ask for direction before building the new subsystem**

Use this proposal body, editing only to add discovered issue links:

```markdown
## User need

Show Ollama Cloud account usage and balances in AI Agents without sending prompts or requiring a local Ollama installation.

## Proposed scope

Use Ollama's authenticated `/api/usage?range=30d&group_by=model` and `/api/balance` endpoints. Store the API key in Keychain, poll at most once per minute while enabled, and link to ollama.com/dashboard.

Ollama usage is account-wide and may duplicate requests already found in OpenCode or other local harness logs. I propose a separate Ollama Cloud card, leaving existing local-harness aggregate totals unchanged, rather than adding the two sources together. The card will say “30 days,” not “This month,” and will preserve Ollama's top-10-plus-remainder model grouping.

The integration has no inference, live turn tracking, team scope, dashboard scraping, archive changes, or new package dependencies. AI Agents still needs no macOS permission.

Does this account-source boundary and Keychain-based setup fit the project?
```

- [ ] **Step 3: Capture an approved fixture contract**

After direction is confirmed, save sanitized responses from both endpoints only as test fixtures with account-independent values. Remove key names, account IDs, team names, email addresses, request metadata, and real model names if they could identify private work. Never include an `Authorization` value. Recheck the live schemas against the official documentation at implementation time.

- [ ] **Step 4: Commit the agreed scope note if the issue produces implementation requirements**

Add any maintainer-required boundary to this plan before coding. Do not silently switch to combined totals, browser authentication, or an unofficial endpoint.

---

### Task 2: Add provider identity and opt-in preference plumbing

**Files:**
- Modify: `Sources/Vorssaint/Services/AgentUsage/AgentUsageModels.swift:6-35`
- Modify: `Sources/Vorssaint/Services/AgentUsage/Harness/AgentHarnessReader.swift:22-32`
- Modify: `Sources/Vorssaint/Services/AgentUsage/AgentUsageService.swift:543-587`
- Modify: `Sources/Vorssaint/Services/Notch/NotchAgentSupport.swift:88-112`
- Modify: `Sources/Vorssaint/Core/Defaults.swift:934-956,1547-1567`
- Modify: `Sources/Vorssaint/UI/Notch/NotchAgentComponents.swift:7-18,371-397`
- Test: `Tests/NotchAgentTests.swift`
- Test: `Tests/HarnessReaderContractTests.swift`

**Interfaces:**
- Produces: `AgentProvider.ollamaCloud`, `DefaultsKey.notchAgentsOllamaCloud`, and explicit local/account capability properties.
- Preserves: every existing provider raw value and default.

- [ ] **Step 1: Write failing provider and preference tests**

Add assertions equivalent to:

```swift
suite.expect(AgentProvider.ollamaCloud.rawValue == "ollamaCloud"
                && AgentProvider.ollamaCloud.displayName == "Ollama Cloud"
                && !AgentProvider.ollamaCloud.hasLocalUsage
                && !AgentProvider.ollamaCloud.reportsLiveActivity
                && !AgentProvider.ollamaCloud.reportsLimits,
             "Ollama Cloud is an account source, not a local harness or live-session source")
suite.expect(AgentProvider.ollamaCloud.reader == nil,
             "an account-backed provider has no local log reader")
suite.expect(Defaults.registeredDefaults[DefaultsKey.notchAgentsOllamaCloud] as? Bool == false,
             "cloud account polling is opt-in even when AI Agents was already enabled")
let cloudPreview = NotchAgentSupport.stripSampleSnapshot(AgentUsageSnapshot(), provider: .ollamaCloud,
                                                         focus: .mostUsed, now: Date())
suite.expect(cloudPreview.live.isEmpty && cloudPreview.limits.isEmpty,
             "Ollama cannot fabricate a live session or local limit window in Settings")
```

Extend `preferences` to prove the preference round-trips in settings backups, while the absent-value fallback also evaluates to `false` for Ollama. Update provider arrays and idle-layout counts without changing existing providers' defaults.

- [ ] **Step 2: Run the focused tests and confirm the expected failure**

Run: `./build.sh --test-suite=agents`

Expected: compilation fails because `ollamaCloud`, its preference key, and capability properties do not exist.

- [ ] **Step 3: Implement provider metadata and safe reader lookup**

Append the stable raw value; never reorder or rename existing raw values:

```swift
enum AgentProvider: String, CaseIterable, Identifiable, Codable {
    case claude, codex, opencode, copilot, cursor, ollamaCloud

    var hasLocalUsage: Bool { self != .ollamaCloud }
    var reportsLiveActivity: Bool { self != .ollamaCloud }

    var reportsLimits: Bool {
        // Ollama limits appear on its dedicated account card instead.
        self != .copilot && self != .cursor && self != .ollamaCloud
    }
}
```

Add `displayName = "Ollama Cloud"` and `symbol = "cloud"`. Change local reader lookup to:

```swift
var reader: (any AgentHarnessReader)? {
    switch self {
    case .claude: ClaudeReader()
    case .codex: CodexReader()
    case .opencode: OpenCodeReader()
    case .copilot: CopilotReader()
    case .cursor: CursorReader()
    case .ollamaCloud: nil
    }
}
```

At the start of `AgentUsageService.read`, return `false` for a provider without a local reader, then use one local `reader` constant for both parsing and `readsFullHistoryFirst`. `AgentLogRoot.all` remains unchanged, so discovery can never produce an Ollama file. Update every test that parses through `provider.reader` to unwrap it and fail the test clearly if a harness reader is missing.

Add this defaults behavior rather than relying only on registered defaults:

```swift
static let notchAgentsOllamaCloud = "notchAgentsOllamaCloud"

// In providers(in:):
AgentProvider.allCases.filter { provider in
    let fallback = provider == .ollamaCloud ? false : true
    return defaults.object(forKey: key(for: provider)) as? Bool ?? fallback
}
```

Register `notchAgentsOllamaCloud: false`; the registered Boolean automatically joins portable settings backups. Add the preference-key switch case. Return the input snapshot unchanged from `stripSampleSnapshot` when `provider.hasLocalUsage == false`, and restrict the existing all-provider preview loop to providers with local usage so it cannot legitimize fake Ollama activity.

- [ ] **Step 4: Add presentation metadata without third-party artwork**

Give Ollama a neutral cloud tint, return no app identifiers or menu-bar image names, and keep the existing SF Symbol fallback. Do not guess an Ollama bundle identifier or ship Ollama artwork in this PR.

- [ ] **Step 5: Run provider tests**

Run: `./build.sh --test-suite=agents`

Expected: PASS, including the reader contract, settings-backup assertions, and existing parser behavior.

- [ ] **Step 6: Commit**

```bash
git add Sources/Vorssaint/Services/AgentUsage/AgentUsageModels.swift \
  Sources/Vorssaint/Services/AgentUsage/Harness/AgentHarnessReader.swift \
  Sources/Vorssaint/Services/AgentUsage/AgentUsageService.swift \
  Sources/Vorssaint/Services/Notch/NotchAgentSupport.swift \
  Sources/Vorssaint/Core/Defaults.swift \
  Sources/Vorssaint/UI/Notch/NotchAgentComponents.swift \
  Tests/NotchAgentTests.swift Tests/HarnessReaderContractTests.swift \
  Tests/AgentUsageReadTests.swift
git commit -m "feat(agents): define Ollama Cloud account source"
```

---

### Task 3: Add a Keychain-only credential store

**Files:**
- Create: `Sources/Vorssaint/Services/AgentUsage/OllamaCloud/OllamaCloudCredentials.swift`
- Create: `Tests/OllamaCloudTests.swift`
- Modify: `Tests/NotchAgentTests.swift:7-49`
- Modify: `build.sh:258-340`

**Interfaces:**
- Produces: `OllamaCloudCredentialStore`, `OllamaCloudKeychain`, and `OllamaCloudCredentials.normalize(_:)`.
- Consumes: no API client or UI type.

- [ ] **Step 1: Write normalization and backup-safety tests**

Use only obvious fake values:

```swift
suite.expect(try OllamaCloudCredentials.normalize("  test-key-not-a-credential\n") == "test-key-not-a-credential",
             "surrounding whitespace is not sent to Ollama")
suite.expect((try? OllamaCloudCredentials.normalize(" \n")) == nil,
             "an empty credential is rejected")
suite.expect(SettingsBackupSupport.exportKeys().contains(DefaultsKey.notchAgentsOllamaCloud),
             "only the provider's opt-in preference is portable")
```

Add a source-review assertion to the PR checklist: no defaults key, fixture, log statement, or test contains an actual API key. Do not write a test that searches the user's real Keychain.

- [ ] **Step 2: Verify the test fails before the production file exists**

Add the new test call as `OllamaCloudTests.run(suite)` in `NotchAgentTests.run`, then run `./build.sh --test-suite=agents`.

Expected: compilation fails on the missing credential types.

- [ ] **Step 3: Implement normalization and the credential protocol**

```swift
import Foundation
import Security

enum OllamaCloudCredentialError: Error, Equatable {
    case empty
    case keychain(status: OSStatus)
    case invalidStoredValue
}

enum OllamaCloudCredentials {
    static func normalize(_ raw: String) throws -> String {
        let key = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !key.isEmpty else { throw OllamaCloudCredentialError.empty }
        return key
    }
}

protocol OllamaCloudCredentialStore {
    func read() throws -> String?
    func save(_ key: String) throws
    func delete() throws
}
```

Implement `OllamaCloudKeychain` as a generic-password store with service `"<bundle-id>.ollama-cloud.self"` and account `"self"`. Use `kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly`, do not set synchronization, and return `nil` for `errSecItemNotFound`. `save` updates an existing item or adds a new one; `delete` treats an absent item as success. Convert Security status failures to a repository error without including key bytes in its description.

Use these query attributes exactly:

```swift
let base: [String: Any] = [
    kSecClass as String: kSecClassGenericPassword,
    kSecAttrService as String: service,
    kSecAttrAccount as String: "self"
]
```

Read with `kSecReturnData = true` and `kSecMatchLimitOne`. Never provide a “show saved key” API to the UI.

- [ ] **Step 4: Wire the new production file into tests**

Add the SPDX/copyright header and list `OllamaCloudCredentials.swift` in `TEST_SOURCES`. Keep the new test file registered through `NotchAgentTests`; `Tests/*.swift` already compiles it.

- [ ] **Step 5: Run the tests and manually inspect the Keychain behavior later**

Run: `./build.sh --test-suite=agents`

Expected: PASS. This proves normalization and isolation, not real Keychain persistence; Task 11 includes manual signed-app verification.

- [ ] **Step 6: Commit**

```bash
git add Sources/Vorssaint/Services/AgentUsage/OllamaCloud/OllamaCloudCredentials.swift \
  Tests/OllamaCloudTests.swift Tests/NotchAgentTests.swift build.sh
git commit -m "feat(agents): store Ollama API key in Keychain"
```

---

### Task 4: Decode and validate rolling usage without creating local history

**Files:**
- Create: `Sources/Vorssaint/Services/AgentUsage/OllamaCloud/OllamaCloudModels.swift`
- Modify: `Tests/OllamaCloudTests.swift`
- Modify: `build.sh`

**Interfaces:**
- Produces: `OllamaCloudUsage`, `OllamaCloudBalance`, `OllamaCloudFailure`, and pure decode functions used by the client.
- Consumes: existing `AgentTokens`, `AgentTotals`, `AgentShare`, `AgentLimitWindow`, and `AgentFormat` conventions.

- [ ] **Step 1: Add the official usage example as a failing test**

Use the documented shape with `range = "30d"`, `scope = "self"`, `granularity = "day"`, `group_by = "model"`, and nonzero metrics. Assert:

```swift
let usage = try OllamaCloudAPI.decodeUsage(fixture, observedAt: observed)
suite.expect(usage.totals.requests == 16 && usage.totals.cost == 0.0268,
             "Ollama's reported 30-day request count and USD value stay exact")
suite.expect(usage.totals.tokens.input == 56_000
                && usage.totals.tokens.cacheRead == 60_000
                && usage.totals.tokens.output == 15_000,
             "cached tokens move out of uncached input because Ollama input already includes them")
suite.expect(usage.models.count == 3 && usage.models.last?.id == "ollamaCloud:remainder",
             "named models and the API remainder all remain visible")
```

For that assertion, use totals of `input_tokens = 116000` and `cached_input_tokens = 60000`; `AgentTokens.prompt` must then equal the original `116000`.

Also test zero usage, legacy responses where only `request_count` exists, duplicate model groups, negative counts, cached tokens greater than input, non-finite costs, wrong range/scope/granularity, malformed timestamps, and missing groups. Legacy cost must set `unpriced` so the UI shows a lower bound or dash rather than `$0`.

- [ ] **Step 2: Run and observe failure**

Run: `./build.sh --test-suite=agents`

Expected: compilation fails on `OllamaCloudAPI.decodeUsage`.

- [ ] **Step 3: Define the account-scoped public model**

```swift
struct OllamaCloudUsage: Equatable {
    let from: Date
    let until: Date
    let observedAt: Date
    let totals: AgentTotals
    let models: [AgentShare]
}

enum OllamaCloudAPI {
    static let remainderID = "ollamaCloud:remainder"
    static func decodeUsage(_ data: Data, observedAt: Date) throws -> OllamaCloudUsage
    static func decodeBalance(_ data: Data, observedAt: Date) throws -> OllamaCloudBalance
}
```

Decode only the rolling response envelope and `totals`; ignore `buckets` in this PR. Parse ISO-8601 timestamps with explicit UTC handling, accepting both fractional and non-fractional seconds; never use the device's locale or time zone. Validate that `range == "30d"`, `scope == "self"`, `granularity == "day"`, `group_by == "model"`, `from < until`, and named groups are unique. Preserve API group order. Append `remainder` using `remainderID` for both its `AgentShare.id` and its temporary raw name; the UI translates that ID rather than storing a localized model name. No second remainder identifier or model constant is introduced.

Convert metrics through one helper:

```swift
static func totals(_ metrics: UsageMetrics) -> AgentTotals {
    let cached = metrics.cachedInputTokens ?? 0
    let input = metrics.inputTokens ?? 0
    var result = AgentTotals()
    result.requests = metrics.requestCount
    result.tokens = AgentTokens(input: input - cached, cacheRead: cached,
                                output: metrics.outputTokens ?? 0)
    if let cost = metrics.usageUsd {
        result.cost = cost
    } else if metrics.requestCount > 0 {
        result.unpriced = 1
    }
    return result
}
```

Validate before subtraction so cached input can never make the uncached count negative. `savings` stays zero because the endpoint does not report cache savings.

- [ ] **Step 4: Add balance decoding and limit-window conversion**

Define:

```swift
struct OllamaCloudBalance: Equatable {
    let included: Double?
    let purchased: Double
    let allowance: Double?
    let periodStart: Date?
    let periodEnd: Date?
    let windows: [AgentLimitWindow]
    let observedAt: Date

    var total: Double? { included.map { $0 + purchased } }
}
```

For current plans with `allowance > 0`, calculate included-credit use as `100 * (allowance - balance) / allowance`, clamped to `0...100`, with window ID `ollama-cloud-included`, kind `.other`, and `resetsAt = period.until`. Require finite nonnegative balances and `from < until`. Because the official schema does not set a positive minimum for `allowance_usd`, preserve valid balances but omit the percentage window when allowance is zero; add a fixture proving that zero allowance is not treated as malformed or as a full/empty allowance.

For legacy plans, map `remaining_percent` to `usedPercent = 100 - remaining_percent`, use IDs `ollama-cloud-session` and `ollama-cloud-weekly`, and preserve `resets_at`. Purchased credits never become a percentage window. Test current, legacy, exhausted, fully unused, malformed, and mixed/ambiguous payload shapes.

- [ ] **Step 5: Run mapping tests**

Run: `./build.sh --test-suite=agents`

Expected: PASS, including exact totals, partial-cost behavior, both balance schemas, and remainder preservation.

- [ ] **Step 6: Commit**

```bash
git add Sources/Vorssaint/Services/AgentUsage/OllamaCloud/OllamaCloudModels.swift \
  Tests/OllamaCloudTests.swift build.sh
git commit -m "feat(agents): decode Ollama Cloud account metrics"
```

---

### Task 5: Implement the bounded, authenticated HTTP client

**Files:**
- Create: `Sources/Vorssaint/Services/AgentUsage/OllamaCloud/OllamaCloudClient.swift`
- Modify: `Tests/OllamaCloudTests.swift`
- Modify: `build.sh`

**Interfaces:**
- Produces: `OllamaCloudFetching` and production `OllamaCloudClient`.
- Consumes: `decodeUsage`, `decodeBalance`, and a normalized API key.

- [ ] **Step 1: Write request and failure-contract tests**

Follow the `URLProtocol` approach in `Tests/AppUpdatesTests.swift:19-68`. Capture request URL, method, and headers without printing the authorization value. Assert:

```swift
suite.expect(capturedMethod == "GET"
                && capturedURL == "https://ollama.com/api/usage?range=30d&group_by=model"
                && capturedAccept == "application/json"
                && capturedAuthorization == "Bearer test-key-not-a-credential",
             "usage uses the fixed read-only endpoint and bearer authentication")
```

Add equivalent balance coverage with no query string. Test 200 decoding, 401 invalid key, 403 unavailable/forbidden, 429 with and without valid `Retry-After`, 503, other HTTP statuses, malformed JSON, oversized bodies, transport errors, and cancellation. Assert that redirects are rejected rather than followed with credentials.

- [ ] **Step 2: Run and confirm missing-client failure**

Run: `./build.sh --test-suite=agents`

Expected: compilation fails on `OllamaCloudClient`.

- [ ] **Step 3: Implement the fixed request builder and failure taxonomy**

```swift
enum OllamaCloudFailure: Error, Equatable {
    case invalidKey
    case forbidden
    case rateLimited(retryAfter: TimeInterval?)
    case unavailable
    case offline
    case invalidResponse
}

protocol OllamaCloudFetching {
    func usage(apiKey: String, completion: @escaping (Result<OllamaCloudUsage, OllamaCloudFailure>) -> Void)
    func balance(apiKey: String, completion: @escaping (Result<OllamaCloudBalance, OllamaCloudFailure>) -> Void)
    func cancel()
}
```

Build query items with `URLComponents` so the exact request remains `range=30d&group_by=model`. Do not accept an endpoint, scope, range, or key name from preferences.

Set `Authorization`, `Accept: application/json`, and the existing `Vorssaint/<version>` user agent. Use an ephemeral `URLSessionConfiguration`, no cookie storage, no cache, 15-second request timeout, and 30-second resource timeout. Follow the response-size guard in `AgentPriceSource.swift`, with a 1 MiB maximum. Reject every redirect. Map only documented fields into failures; do not retain server error bodies or log headers.

For `429`, parse integral seconds from `Retry-After`; preserve `nil` when absent or malformed. Cancellation must not publish a failure or result.

- [ ] **Step 4: Run HTTP tests without live traffic**

Run: `./build.sh --test-suite=agents`

Expected: PASS with all responses supplied by the test protocol. No test may require `OLLAMA_API_KEY` or contact `ollama.com`.

- [ ] **Step 5: Commit**

```bash
git add Sources/Vorssaint/Services/AgentUsage/OllamaCloud/OllamaCloudClient.swift \
  Tests/OllamaCloudTests.swift build.sh
git commit -m "feat(agents): add bounded Ollama account client"
```

---

### Task 6: Add lifecycle-aware refresh and credential changes

**Files:**
- Create: `Sources/Vorssaint/Services/AgentUsage/OllamaCloud/OllamaCloudService.swift`
- Modify: `Sources/Vorssaint/Services/AgentUsage/AgentUsageService.swift:124-238,254-275,646-684,943-947`
- Modify: `Tests/OllamaCloudTests.swift`
- Modify: `build.sh`

**Interfaces:**
- Produces: `OllamaCloudService.State`, `sync`, `pause`, `resume`, `stop`, `setOnline`, `refreshIfDue`, `refresh`, `saveKey`, `removeKey`, and `reloadCredentialState`.
- Consumes: injected `OllamaCloudCredentialStore` and `OllamaCloudFetching` in tests; existing `AgentUsageService` lifecycle in production.

- [ ] **Step 1: Write fake-store/fake-client state tests**

Define the state contract in the test first:

```swift
struct State: Equatable {
    var configured = false
    var enabled = false
    var paused = false
    var online = true
    var checking = false
    var usage: OllamaCloudUsage?
    var balance: OllamaCloudBalance?
    var failure: OllamaCloudFailure?
    var retryAfter: Date?
}
```

Cover every transition below with an in-memory credential store and recording client:

- Disabled, unconfigured, paused, or offline states each produce zero requests.
- First enabled/configured refresh fetches usage and balance once.
- Repeated `refreshIfDue` inside 60 seconds and while in flight produces no duplicate request.
- Normal success schedules the next attempt after 60 seconds.
- Usage success plus balance failure publishes usage, preserves the previous balance, and exposes the failure.
- Transient failure preserves both last-good values.
- `429` blocks automatic and forced attempts until `retryAfter`; missing `Retry-After` uses 60 seconds.
- Invalid key, forbidden response, and invalid response back off until a manual refresh or credential change instead of spinning.
- Complete both requests in either order for these combinations: 429 plus success, two 429 responses with different retry delays, and 401/403 plus 503. The generation keeps the latest retry date, a sibling success never clears an earlier failure, and terminal failures take precedence over transient ones.
- Pause/stop cancels in-flight work and late completions cannot mutate state.
- Replacing a key clears old-account usage and balance before fetching, preventing two accounts' data from mixing.
- Removing a key cancels work and clears usage, balance, failure, and the in-memory secret.
- Reconnecting after an offline interval requests immediately unless a server retry date still applies.

- [ ] **Step 2: Run and verify failure**

Run: `./build.sh --test-suite=agents`

Expected: compilation fails on the service and state types.

- [ ] **Step 3: Implement a single-writer service**

Use a main-thread published state and a private serial queue for Keychain access. Keep the normalized key in a private in-memory property only while needed. Protect each refresh with a monotonically increasing generation; completion handlers must match the current generation before changing state.

Expose this UI-facing interface:

```swift
final class OllamaCloudService: ObservableObject {
    static let shared = OllamaCloudService()
    @Published private(set) var state = State()

    func sync(enabled: Bool)
    func pause()
    func resume()
    func stop()
    func setOnline(_ online: Bool)
    func refreshIfDue(now: Date = Date())
    func refresh()
    func reloadCredentialState()
    func saveKey(_ raw: String, completion: @escaping (Result<Void, OllamaCloudCredentialError>) -> Void)
    func removeKey(completion: @escaping (Result<Void, OllamaCloudCredentialError>) -> Void)
}
```

Do not create another timer. `AgentUsageService` already wakes every 30 seconds; call `refreshIfDue` there. `refresh()` is the explicit settings action: it bypasses an ordinary 60-second wait and terminal-error hold, but never bypasses `retryAfter` or an in-flight request.

Fetch usage and balance as one generation with two independent completions. Publish each success when it arrives; clear `checking` only after both finish. Keep old values on transient failures. Store per-generation usage and balance outcomes separately until both finish: never let a later success erase an earlier failure, keep the maximum of all `Retry-After` deadlines, and derive the final refresh policy after both outcomes with terminal 400/401/403/invalid-response failures taking precedence over transient 429/503/offline failures. Save/delete operations run off the main thread and return only success or a non-secret error.

- [ ] **Step 4: Connect the existing lifecycle at every exit**

In `AgentUsageService`:

- In the disabled-feature branch of `syncWithPreferences`, call `OllamaCloudService.shared.stop()` before returning. Do not stop an otherwise healthy cloud session on every preference sync.
- Synchronize with `enabled: wanted.contains(.ollamaCloud)` whenever preferences change.
- Pause from `pause()`, resume from `resume()`, and stop from `stop()`.
- Call `refreshIfDue()` from `tickTimer()` and `pageDidAppear`.
- Forward `networkChanged(online:)` through `setOnline`.
- Call `refreshIfDue()` after start so an Ollama-only configuration needs no local log root.

Do not put Ollama state into `AgentUsageStore`, `AgentUsageSnapshot`, `AgentUsageArchive`, `previousLimits`, budget checks, or event delivery.

- [ ] **Step 5: Run lifecycle and regression tests**

Run: `./build.sh --test-suite=agents`

Expected: PASS, including existing service extraction fixtures and all new fake-client transitions.

- [ ] **Step 6: Commit**

```bash
git add Sources/Vorssaint/Services/AgentUsage/OllamaCloud/OllamaCloudService.swift \
  Sources/Vorssaint/Services/AgentUsage/AgentUsageService.swift \
  Tests/OllamaCloudTests.swift build.sh
git commit -m "feat(agents): refresh Ollama usage with agent lifecycle"
```

---

### Task 7: Add the provider-specific island card without double counting

**Files:**
- Create: `Sources/Vorssaint/UI/Notch/OllamaCloudCard.swift`
- Create: `Sources/Vorssaint/Core/OllamaCloudStrings.swift`
- Modify: `Sources/Vorssaint/Services/Notch/NotchAgentSupport.swift:7-38,94-112,313-390`
- Modify: `Sources/Vorssaint/UI/Notch/NotchAgentsView.swift:7-140`
- Modify: `Sources/Vorssaint/Core/NotchAgentStrings.swift`
- Modify: `Tests/OllamaCloudTests.swift`
- Modify: `Tests/NotchAgentTests.swift`
- Modify: `Tests/NotchAgentLimitReadingTests.swift`
- Modify: `build.sh`

**Interfaces:**
- Consumes: `OllamaCloudService.state` and localized `OllamaCloudStrings`.
- Produces: `NotchAgentCard.ollamaCloud` and a provider-specific tile, not usage records.

- [ ] **Step 1: Write failing tile and non-duplication tests**

Add assertions for:

```swift
let cloudOnly = NotchAgentSupport.tiles(cards: NotchAgentCard.allCases, providers: [.ollamaCloud])
suite.expect(cloudOnly.map(\.card) == [.ollamaCloud],
             "an Ollama-only page shows its account card, not empty local-harness cards")

let mixed = NotchAgentSupport.tiles(cards: [.spend, .models, .live, .ollamaCloud],
                                    providers: [.opencode, .ollamaCloud])
suite.expect(mixed.contains { $0.card == .spend && $0.provider == nil }
                && mixed.contains { $0.card == .ollamaCloud && $0.provider == .ollamaCloud },
             "local harness spending and account usage are separate tiles")
```

Also prove `reportsLiveActivity == false` and `reportsLimits == false`. Capture `snapshot.usage(.today).total`, `snapshot.usage(.week).total`, `snapshot.usage(.month).total`, and `snapshot.historyTotal` before and after adding Ollama to the enabled provider set; all four values must remain unchanged. These are the regression guards against double counting.

- [ ] **Step 2: Run and confirm the new card case is missing**

Run: `./build.sh --test-suite=agents`

Expected: compilation fails on `NotchAgentCard.ollamaCloud` or the expected cloud tile.

- [ ] **Step 3: Implement card routing and layout**

Append `case ollamaCloud` to `NotchAgentCard`; use symbol `cloud`, `fullWidth = true`, and `followsPeriod = false`. Add a fixed initial height of 184 points through `NotchAgentSupport.height`, with manual layout verification in Task 11. Add `case .ollamaCloud: return "Ollama Cloud"` to `NotchAgentStrings.card`; the product name needs no translation and no new memberwise-initializer field.

In `tiles`:

- Return the Ollama tile only when the provider is enabled and configured/visible.
- Return no local Spend, Trend, Models, Projects, Activity, or Limits tiles for an Ollama-only provider set.
- Exclude Ollama from Now idle rows and from `idleProviderCount`.
- Keep existing card ordering; the new card joins saved orders at the end through the current `orderedCards` logic.

Extend `pageProviders` with `hasOllamaCloudAccount: Bool`, and pass `ollama.state.configured` from `NotchAgentsView`. A configured account can appear before its first usage response; a disabled account cannot.

- [ ] **Step 4: Implement the card with explicit account semantics**

Create `OllamaCloudStrings.swift` now, with the card's fields translated in all 15 locales and a `FeatureStrings.ollamaCloud(_:)` factory. This makes the card and generated localization catalog compilable before Settings adds its own fields in Task 8.

`OllamaCloudCard` should use `NotchAgentCardChrome`, `NotchAgentCardHeader`, `NotchAgentMeter`, and `AgentFormat`, and render:

1. Header: Ollama Cloud mark, localized “30 days,” refresh progress/button with accessibility label.
2. Summary: `usage_usd`, request count, total tokens, and cache-read share when available.
3. Balance: combined included-plus-purchased balance when both exist; otherwise show purchased credits without pretending it is a combined total.
4. Limits: the included-credit window or legacy session/weekly windows from `OllamaCloudBalance.windows`.
5. Models: up to three named `AgentShare` rows, followed by the remainder whenever it is nonempty; translate the shared `OllamaCloudAPI.remainderID` value as “Other models.” Preserve `unpriced` semantics for legacy usage. The remainder must not disappear merely because three named rows already fit.
6. Footer: last successful refresh, current failure, and the note that usage may arrive late.

Use the exact range start/end in the accessibility/help text. Never call the rolling range “This month.” Only a successfully decoded usage response whose `request_count` is zero may render zero requests and an empty-model message. While initial usage is pending, show loading; if usage fails but balance succeeds, show the balance and the usage failure, not zero usage. When both initial requests fail, show the localized failure instead of fabricated zeros. Add separate tests for initial pending, usage-failure/balance-success, and genuine zero-usage states.

The only external dashboard link belongs in Settings in Task 8; do not add a new island navigation behavior in this task.

- [ ] **Step 5: Run UI model, accessibility, and layout tests**

Run:

```bash
./build.sh --test-suite=agents
./build.sh --test-suite=notch
./build.sh --test-suite=localization
```

Expected: PASS, including all-provider layout counts, narrow-row behavior, accessibility accounting, generated-catalog schema coverage for every locale, and unchanged local summary totals.

- [ ] **Step 6: Commit**

```bash
git add Sources/Vorssaint/UI/Notch/OllamaCloudCard.swift \
  Sources/Vorssaint/Core/OllamaCloudStrings.swift \
  Sources/Vorssaint/Services/Notch/NotchAgentSupport.swift \
  Sources/Vorssaint/UI/Notch/NotchAgentsView.swift \
  Sources/Vorssaint/Core/NotchAgentStrings.swift \
  Tests/OllamaCloudTests.swift Tests/NotchAgentTests.swift \
  Tests/NotchAgentLimitReadingTests.swift build.sh
git commit -m "feat(agents): show Ollama Cloud account card"
```

---

### Task 8: Add secure setup and dashboard links to Settings

**Files:**
- Create: `Sources/Vorssaint/UI/Settings/OllamaCloudSettings.swift`
- Modify: `Sources/Vorssaint/Core/OllamaCloudStrings.swift`
- Modify: `Sources/Vorssaint/Services/AgentUsage/OllamaCloud/OllamaCloudModels.swift`
- Modify: `Sources/Vorssaint/UI/Settings/NotchAgentsSettings.swift:8-174,250-274`
- Modify: `Sources/Vorssaint/UI/Settings/SettingsDirectory.swift:287-294`
- Modify: `Tests/OllamaCloudTests.swift`
- Modify: `Tests/SettingsSearchCoverageTests.swift`
- Modify: `build.sh`

**Interfaces:**
- Consumes: `OllamaCloudService` credential and refresh methods.
- Produces: explicit opt-in setup and fixed official links.

- [ ] **Step 1: Write setup-state and URL tests**

Test the state-to-label/action mapping without storing a real key:

```swift
suite.expect(OllamaCloudSettingsSupport.showsSetup(enabled: false, configured: true),
             "a saved key can still be replaced or removed while its provider is off")
suite.expect(OllamaCloudAPI.dashboardURL.absoluteString == "https://ollama.com/dashboard"
                && OllamaCloudAPI.keysURL.absoluteString == "https://ollama.com/settings/keys",
             "setup links use only Ollama's official HTTPS destinations")
```

Cover empty/whitespace key rejection, clearing the secure field after save, enabling after a successful “Save and enable,” no enable after a Keychain failure, remove confirmation, and immediate data clearing after removal.

- [ ] **Step 2: Run and confirm failure**

Run: `./build.sh --test-suite=agents`

Expected: compilation fails on the settings support or URL constants.

- [ ] **Step 3: Implement the Settings subsection**

Add the fixed URLs to `OllamaCloudAPI` and keep setup-state mapping in a pure `OllamaCloudSettingsSupport` enum inside the settings file so it can be tested without opening a window:

```swift
static let dashboardURL = URL(string: "https://ollama.com/dashboard")!
static let keysURL = URL(string: "https://ollama.com/settings/keys")!

// OllamaCloudSettingsSupport:
static func showsSetup(enabled: Bool, configured: Bool) -> Bool { enabled || configured }
```

Use a `SecureField` and never populate it from Keychain. Include:

- Localized explanation that the key is used only for read-only usage and balance requests to `ollama.com`.
- `Link` to `https://ollama.com/settings/keys` labeled “Create API key.”
- `Link` to `https://ollama.com/dashboard` labeled “View Ollama dashboard,” matching the supplied screenshots' destination.
- “Save and enable” for a new key; “Replace API key” when configured. Disable the action for an empty normalized value.
- “Check now” for a configured account, subject to server `Retry-After` and in-flight guards.
- “Remove API key” behind a confirmation dialog. Removal does not silently change other providers.

The view takes `Binding<Bool>` for the provider preference. On successful first save, set it to `true`; on failure, leave it unchanged and show a localized non-secret error. Clear the secure field after successful save and on view disappearance. Call `reloadCredentialState()` when Settings appears so an existing but disabled key can still be removed.

- [ ] **Step 4: Add the provider row and preference observation**

In `NotchAgentsSettingsControls`:

```swift
@AppStorage(DefaultsKey.notchAgentsOllamaCloud) private var ollamaCloud = false
```

Place the Ollama row after Cursor. For every other provider retain Found/Not found; for Ollama show localized Connected/API key required/Not configured state based on `ollama.state`, never based on a local root. Render `OllamaCloudSettings(isEnabled: $ollamaCloud)` when the provider is on **or** a credential is configured.

Include `ollamaCloud` in the last-enabled-provider guard and the `onChange` tuple. Call `reloadCredentialState()` unconditionally from the parent AI Agents Settings `.onAppear`, not only from the conditional subsection; otherwise a saved key could not be discovered and removed after relaunch with the provider off. Add a test beginning with `enabled = false`, `state.configured = false`, and a key available only in the fake store, then prove parent appearance updates the state and reveals removal. Do not allow fake live-preview activity for Ollama; keep the example strip on a local provider.

- [ ] **Step 5: Index and test Settings search**

Add “Ollama Cloud,” the localized API-key label, save/remove actions, and dashboard label to the AI Agents destination in `SettingsDirectory`. Run:

```bash
./build.sh --test-suite=agents
./build.sh --test-suite=settings
./build.sh --test-suite=localization
```

Expected: PASS, with Settings search leading to the existing AI Agents section and every newly added Settings field passing the generated schema checks in all locales.

- [ ] **Step 6: Commit**

```bash
git add Sources/Vorssaint/UI/Settings/OllamaCloudSettings.swift \
  Sources/Vorssaint/Core/OllamaCloudStrings.swift \
  Sources/Vorssaint/Services/AgentUsage/OllamaCloud/OllamaCloudModels.swift \
  Sources/Vorssaint/UI/Settings/NotchAgentsSettings.swift \
  Sources/Vorssaint/UI/Settings/SettingsDirectory.swift \
  Tests/OllamaCloudTests.swift Tests/SettingsSearchCoverageTests.swift build.sh
git commit -m "feat(agents): add Ollama Cloud account setup"
```

---

### Task 9: Remove the app-owned credential on complete uninstall

**Files:**
- Modify: `Sources/Vorssaint/Services/AgentUsage/OllamaCloud/OllamaCloudCredentials.swift`
- Modify: `Sources/Vorssaint/Services/SelfUninstall.swift:90-127`
- Modify: `Tools/uninstall.sh:1-20,181-199`
- Modify: `Tests/SelfUninstallTests.swift`
- Modify: `Tests/RepositoryFeatureTests.swift:1966-1990`
- Modify: `Tests/generate_sources.py:2945-2948`
- Create: `Tests/OllamaCloudUninstallTests.sh`
- Modify: `build.sh:621-625`

**Interfaces:**
- Consumes: the exact Keychain service/account established in Task 3.
- Produces: aligned in-app and shell removal that touches no other Keychain item.

- [ ] **Step 1: Add failing in-app removal tests**

Extend the `SelfUninstallContract` doubles with `OllamaCloudService.stop()` and an `OllamaCloudKeychain` removal result. A successful complete uninstall must record `ollama stop` and `ollama key` before preferences are removed. A Keychain failure must return the existing localized uninstall failure, leave the app/preferences in place, and never call `trashOwnBundleAndQuit`. An absent item must count as successful removal.

Update `Tests/generate_sources.py` only to supply those test doubles to the existing extracted production uninstall body; do not duplicate its implementation in the test.

- [ ] **Step 2: Add failing shell-helper tests**

Create a zsh test that extracts only `remove_ollama_credential` from `Tools/uninstall.sh` and replaces `security` with a function returning controlled statuses. Assert status 0 succeeds, status 44 (`errSecItemNotFound` from `/usr/bin/security`) succeeds, and status 1 fails. Capture the mock arguments and require exactly:

```text
delete-generic-password -s com.vorssaint.utils.ollama-cloud.self -a self
```

No test invokes the real Keychain or runs the full uninstall script.

- [ ] **Step 3: Run the tests before implementation**

Run:

```bash
./build.sh --test-suite=uninstaller
./build.sh --test-suite=repository
```

Expected: the new contracts fail because the Ollama removal step and helper do not exist.

- [ ] **Step 4: Implement narrowly scoped credential deletion**

Expose the existing Keychain store's bundle-scoped service through one static helper so SelfUninstall and the script cannot drift:

```swift
static func service(bundleID: String) -> String { "\(bundleID).ollama-cloud.self" }
static let account = "self"
```

In SelfUninstall, stop Ollama polling before deletion. Call `OllamaCloudKeychain().delete()` before `removePreferences()` and before trashing the app. On any error other than item-not-found, call the existing `stop` failure path and return without deleting preferences or the app.

Add this shell helper and invoke it before any app/preference/file removal:

```zsh
remove_ollama_credential() {
    security delete-generic-password -s "$BUNDLE.ollama-cloud.self" -a self >/dev/null 2>&1
    local result=$?
    # /usr/bin/security uses errSecItemNotFound for an already absent item.
    (( result == 0 || result == 44 ))
}
```

On a real failure, print a non-secret error and exit 1 so a “complete” uninstall is not reported while the credential remains. Never enumerate Keychain or delete by a broad service prefix.

- [ ] **Step 5: Replace the old blanket source prohibition with an exact allowlist**

Keep the existing assertion that command-bar learning has no Keychain access, but replace the old unconditional `delete-generic-password` prohibition. Assert that the script contains exactly one deletion invocation and that it targets only `"$BUNDLE.ollama-cloud.self"` with account `self`. Assert SelfUninstall references the same service/account definitions rather than constructing a different item.

- [ ] **Step 6: Wire and run shell and app contracts**

Add `./Tests/OllamaCloudUninstallTests.sh` to the full-test shell sequence in `build.sh`; make the new file executable. Run:

```bash
./Tests/OllamaCloudUninstallTests.sh
./build.sh --test-suite=uninstaller
./build.sh --test-suite=repository
```

Expected: PASS without touching a real credential, app bundle, or user preference.

- [ ] **Step 7: Commit**

```bash
git add Sources/Vorssaint/Services/AgentUsage/OllamaCloud/OllamaCloudCredentials.swift \
  Sources/Vorssaint/Services/SelfUninstall.swift Tools/uninstall.sh \
  Tests/SelfUninstallTests.swift Tests/RepositoryFeatureTests.swift \
  Tests/generate_sources.py Tests/OllamaCloudUninstallTests.sh build.sh
git commit -m "fix(agents): remove Ollama credential on uninstall"
```

---

### Task 10: Complete localization, privacy, and contribution documentation

**Files:**
- Modify: `Sources/Vorssaint/Core/OllamaCloudStrings.swift`
- Modify: `Sources/Vorssaint/Core/NotchAgentStrings.swift`
- Modify: `Sources/Vorssaint/Core/NotchEditorStrings.swift`
- Modify: `Sources/Vorssaint/Core/FeatureCatalog.swift:335-343`
- Modify: `README.md:57,137,198-202`
- Modify: `docs/PRIVACY.md:3-12,40,46-92`
- Test: `Tests/LocalizationTests.swift`
- Test: `Tests/NotchAgentTests.swift:3386-3392`

- [ ] **Step 1: Add semantic provider-copy checks to the existing localization coverage**

The schema and nonempty-field checks already run in Tasks 7 and 8. Extend them with semantic regressions for every `AppLanguage`:

```swift
let strings = FeatureStrings.ollamaCloud(language)
let lists = [FeatureStrings.notchAgents(language).hubDescription,
             FeatureStrings.notchAgents(language).settingsDescription,
             FeatureStrings.notchAgents(language).empty,
             FeatureStrings.notchEditor(language).agentsSummary]
suite.expect(lists.allSatisfy { $0.components(separatedBy: "Ollama Cloud").count == 2 },
             "each provider list names Ollama Cloud once in \(language.rawValue)")
suite.expect(!strings.rolling30Days.localizedStandardContains("month")
                || language != .enUS,
             "English copy never calls the rolling range a billing month")
```

The generated localization catalog already discovers new `FeatureStrings` factories in `Core/*Strings.swift`; verify `ollamaCloud` appears and all fields match English's schema and format arguments.

- [ ] **Step 2: Complete every locale**

Define translations for at least: API key, Save and enable, Replace API key, Remove API key, confirmation, Create API key, View Ollama dashboard, Connected, Not configured, Check now, 30 days, Requests, Balance, Included credits, Purchased credits, Other models, usage delay, stale/failure states, and the no-double-count explanation.

Keep “Ollama Cloud” untranslated as a product name. Use `String(format:)` fields with positional arguments where word order changes. Do not use em dashes in string catalogs; the existing localization tests reject them.

Rewrite, rather than append a name to, `hubDescription`, `settingsDescription`, `empty`, and `agentsSummary`: local harness work and limits must be described separately from optional network-backed Ollama account usage, and no copy may imply Ollama live activity or that usage data is uploaded. Explain that local-harness and Ollama account totals are shown separately wherever a user could otherwise expect them to be added. Review the semantic meaning of every translation; the occurrence-count test alone is not evidence of correct copy.

- [ ] **Step 3: Update privacy and feature claims precisely**

In `docs/PRIVACY.md`, add a numbered Ollama Cloud network item stating:

- Off by default; no request occurs without AI Agents, Ollama Cloud, and a saved API key all being active.
- The key is stored as a non-synchronizing, this-device-only generic Keychain item and never enters settings exports.
- Vorssaint sends `GET` requests only to the two fixed endpoints, with the bearer key and app user agent, at most once per minute normally.
- No prompt, response, project, file, local usage record, or inference request is sent by this feature.
- Requests use ephemeral sessions without cookies/cache, reject redirects, and cap responses at 1 MiB.
- Only rolling counters, model names, USD usage, limits, reset times, balances, and observation times are kept in memory; they are refetched after launch and are not written to the usage archive.
- Disable/pause/offline behavior stops new requests; Remove API key deletes the credential and clears derived account state; both complete-uninstall paths delete the same app-scoped item and no other Keychain item.
- Ollama supplies rolling UTC ranges, delayed usage, and top-10-plus-remainder grouping. The dashboard remains authoritative for billing-month and recent-request detail.

Update `FeatureCatalog` so it no longer claims that no Keychain item is used, while keeping `permissions == []`; Keychain is not a new macOS permission prompt category. Update README's AI Agents bullet and local-first wording without implying that other features changed. Revise the privacy page's absolute “No account” wording to “No Vorssaint account,” and disclose the optional Ollama API key alongside the existing promise that Vorssaint itself requires no sign-in.

- [ ] **Step 4: Run localization and documentation checks**

Run:

```bash
./build.sh --test-suite=localization
./build.sh --test-suite=agents
./build.sh --test-suite=settings
```

Expected: PASS. Additionally inspect every modified Markdown link with a link checker or HTTP fetch and confirm no real credential or account-specific fixture was added:

```bash
git diff --check
git diff -- README.md docs/PRIVACY.md Sources/Vorssaint/Core
```

- [ ] **Step 5: Commit**

```bash
git add Sources/Vorssaint/Core/OllamaCloudStrings.swift \
  Sources/Vorssaint/Core/NotchAgentStrings.swift \
  Sources/Vorssaint/Core/NotchEditorStrings.swift \
  Sources/Vorssaint/Core/FeatureCatalog.swift \
  README.md docs/PRIVACY.md Tests/LocalizationTests.swift Tests/NotchAgentTests.swift
git commit -m "docs(agents): document Ollama Cloud privacy and limits"
```

---

### Task 11: Verify the complete feature and prepare an evidence-based PR

**Files:**
- Review the complete diff.
- Use: `.github/PULL_REQUEST_TEMPLATE.md` and `docs/AI-CONTRIBUTIONS.md` for final reporting.

- [ ] **Step 1: Run focused and full automated validation**

```bash
./build.sh --list-tests
./build.sh --test-suite=agents
./build.sh --test-suite=settings
./build.sh --test-suite=localization
./build.sh --test-suite=notch
./build.sh --test-suite=uninstaller
./build.sh --test-suite=repository
./build.sh --test
```

Expected: every command exits 0 with no compiler warnings. If the project supports it on the current checkout, run `python3 Tests/mutation_checks.py` and inspect any surviving mutation in the changed logic rather than treating the tool as optional evidence of correctness.

- [ ] **Step 2: Build and self-test both app variants**

```bash
./build.sh --dev
./build/VorssaintDeveloper --selftest
./build.sh
./build/Vorssaint --selftest
```

Expected: both builds and self-tests exit 0. Record the Mac model, macOS version, app language, and display used for manual checks.

- [ ] **Step 3: Verify real account behavior with a revocable key**

Create a dedicated key at `https://ollama.com/settings/keys`; never paste it into chat, source, logs, or tests. Save it through the Developer app and verify:

- Secure entry stays masked and the saved value cannot be revealed in Settings.
- Only `/api/usage` and `/api/balance` requests occur; no inference request is made.
- The 30-day usage and request totals match Ollama's usage view for the equivalent rolling range, allowing for documented reporting delay.
- Combined balance matches included plus purchased credits; included-credit use and reset match the balance response.
- Model rows include the remainder when more than 10 groups exist. If that condition cannot be produced, mark it fixture-tested only.
- The same Ollama-backed OpenCode work can appear in both provider-specific views, but the existing OpenCode aggregate total is unchanged and no new combined total claims to sum them.
- Disable Ollama, disable AI Agents, hide the island, lock the Mac, and go offline; each path stops subsequent requests according to the lifecycle contract.
- Remove the key: account data clears, polling stops, and the Keychain item is gone. Re-adding a key does not show the previous account's cached values before a successful refresh.
- Both official links open the expected HTTPS pages in the default browser.
- Restart the signed Developer build and confirm Keychain access does not repeatedly prompt or fail because of unstable signing.
- In a disposable Developer installation, verify complete uninstall removes only the app-scoped Ollama item. If that destructive interaction is not run, report credential cleanup as covered by mocked in-app and shell tests only, not as manually verified.

Revoke the dedicated key after verification. Report any plan type, >10-model condition, or lock-screen behavior not actually exercised as untested.

- [ ] **Step 4: Verify presentation and accessibility**

Check the Ollama-only page, a mixed-provider page, loading, zero usage, partial legacy cost, transient failure with stale data, 429 retry state, long localized strings, narrow island width, and VoiceOver. Confirm no Ollama live turn, project, finish notification, local-day chart point, or budget event is fabricated.

- [ ] **Step 5: Review the final diff against the PR boundary**

Run:

```bash
git status --short
git diff --stat upstream/main...HEAD
git diff --check upstream/main...HEAD
```

Confirm there are no unrelated changes, no edits to `.opencode/` or `.vscode/`, no changelog/version edits, no real secrets, no live-network unit tests, and no archive-format change. Review the actual code rather than relying only on generated tests.

- [ ] **Step 6: Prepare the PR only after explicit user approval**

Suggested title:

```text
feat(agents): add Ollama Cloud account usage
```

Suggested summary:

```markdown
## Summary

Adds opt-in Ollama Cloud account usage and balances using Ollama's official read-only usage and balance APIs. The API key is stored in this-device-only Keychain storage. A separate 30-day account card avoids double-counting Ollama requests that may already appear in local coding-agent logs.

The integration sends no prompts or inference requests, stores cloud responses only in memory, honors rate-limit retry dates, and stops with the AI Agents lifecycle. Settings links to the official dashboard for billing-period and recent-request details.

## Verification

List each command and manual check that actually ran, the Mac/macOS/language used, and every untested legacy-plan or account condition.

## Related issues

Refs #<approved-feature-issue>
```

Do not use `Closes` or `Fixes`, and do not claim a published release. Ask before committing remaining work, pushing, or opening the PR.

---

## Implementation self-review

- **Official API coverage:** Tasks 4-6 implement and test 30-day grouped usage, current and legacy balances, authentication, rate limits, delayed data, and partial failures.
- **Dashboard requirement:** Task 8 provides the exact dashboard and key-creation links; no scraping or browser credential reuse is involved.
- **Agent integration:** Tasks 2, 6, 7, and 8 add the provider, preference, lifecycle, island presentation, and Settings setup.
- **No double counting:** Ollama never enters `AgentUsageStore`; Tasks 1, 6, and 7 make and test that boundary.
- **Credential safety:** Tasks 3, 5, 6, 8, 9, and 11 cover Keychain, no backup/export, bounded HTTPS, no redirect forwarding, cancellation, replacement, Settings removal, complete-uninstall removal, and signed-app verification.
- **Data limitations:** Rolling 30-day wording, UTC-range help, delayed reporting, top-10-plus-remainder grouping, zero-allowance balances, and legacy partial costs are explicit in models, UI, tests, and documentation.
- **Repository conventions:** The plan uses native frameworks, all locales, settings backup, custom test registration, `build.sh`, self-tests, focused PR scope, and no changelog/version changes.
- **Archive compatibility:** No new field is added to `AgentUsageRecord`, `AgentLimits`, or the binary archive; cloud data remains separate and memory-only.
