# Local AI Chat Implementation Plan

> **For agentic workers:** Implement this plan task-by-task using TDD discipline. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Add streaming conversations with local models to Vorssaint's Dynamic Island and a dedicated, resizable Chats window with searchable, persistent history.

**Architecture:** One `AIChatService` owns conversation selection, model discovery, streaming, cancellation, and persistence. The Dynamic Island and Chats window observe the same service, so moving between surfaces cannot fork a conversation or duplicate a response. Small provider adapters turn Ollama's NDJSON stream and OpenAI-compatible SSE streams into one native streaming interface.

**Tech Stack:** Swift 5.9, SwiftUI, AppKit, Combine, Foundation `URLSession`, Codable JSON, and Vorssaint's custom `TestSuite`; no external packages.

## Global Constraints

- Baseline: branch `feat/ollama-cloud-usage` at commit `0f0fdd91`; preserve unrelated existing work, including untracked `.opencode/`, `.vscode/`, and `docs/plans/` content.
- macOS 14 or newer, Apple Silicon, Xcode Command Line Tools, Swift 5.9, and no new package dependencies.
- The first version is text-only and supports Ollama, LM Studio, and custom OpenAI-compatible inference servers running on the same Mac.
- Only `localhost`, `127.0.0.1`, and `::1` are valid hosts. HTTP and HTTPS are allowed; URL credentials, query strings, fragments, redirects, cookies, stored credentials, and arbitrary remote endpoints are not.
- Default targets are `http://127.0.0.1:11434` for Ollama, `http://127.0.0.1:1234/v1` for LM Studio, and `http://127.0.0.1:8080/v1` for a custom compatible server.
- No account, API-key field, tool calling, image upload, cloud inference, global shortcut, completion notification, compact activity strip, or background polling belongs to this version.
- One generation may run at a time. Collapsing the island or closing the Chats window does not cancel it; uninstalling the feature or quitting the app does.
- New feature availability is opt-in: `AppFeature.aiChat.installedByDefault == false`.
- Chat content lives only in the app's owner-only Application Support storage. It never enters `UserDefaults`, settings exports, XDG settings files, logs, analytics, or the AI Agents usage archive.
- Model discovery runs on the first chat-surface opening for an uncached target and when the user presses Refresh. There is no timer or repeated background request.
- Preserve user scroll position when reading older messages. Never animate every token or announce every streaming delta through VoiceOver.
- Update every locale in `AppLanguage.allCases`, retain SPDX/copyright headers, and keep builds warning-free.
- Do not edit `CHANGELOG.md`, bump versions, push, publish comments, or open a PR without an explicit user instruction.

## 1. Approved product behavior

### Dynamic Island

- Add **Chats** as a normal `NotchModule`, using the existing island page routing and spring resize behavior.
- The page shows the selected conversation, its messages, an animated waiting state before the first response text, a streaming assistant bubble, and a multi-line composer.
- Return sends; Shift-Return inserts a newline. An active input-method composition owns Return and Escape until composition ends.
- The top row provides recent-chat selection, New Chat, model selection, and Open Chats. Narrow beside-camera layouts use icons and menus rather than truncating several controls into each other.
- Opening the island on Chats focuses the composer when the panel is key. Leaving the page does not stop generation or clear the composer.

### Dedicated Chats window

- Use a standard `NSWindow`, not another transient overlay: native title bar, resize, minimize, full-screen, and reliable keyboard focus.
- Start at 760×560 points with a 560×420 minimum.
- A `NavigationSplitView` contains a searchable, most-recently-updated conversation sidebar and the selected transcript.
- Support New Chat, Rename, Delete with confirmation, model selection, connection status, copy-message, and Open Settings.
- Open it from the island's Open Chats action and from Quick Tools settings. It remains usable without Dynamic Island installed.
- Closing the window hides it but leaves shared chat state and any active response alive.

### Conversation behavior

- A new conversation starts with the configured default provider and model. Changing provider or model in either chat surface changes the selected conversation, not every historical conversation.
- The first user message supplies the initial title: whitespace collapsed, first line only, at most 60 Unicode characters. Later messages do not rewrite a manually renamed title.
- Requests contain user messages and completed assistant messages in chronological order. Partial assistant messages remain visible and copyable but are excluded from later model context.
- Empty or whitespace-only prompts never create a request.
- Stop before the first token saves no assistant bubble. Stop after text arrives saves that text as `.stopped`.
- A transport/server failure after text arrives saves the partial text as `.failed`; otherwise only the already-saved user message remains. Error details appear as transient UI state, not as fabricated assistant content.
- A successful but empty response is reported as an error and does not save an empty assistant message.
- Deleting the active conversation asks for confirmation, invalidates late callbacks, cancels the request, and persists the deletion.

## 2. Existing code to reuse

- `Sources/Vorssaint/Services/QuickTools/ScratchpadService.swift`: shared state and focus behavior across embedded and separate surfaces.
- `Sources/Vorssaint/Services/QuickTools/ScratchpadStore.swift`: failed reads revoke save authority; writes are verified.
- `Sources/Vorssaint/Services/PrivateFileStore.swift`: owner-only directories and atomic `0600` files.
- `Sources/Vorssaint/Services/Notch/NotchSupport.swift`: module identity, availability, ordering, sizing, and direct shortcut keys.
- `Sources/Vorssaint/Services/Notch/NotchService.swift`: `open(_:)`, direct-page routing, panel focus, and deferred handoff through `perform`.
- `Sources/Vorssaint/Services/Notch/NotchWindowHost.swift`: existing island silhouette and content transitions; no second animation system is needed.
- `Sources/Vorssaint/Services/AgentUsage/AgentPriceSource.swift` and `Services/Notch/NotchLyricsService.swift`: ephemeral sessions, response bounds, and redirect refusal.
- `Tests/NotchCompactTests.swift`: hidden AppKit-hosted SwiftUI interaction tests without displaying windows.

## 3. File map

### New production files

- `Sources/Vorssaint/Services/AIChat/AIChatModels.swift`
  - Conversation, message, provider, model, target, completion, and error values; title derivation and document sanitization.
- `Sources/Vorssaint/Services/AIChat/AIChatStore.swift`
  - Versioned `AIChats.json` loading, atomic saving, verification, and corrupt-store protection.
- `Sources/Vorssaint/Services/AIChat/AIChatProvider.swift`
  - Loopback endpoint validation, request bodies, model-list decoding, and provider capabilities.
- `Sources/Vorssaint/Services/AIChat/AIChatStreamParser.swift`
  - Byte-buffered Ollama NDJSON and OpenAI-compatible SSE parsing.
- `Sources/Vorssaint/Services/AIChat/AIChatClient.swift`
  - `AIChatServing` abstraction and production `LocalAIClient` transport.
- `Sources/Vorssaint/Services/AIChat/AIChatService.swift`
  - Shared conversations, selection, drafts, model cache, streaming lifecycle, cancellation, and save state.
- `Sources/Vorssaint/Services/AIChat/AIChatWindowController.swift`
  - Standard Chats window ownership and presentation.
- `Sources/Vorssaint/Core/AIChatStrings.swift`
  - Every new user-facing string in all 15 locales.
- `Sources/Vorssaint/UI/AIChat/AIChatComposer.swift`
  - Native multi-line composer and deterministic Return/Shift-Return/IME routing.
- `Sources/Vorssaint/UI/AIChat/AIChatTranscriptView.swift`
  - Shared messages, waiting indicator, streaming text, insertion motion, copy actions, and bottom-following behavior.
- `Sources/Vorssaint/UI/AIChat/AIChatView.swift`
  - Searchable history sidebar and full-window conversation layout.
- `Sources/Vorssaint/UI/AIChat/AIChatSettings.swift`
  - Provider, endpoint, default model, refresh, privacy caption, and Open Chats controls.
- `Sources/Vorssaint/UI/Notch/NotchAIChatView.swift`
  - Compact interactive island page and noninteractive Settings preview.

### New test files

- `Tests/AIChatModelTests.swift` — model invariants, titles, ordering, filtering, and endpoint validation.
- `Tests/AIChatStoreTests.swift` — round trips, permissions, corruption, failed writes, and selection repair.
- `Tests/AIChatClientTests.swift` — request fixtures, model decoding, byte-split streaming, cancellation, and HTTP failures.
- `Tests/AIChatServiceTests.swift` — shared-state and generation lifecycle using fake clients and temporary stores.
- `Tests/AIChatViewTests.swift` — composer keys, scrolling policy, accessibility, and hidden-view layout.

### Existing files to modify

- Feature lifecycle:
  - `Sources/Vorssaint/Core/FeatureCatalog.swift`
  - `Sources/Vorssaint/Core/FeaturePresets.swift`
  - `Sources/Vorssaint/Core/ReleaseChangeAliases.swift`
  - `Sources/Vorssaint/App/FeatureRuntime.swift`
  - `Sources/Vorssaint/App/AppDelegate.swift`
- Preferences and backup boundaries:
  - `Sources/Vorssaint/Core/Defaults.swift`
  - `Sources/Vorssaint/Core/SettingsBackupSupport.swift`
- Dynamic Island:
  - `Sources/Vorssaint/Services/Notch/NotchSupport.swift`
  - `Sources/Vorssaint/Services/Notch/NotchService.swift`
  - `Sources/Vorssaint/UI/Notch/NotchView.swift`
  - `Sources/Vorssaint/UI/Settings/NotchSettings.swift`
  - `Sources/Vorssaint/UI/Settings/NotchContentEditor.swift`
  - `Sources/Vorssaint/Core/NotchEditorStrings.swift`
- Settings and search:
  - `Sources/Vorssaint/UI/Settings/QuickToolsSettings.swift`
  - `Sources/Vorssaint/UI/Settings/FeatureVisibilitySupport.swift`
  - `Sources/Vorssaint/UI/Settings/FeatureHubSettings.swift`
  - `Sources/Vorssaint/UI/Settings/SettingsDirectory.swift`
- Test registration and related contracts:
  - `build.sh`
  - `Tests/MetricsTests.swift`
  - `Tests/generate_sources.py`
  - `Tests/FeatureCatalogTests.swift`
  - `Tests/NotchDestinationTests.swift`
  - `Tests/NotchSettingsChoiceTests.swift`
  - `Tests/SettingsFeatureTests.swift`
  - `Tests/SettingsSearchCoverageTests.swift`
- Documentation:
  - `README.md`
  - `docs/PRIVACY.md`
  - `docs/TROUBLESHOOTING.md`

### Deliberately unchanged

- `Package.swift`: recursive app-source discovery already covers new Swift files and no dependency is added.
- `Sources/Vorssaint/Services/AgentUsage/*`: inference chats are not coding-agent usage records and must not enter those totals.
- `Sources/Vorssaint/Services/SelfUninstall.swift`: complete uninstall already removes the app's Application Support container; feature uninstall alone preserves chats.
- `Resources/Info.plist`: no new permission is planned for loopback HTTP. If manual testing shows an ATS failure, the only permitted fallback is a narrowly scoped `NSAppTransportSecurity` → `NSAllowsLocalNetworking` entry followed by the same tests; never add `NSAllowsArbitraryLoads`.
- `CHANGELOG.md`: maintained by the maintainer.

---

## Task 1: Add conversation models and corruption-safe storage

**Files:**
- Create: `Sources/Vorssaint/Services/AIChat/AIChatModels.swift`
- Create: `Sources/Vorssaint/Services/AIChat/AIChatStore.swift`
- Create: `Tests/AIChatModelTests.swift`
- Create: `Tests/AIChatStoreTests.swift`
- Modify: `build.sh` (`TEST_SOURCES`)
- Modify: `Tests/MetricsTests.swift` (new `ai-chat` suite)

**Interfaces:**

```swift
enum AIChatProvider: String, Codable, CaseIterable {
    case ollama, lmStudio, openAICompatible
}

enum AIChatRole: String, Codable { case user, assistant }
enum AIChatCompletion: String, Codable { case complete, stopped, failed }

struct AIChatMessage: Codable, Equatable, Identifiable {
    let id: UUID
    let role: AIChatRole
    var content: String
    let createdAt: Date
    var completion: AIChatCompletion
}

struct AIChatConversation: Codable, Equatable, Identifiable {
    let id: UUID
    var title: String
    var provider: AIChatProvider
    var model: String
    let createdAt: Date
    var updatedAt: Date
    var messages: [AIChatMessage]
}

struct AIChatDocument: Codable, Equatable {
    static let currentVersion = 1
    var version: Int
    var conversations: [AIChatConversation]
    var selectedID: UUID?

    static func title(fromFirstPrompt prompt: String) -> String
    func sanitized() -> AIChatDocument
}

struct AIChatStore {
    init(directoryURL: URL?)
    mutating func load() throws -> AIChatDocument
    @discardableResult mutating func save(_ document: AIChatDocument) -> Bool
}
```

- [ ] **Step 1: Register the focused suite and write failing model tests**

Add the new pure production sources to `TEST_SOURCES`, add `("ai-chat", ...)` to `Tests/MetricsTests.swift`, and register the model/store tests there. Pin these behaviors with `TestSuite.expect` assertions:

```swift
let prompt = "  Hello\nworld  "
suite.expect(AIChatDocument.title(fromFirstPrompt: prompt) == "Hello",
             "a chat title uses the first nonempty prompt line without surrounding whitespace")
```

Also cover: a 61+-character title is capped at 60 without splitting a grapheme; an empty prompt produces the localized New Chat fallback at the service layer; conversation order is descending `updatedAt`; duplicate conversation/message IDs are removed; a missing `selectedID` falls back to the newest conversation; an empty document keeps `selectedID == nil`; request history excludes `.stopped` and `.failed` assistant messages.

- [ ] **Step 2: Run the tests and confirm the expected failure**

Run: `./build.sh --test-suite=ai-chat`

Expected: compilation fails because the AI chat types and suite registration do not yet have implementations.

- [ ] **Step 3: Implement models and store**

Store one versioned document at `PrivateFileStore.containerURL/AIChats.json`. Use `JSONEncoder`/`JSONDecoder`, `PrivateFileStore.createDirectory`, and `PrivateFileStore.write`. Match `ScratchpadStore`'s central safety rule: `canSave` is false until a complete load succeeds, and every failed load resets it. A missing file produces an empty version-1 document; malformed JSON, an unsupported version, or a read permission failure throws without replacing bytes. Saving encodes the sanitized document, writes atomically, reads it back for byte equality, and only then updates `lastSavedDocument`.

- [ ] **Step 4: Add failing store fixtures, then make them pass**

Using a fresh temporary directory per fixture, prove:

```swift
suite.expect(!store.save(empty), "chat storage cannot write before a successful load")
let loaded = try store.load()
suite.expect(store.save(original), "a successfully read store accepts chat writes")
let reopened = try store.load()
suite.expect(reopened == original, "messages, targets, selection, and timestamps survive reopening")
```

Additionally verify `0600` file permissions; damaged JSON and unsupported versions preserve exact bytes and block subsequent saves; unavailable containers fail closed; a valid document round-trips Unicode, CJK, emoji, multiline code, partial-message state, and multiple conversations; a failed write leaves the in-memory document eligible for a later retry.

- [ ] **Step 5: Run the focused suite and commit**

Run: `./build.sh --test-suite=ai-chat`

Expected: `ai-chat: OK` and all new assertions pass.

Commit:

```bash
git add Sources/Vorssaint/Services/AIChat/AIChatModels.swift Sources/Vorssaint/Services/AIChat/AIChatStore.swift Tests/AIChatModelTests.swift Tests/AIChatStoreTests.swift Tests/MetricsTests.swift build.sh
git commit -m "feat(chat): add private conversation storage"
```

---

## Task 2: Implement loopback providers and incremental streaming

**Files:**
- Create: `Sources/Vorssaint/Services/AIChat/AIChatProvider.swift`
- Create: `Sources/Vorssaint/Services/AIChat/AIChatStreamParser.swift`
- Create: `Sources/Vorssaint/Services/AIChat/AIChatClient.swift`
- Create: `Tests/AIChatClientTests.swift`
- Modify: `build.sh` and `Tests/MetricsTests.swift` only to include/register the new test file if needed.

**Interfaces:**

```swift
struct AIChatModel: Equatable, Identifiable {
    let id: String
    var displayName: String { id }
}

struct AIChatTarget: Equatable {
    var provider: AIChatProvider
    var baseURL: URL
    var model: String
}

enum AIChatError: Error, Equatable {
    case invalidEndpoint
    case unavailable
    case httpStatus(Int)
    case server(String)
    case malformedResponse
    case requestTooLarge
    case responseTooLarge
    case emptyResponse
    case cancelled
}

protocol AIChatServing {
    func models(for target: AIChatTarget) async throws -> [AIChatModel]
    func stream(messages: [AIChatMessage], target: AIChatTarget) -> AsyncThrowingStream<String, Error>
}

struct AIChatStreamParser {
    init(provider: AIChatProvider)
    mutating func feed(_ bytes: Data) throws -> [String]
    mutating func finish() throws -> [String]
}
```

**Provider contract:** Recheck the official documentation immediately before coding:

- Ollama chat: <https://docs.ollama.com/api/chat>
- Ollama models: <https://docs.ollama.com/api/tags>
- Ollama errors: <https://docs.ollama.com/api/errors>
- LM Studio chat compatibility: <https://lmstudio.ai/docs/developer/openai-compat/chat-completions>
- LM Studio models: <https://lmstudio.ai/docs/developer/openai-compat/models>

- [ ] **Step 1: Write failing endpoint and payload tests**

Pin the exact request shapes:

| Provider | Model discovery | Chat |
| --- | --- | --- |
| Ollama | `GET /api/tags` | `POST /api/chat`, NDJSON, `{ "model": ..., "messages": ..., "stream": true }` |
| LM Studio / compatible | `GET <base>/models` | `POST <base>/chat/completions`, SSE, `{ "model": ..., "messages": ..., "stream": true }` |

Accept loopback host spellings and default ports. Reject non-HTTP(S) schemes, remote hosts, embedded usernames/passwords, query/fragment components, malformed ports, and empty model IDs. Preserve a custom base path such as `/api/v1`; the settings hint must show that an OpenAI base URL normally ends in `/v1`.

- [ ] **Step 2: Write failing stream-parser tests before transport code**

Feed identical fixtures as one buffer, one byte at a time, and at varied multibyte UTF-8 boundaries. Cover:

- Ollama `message.content` chunks, `done: true`, CRLF, a final record without a newline, and a mid-stream `{"error":"..."}` object.
- OpenAI `data: {...}` events, comments, blank-line event boundaries, empty deltas, `finish_reason`, and `data: [DONE]`.
- Split JSON tokens, split emoji/CJK, split CRLF pairs, multiple records in one packet, malformed JSON, missing required fields, and server error payloads.
- `thinking`, `reasoning_content`, and `tool_calls` never become visible answer text.

Example assertion:

```swift
for split in 0...fixture.count {
    var parser = AIChatStreamParser(provider: .ollama)
    let text = try parser.feed(fixture.prefix(split)) + parser.feed(fixture.suffix(from: split))
    suite.expect((try parser.finish()).isEmpty, "a split record has no duplicate trailer")
    suite.expect(text.joined() == "Hello 👋🏽", "Ollama text survives every byte split: \(split)")
}
```

- [ ] **Step 3: Implement parsers and model decoding**

Split bytes before decoding UTF-8 so a multibyte character cannot turn into replacement characters at a packet boundary. NDJSON consumes newline-delimited objects. SSE buffers complete events, joins repeated `data:` lines with newlines, ignores comments and non-data fields, and terminates on `[DONE]`. Decode only the supported content fields. Reject malformed records with a typed `AIChatError.malformedResponse` rather than silently skipping answer corruption.

Ollama model IDs use nonempty `model`, falling back to `name`; entries with a nonempty `remote_host` are excluded from this local-only version. OpenAI-compatible models use `data[].id`. Trim IDs, deduplicate them, and sort deterministically with localized case-insensitive comparison.

- [ ] **Step 4: Implement the ephemeral transport**

Use `URLSessionConfiguration.ephemeral` with no cache, cookies, or credential storage. Refuse every redirect and revalidate the final request URL before sending. Model discovery accepts only HTTP 200, has a 10-second request timeout, and is capped at 1 MiB. Chat accepts only HTTP 200 and remains active until done, cancellation, or failure; cap one assistant response at 4 MiB of UTF-8 and reject a serialized request over 4 MiB with `AIChatError.requestTooLarge`.

Retain the session/delegate for the request lifetime. `AsyncThrowingStream` termination must cancel its `URLSessionTask`; explicit Stop and stream-driven cancellation both finish exactly once. Map connection refusal/offline, HTTP status, provider-reported error, malformed response, oversized content, and cancellation into typed errors without logging prompts or response text.

- [ ] **Step 5: Run provider tests and commit**

Run: `./build.sh --test-suite=ai-chat`

Expected: every parser split produces the same text; remote endpoint and redirect cases fail closed; model lists deduplicate and exclude declared Ollama remote models.

Commit:

```bash
git add Sources/Vorssaint/Services/AIChat/AIChatProvider.swift Sources/Vorssaint/Services/AIChat/AIChatStreamParser.swift Sources/Vorssaint/Services/AIChat/AIChatClient.swift Tests/AIChatClientTests.swift build.sh Tests/MetricsTests.swift
git commit -m "feat(chat): stream local model responses"
```

---

## Task 3: Build the shared conversation and generation service

**Files:**
- Create: `Sources/Vorssaint/Services/AIChat/AIChatService.swift`
- Create: `Tests/AIChatServiceTests.swift`
- Modify: `build.sh`

**Interfaces:**

```swift
@MainActor
final class AIChatService: ObservableObject {
    static let shared: AIChatService

    init(store: AIChatStore, client: AIChatServing, defaults: UserDefaults,
         now: @escaping () -> Date, makeID: @escaping () -> UUID)

    @Published private(set) var document: AIChatDocument
    @Published private(set) var streaming: AIChatStreamingState?
    @Published private(set) var models: [AIChatModel]
    @Published private(set) var isLoadingModels: Bool
    @Published private(set) var loadFailed: Bool
    @Published private(set) var saveFailed: Bool
    @Published private(set) var error: AIChatError?

    func loadIfNeeded() -> Bool
    func newChat()
    func selectChat(_ id: UUID)
    func renameChat(_ id: UUID, to name: String)
    func deleteChat(_ id: UUID)
    func chooseTarget(_ target: AIChatTarget)
    func refreshModels()
    func draft(for id: UUID) -> String
    func updateDraft(_ text: String, for id: UUID)
    func messages(for id: UUID) -> [AIChatMessage]
    func send(_ draft: String)
    func stop()
    func suspend()
}
```

```swift
struct AIChatStreamingState: Equatable {
    let id: UUID
    let conversationID: UUID
    let messageID: UUID
    let target: AIChatTarget
    var text: String
}
```

`AIChatStreamingState` contains a unique generation ID, conversation ID, assistant message ID, immutable target snapshot, and accumulated text. `messages(for:)` appends that in-progress assistant message only to its owning conversation.

- [ ] **Step 1: Write failing service tests with fake transport and clock**

Use an injectable `AIChatServing`, store, ID generator, and clock. A controllable fake stream must hold a response open, emit text on demand, fail on demand, and record cancellation. Test the complete state sequence:

```swift
service.newChat()
service.send("First question")
suite.expect(storeDocument.messages.last?.role == .user,
             "the user turn is saved before inference starts")
fake.emit("Hello")
suite.expect(service.messages(for: chatID).last?.content == "Hello",
             "the shared transcript exposes the live assistant turn")
fake.finish()
suite.expect(storeDocument.messages.last?.completion == .complete
                 && service.streaming == nil,
             "completion persists once and releases the composer")
```

- [ ] **Step 2: Cover lifecycle, isolation, and persistence failures**

Prove all of these before implementation:

- Empty prompts and a second concurrent Send create no request.
- New/select/rename/delete operations update the correct conversation and persist immediately.
- Per-conversation drafts survive selection and surface changes in memory, remain isolated between chats, clear only after an accepted Send, and are not written to disk.
- The first prompt sets the title once; manual rename survives later turns.
- Changing target affects only the selected conversation and is rejected while that conversation is generating.
- Model results are cached by provider plus normalized base URL; a slow earlier lookup cannot replace a newer target's results.
- Switching chats or removing either UI surface does not cancel generation; late chunks update only the original conversation.
- Stop with no text saves no assistant message; Stop with text saves `.stopped`; failure with text saves `.failed`; empty successful output produces `emptyResponse` without an empty saved message.
- Late completion from a cancelled generation cannot mutate a newer request or resurrect a deleted chat.
- Save failure keeps in-memory text and sets `saveFailed`; a later successful write clears it. Load failure disables sending and preserves the damaged file.
- `suspend()` cancels model discovery, saves any nonempty partial response, flushes pending state, and invalidates late callbacks.

- [ ] **Step 3: Implement the service state machine**

Persist the user turn and chat metadata before starting the stream. Snapshot the target so settings edits cannot alter an active request. Accumulate stream text in memory and publish it to both surfaces without writing to disk per token. Finalize through one generation-ID-checked path for completion, Stop, failure, deletion, and quit. Save at turn end and before app termination.

Keep model discovery and history loading lazy until a caller actually opens a chat surface. Implement and test `suspend()` independently of the feature catalog here; Task 4 connects it to app termination and adds `syncWithPreferences()` after `AppFeature.aiChat` exists, so this task introduces no unavailable symbol or inert placeholder method.

- [ ] **Step 4: Run service and storage tests and commit**

Run: `./build.sh --test-suite=ai-chat`

Expected: all model, store, client, and service tests pass, including cancellation and late-callback cases.

Commit:

```bash
git add Sources/Vorssaint/Services/AIChat/AIChatService.swift Tests/AIChatServiceTests.swift build.sh
git commit -m "feat(chat): coordinate conversations and streaming"
```

---

## Task 4: Register the opt-in feature and add provider settings

**Files:**
- Create: `Sources/Vorssaint/Core/AIChatStrings.swift`
- Create: `Sources/Vorssaint/UI/AIChat/AIChatSettings.swift`
- Modify: `Sources/Vorssaint/Core/FeatureCatalog.swift`
- Modify: `Sources/Vorssaint/Core/FeaturePresets.swift`
- Modify: `Sources/Vorssaint/Core/ReleaseChangeAliases.swift`
- Modify: `Sources/Vorssaint/Core/Defaults.swift`
- Modify: `Sources/Vorssaint/Core/SettingsBackupSupport.swift`
- Modify: `Sources/Vorssaint/App/FeatureRuntime.swift`
- Modify: `Sources/Vorssaint/App/AppDelegate.swift`
- Modify: `Sources/Vorssaint/UI/Settings/QuickToolsSettings.swift`
- Modify: `Sources/Vorssaint/UI/Settings/FeatureVisibilitySupport.swift`
- Modify: `Sources/Vorssaint/UI/Settings/FeatureHubSettings.swift`
- Modify: `Sources/Vorssaint/UI/Settings/SettingsDirectory.swift`
- Modify: `Tests/FeatureCatalogTests.swift`
- Modify: `Tests/AIChatServiceTests.swift`
- Modify: `Tests/SettingsFeatureTests.swift`
- Modify: `Tests/SettingsSearchCoverageTests.swift`
- Modify: `build.sh`

**Preferences:**

```text
aiChatProvider                 = "ollama"       // default for new chats; portable
aiChatModel                    = ""             // default for new chats; portable
aiChatOllamaBaseURL            = "http://127.0.0.1:11434" // this Mac only
aiChatLMStudioBaseURL          = "http://127.0.0.1:1234/v1" // this Mac only
aiChatCustomBaseURL            = "http://127.0.0.1:8080/v1" // this Mac only
notchAIChat                    = true           // page choice once installed; portable
featureAvailable.aiChat        = false          // opt-in feature availability
```

- [ ] **Step 1: Write failing catalog, lifecycle, and backup tests**

Update the intentionally pinned feature count from 80 to 81 and append `aiChat` in canonical Tools order immediately after `scratchpad`. Assert a unique stable raw value, `.tools` group, no permissions, no enable keys, `.idle` energy, opt-in availability, and a Quick Tools `aiChat` Settings anchor. Add `ReleaseChangeAliases` entries for `ai chat`, `local ai chat`, `chats`, `ollama`, and `lm studio`.

Extend settings tests to prove provider/model/notch choices export, every base URL is excluded as machine-specific state, and no `AIChats.json` path or chat-content preference is part of `SettingsBackupSupport.exportKeys()`. In `AIChatServiceTests`, add failing availability-sync cases: disabling the feature cancels model lookup and generation without deleting history; enabling it performs no history read or network request until a chat surface opens.

- [ ] **Step 2: Implement registration and teardown**

Add the exhaustive catalog switches and the initial `FeatureRuntime` binding for `AIChatService`. Add `AIChatService.syncWithPreferences()` here: when `AppFeature.aiChat` is unavailable it cancels model lookup and generation while retaining the on-disk document; when available it stays lazy and starts neither a history read nor a request. Task 5 extends the runtime binding with `AIChatWindowController` after creating it. Unavailable means no timer, polling, window, or inference remains active. Add an availability-guarded `AIChatService.shared.suspend()` beside the existing termination flush in `AppDelegate` so quitting cannot leave a stream or unsaved partial response behind.

- [ ] **Step 3: Add localized settings and failing search/localization checks**

At this task, `AIChatSettings` exposes the provider picker, endpoint field with Reset to Default, default-model picker, Refresh Models, connection status, and a plain-language privacy caption; Task 5 adds its Open Chats button with the window controller. Provider changes reset only the new-chat model default and load models only on explicit refresh or the next chat opening. Invalid endpoint text stays visible for correction but cannot be used for inference.

Define all labels, errors, empty states, accessibility text, and formatted strings in `AIChatStrings.swift` for every `AppLanguage`. Use `LocalizationTests.check` through the existing automatically discovered `FeatureStrings.aiChat` factory and extend the search-coverage contract so every new Settings row resolves to searchable words.

- [ ] **Step 4: Run focused integration tests and commit**

Run:

```bash
./build.sh --test-suite=ai-chat
./build.sh --test-suite=features
./build.sh --test-suite=settings
./build.sh --test-suite=localization
```

Expected: all four suites pass; existing feature availability and backup behavior remain unchanged.

Commit:

```bash
git add Sources/Vorssaint/Core/AIChatStrings.swift Sources/Vorssaint/UI/AIChat/AIChatSettings.swift Sources/Vorssaint/Core/FeatureCatalog.swift Sources/Vorssaint/Core/FeaturePresets.swift Sources/Vorssaint/Core/ReleaseChangeAliases.swift Sources/Vorssaint/Core/Defaults.swift Sources/Vorssaint/Core/SettingsBackupSupport.swift Sources/Vorssaint/App/FeatureRuntime.swift Sources/Vorssaint/App/AppDelegate.swift Sources/Vorssaint/UI/Settings/QuickToolsSettings.swift Sources/Vorssaint/UI/Settings/FeatureVisibilitySupport.swift Sources/Vorssaint/UI/Settings/FeatureHubSettings.swift Sources/Vorssaint/UI/Settings/SettingsDirectory.swift Tests/FeatureCatalogTests.swift Tests/AIChatServiceTests.swift Tests/SettingsFeatureTests.swift Tests/SettingsSearchCoverageTests.swift build.sh
git commit -m "feat(chat): add local provider settings"
```

---

## Task 5: Add the shared transcript, native composer, and Chats window

**Files:**
- Create: `Sources/Vorssaint/Services/AIChat/AIChatWindowController.swift`
- Create: `Sources/Vorssaint/UI/AIChat/AIChatComposer.swift`
- Create: `Sources/Vorssaint/UI/AIChat/AIChatTranscriptView.swift`
- Create: `Sources/Vorssaint/UI/AIChat/AIChatView.swift`
- Create: `Tests/AIChatViewTests.swift`
- Modify: `Sources/Vorssaint/App/FeatureRuntime.swift`
- Modify: `Sources/Vorssaint/UI/AIChat/AIChatSettings.swift`
- Modify: `build.sh` and `Tests/MetricsTests.swift` as needed for view tests.

**Interfaces:**

```swift
struct AIChatComposer: NSViewRepresentable {
    @Binding var text: String
    var isSending: Bool
    var canSend: Bool
    var onSend: () -> Void
}

enum AIChatTranscriptPresentation {
    case window, island
}

struct AIChatTranscriptView: View {
    let conversationID: UUID
    var presentation: AIChatTranscriptPresentation
}

final class AIChatWindowController: NSObject, NSWindowDelegate {
    static let shared: AIChatWindowController
    var isVisible: Bool { get }
    func show()
    func hide()
    func syncWithPreferences()
}
```

- [ ] **Step 1: Write failing composer-routing tests**

Use a pure key-routing helper plus a hidden `NSTextView` fixture. Pin this table:

| Input | Result |
| --- | --- |
| Return with nonempty trimmed draft | Call Send once; do not insert a newline |
| Return with empty/whitespace draft | Do nothing; do not insert a newline |
| Shift-Return | Insert the system newline and preserve the draft |
| Return during `hasMarkedText()` | Pass to the input method; never Send |
| Escape during marked composition | Pass to the input method |
| Send while another generation is active | Disabled; no callback |
| IME, CJK, emoji, and multi-line code | Preserve exact text and valid selection ranges |

- [ ] **Step 2: Implement the composer and shared transcript**

Use an AppKit-backed editable `NSTextView` for reliable nonactivating-panel focus. Keep the Send/Stop button visible and accessible, preserve a per-conversation draft in `AIChatService`, and clear the draft only after the user turn is accepted.

The transcript uses `ScrollViewReader` and `LazyVStack`: user messages align trailing and assistant messages leading; text remains selectable; copy is available per message; partial messages carry an Incomplete label. Show three animated dots only while waiting for the first text chunk. Append streamed text to the existing bubble without a per-token opacity animation.

Add new-message insertion with opacity plus a small bottom offset, and animate scrolling only when the user was already near the bottom. When the user scrolls upward, hold that position until they return to the bottom or explicitly choose the latest message. Honor `accessibilityReduceMotion` by removing dot motion, insertion movement, and animated scrolling. VoiceOver labels identify You/Assistant, model, and Incomplete state without announcing every delta.

- [ ] **Step 3: Build the dedicated window**

`AIChatView` uses a `NavigationSplitView`. The sidebar has a search field, New Chat, and rows containing title, latest-message preview, relative updated time, and an active-response indicator. Search matches title and latest preview case-insensitively and diacritic-insensitively. The detail contains target/model selection, connection/save errors, transcript, composer, Rename, Delete, and Open Settings. Delete confirmation names the conversation and cancels active work only after confirmation.

`AIChatWindowController.show()` gates on `AppFeature.aiChat`, loads through the service, creates an initial chat when none exists, activates Vorssaint, and presents a standard keyable `NSWindow` hosting the view. Restore a valid on-screen frame during the process and center only when needed. Add the deferred Open Chats button to `AIChatSettings` and cover its route in the view tests. Window close hides without cancelling generation; feature uninstall hides and releases the window. Extend the existing `FeatureRuntime` `.aiChat` binding to sync both the service and this window controller now that both types exist.

- [ ] **Step 4: Add hidden-view behavior and layout tests**

Without ordering windows on screen, verify sidebar filtering/ordering, New Chat selection, Rename/Delete routing, target-picker state, draft preservation across chat selection, copy output, Send/Stop enablement, bottom-following policy, and Reduce Motion decisions. Host both window and island transcript presentations offscreen at 560×420, 760×560, and the narrowest island content width; assert finite fitting sizes, visible composer bounds, no forced full-history layout, and no duplicated streaming message.

- [ ] **Step 5: Run tests and commit**

Run:

```bash
./build.sh --test-suite=ai-chat
./build.sh --test-suite=overlays
```

Expected: all chat tests pass and existing overlay behavior remains unchanged.

Commit:

```bash
git add Sources/Vorssaint/Services/AIChat/AIChatWindowController.swift Sources/Vorssaint/UI/AIChat/AIChatComposer.swift Sources/Vorssaint/UI/AIChat/AIChatTranscriptView.swift Sources/Vorssaint/UI/AIChat/AIChatView.swift Sources/Vorssaint/UI/AIChat/AIChatSettings.swift Sources/Vorssaint/App/FeatureRuntime.swift Tests/AIChatViewTests.swift build.sh Tests/MetricsTests.swift
git commit -m "feat(chat): add searchable chats window"
```

---

## Task 6: Integrate the Dynamic Island page and chat motion

**Files:**
- Create: `Sources/Vorssaint/UI/Notch/NotchAIChatView.swift`
- Modify: `Sources/Vorssaint/Services/Notch/NotchSupport.swift`
- Modify: `Sources/Vorssaint/Services/Notch/NotchService.swift`
- Modify: `Sources/Vorssaint/UI/Notch/NotchView.swift`
- Modify: `Sources/Vorssaint/UI/Settings/NotchSettings.swift`
- Modify: `Sources/Vorssaint/UI/Settings/NotchContentEditor.swift`
- Modify: `Sources/Vorssaint/Core/NotchEditorStrings.swift`
- Modify: `Tests/NotchDestinationTests.swift`
- Modify: `Tests/generate_sources.py`
- Modify: `Tests/NotchSettingsChoiceTests.swift`
- Modify: `Tests/AIChatViewTests.swift`
- Modify: `build.sh`

**Interfaces:**

```swift
enum NotchModule: String, CaseIterable, Identifiable {
    // Existing cases remain unchanged; append:
    case aiChat
}

extension NotchSupport {
    static func routesAIChat(in defaults: UserDefaults = .standard) -> Bool
}

extension NotchService {
    @discardableResult func showAIChat(toggle: Bool) -> Bool
}
```

`routesAIChat` requires an enabled island, the `notchAIChat` choice, and `.aiChat` in `modules(in:)`; `showAIChat` additionally requires `acceptsUserInteraction`, matching `showScratchpad`.

- [ ] **Step 1: Write failing module and routing contracts**

Pin `NotchModule.aiChat.rawValue == "aiChat"`, symbol `bubble.left.and.bubble.right`, unique direct key `h`, and availability through `AppFeature.aiChat`. Assert the module is absent when AI Chat is uninstalled or `notchAIChat` is false, and `routesAIChat` is false when Dynamic Island is off. When installed and shown, it is present after existing saved modules; opening via `showAIChat` selects only `.aiChat`; optional toggle collapses only when that page is already open; uninstalling the selected feature falls back to an available module.

Update the `NotchSettingsChoiceTests` localized title list and `NotchDestinationTests` production-body doubles rather than bypassing the real route. Extend the `NotchDestinations.swift` generation block in `Tests/generate_sources.py` to extract `showAIChat` and replace its `NotchSupport.routesAIChat()` read with `NotchSupport.routesAIChat(in: ReviewDefaults.current)`, following the adjacent `showScratchpad` extraction exactly.

- [ ] **Step 2: Add module routing and page sizing**

Add `NotchView` title/content cases, `NotchSupport` availability/sizing, and `NotchService.showAIChat(toggle:)`. In `NotchSupport.modules(in:)`, add the explicit `.aiChat` filter for `notchAIChat`, following the timer/calendar enable filters; `routesAIChat` separately applies the island's enabled state. Chat uses the normal content budget and fills it with an internal transcript scroll view plus fixed composer; do not place the composer inside `NotchView`'s outer vertical page scroll. The existing `NotchWindowHost` performs opening, replacement, and collapse motion.

The Open Chats action calls:

```swift
service.perform { AIChatWindowController.shared.show() }
```

This lets the island close before activating the standard window while the service keeps the same selected chat and stream.

- [ ] **Step 3: Implement the compact interactive page**

`NotchAIChatView` observes `AIChatService`, calls `loadIfNeeded()` on appearance, and starts model discovery only for an uncached target. Its band provides current-chat/recent-chat selection and New Chat on the leading side, with target selection and Open Chats on the trailing side. Keep beside-camera controls icon-only with localized help and accessibility labels. The main area reuses `AIChatTranscriptView` and `AIChatComposer` so both surfaces show the same messages, drafts, waiting state, errors, and Stop behavior.

Focus the native composer after the island becomes key. Removing/readding the view must not restart generation or trigger duplicate model discovery. Offline and missing-model states explain how to start the selected provider and offer Retry plus Open Settings.

- [ ] **Step 4: Add safe Settings preview and localization**

`NotchSettings` gets the `notchAIChat` preference, content option, destinations row, and configuration signature entry. `NotchContentEditor` gets a tint and a static Chats preview that never focuses an editor, reads private chat history, or starts network work. Add `aiChatSummary` to `NotchEditorStrings` and its module switch in every locale; reuse `FeatureStrings.aiChat` for the page title.

- [ ] **Step 5: Verify island behavior and commit**

Run:

```bash
./build.sh --test-suite=ai-chat
./build.sh --test-suite=notch
./build.sh --test-suite=settings
./build.sh --test-suite=localization
```

Expected: module gating, direct opening, page sizing, focus, shared streaming, static preview, search, and localization tests pass. Existing island transitions and other module selections remain unchanged.

Commit:

```bash
git add Sources/Vorssaint/UI/Notch/NotchAIChatView.swift Sources/Vorssaint/Services/Notch/NotchSupport.swift Sources/Vorssaint/Services/Notch/NotchService.swift Sources/Vorssaint/UI/Notch/NotchView.swift Sources/Vorssaint/UI/Settings/NotchSettings.swift Sources/Vorssaint/UI/Settings/NotchContentEditor.swift Sources/Vorssaint/Core/NotchEditorStrings.swift Tests/NotchDestinationTests.swift Tests/generate_sources.py Tests/NotchSettingsChoiceTests.swift Tests/AIChatViewTests.swift build.sh
git commit -m "feat(notch): add local AI chats"
```

---

## Task 7: Document behavior and run acceptance validation

**Files:**
- Modify: `README.md`
- Modify: `docs/PRIVACY.md`
- Modify: `docs/TROUBLESHOOTING.md`

- [ ] **Step 1: Document the feature and its exact data boundary**

Add Chats to Everyday tools and Dynamic Island in `README.md`, including local streaming, history, Stop, and the dedicated window. In `docs/PRIVACY.md`, add a network-list entry that names the loopback-only restriction, model-list GET requests, chat POST requests, full-conversation context, lack of cookies/credentials/redirects, owner-only `AIChats.json`, settings-backup exclusion, and uninstall behavior. Explain that the selected model runtime controls execution; Vorssaint excludes Ollama entries declaring `remote_host`, but older runtimes may not expose equivalent remote-execution metadata.

In `docs/TROUBLESHOOTING.md`, document starting Ollama/LM Studio, loading a model, confirming the port/base path, the unauthenticated-loopback limitation, offline Retry, and starting a new chat when the serialized request exceeds 4 MiB. Never ask users to include private conversation text in a bug report.

- [ ] **Step 2: Run the complete automated validation**

Run:

```bash
./build.sh --test
./build.sh --dev
./build/VorssaintDeveloper --selftest
./build.sh
./build/Vorssaint --selftest
```

Expected: all tests, both builds, and both selftests complete without warnings or failures. Record actual results and any untested runtime behavior plainly; compilation alone does not prove island interaction.

- [ ] **Step 3: Exercise real Ollama and LM Studio servers**

For each provider, using a model already installed by the user:

1. Open Chats through Settings, refresh models, and choose a model.
2. Open the island page, send a prompt, watch the waiting indicator and incremental response, then ask a follow-up that depends on the first turn.
3. Send Unicode, CJK, emoji, and multi-line code; verify Return, Shift-Return, and an IME composition.
4. Stop once before the first token and once during text; relaunch and confirm only the expected partial message persisted.
5. Stop the server and send; verify the saved user turn, useful error, Retry after restart, and absence of prompt/response content in logs.
6. Open the larger window during a response; confirm one continuous stream, then start and rename a new chat there and reopen it in the island.
7. Search history, scroll upward during streaming without being pulled down, copy a partial response, and delete a chat through confirmation.
8. Repeat island checks on a physical notch and a simulated capsule, in compact/spacious/custom sizes, with Reduce Motion and VoiceOver enabled.

- [ ] **Step 4: Exercise lifecycle, privacy, and failure recovery**

Verify collapsing the island and closing Chats do not cancel generation; feature uninstall cancels work and removes both surfaces without deleting history; reinstall restores it; app quit flushes a partial response; corrupt `AIChats.json` blocks writes and remains byte-for-byte intact; settings export contains no chat content or base URLs; complete uninstall removes the stored document through the existing container cleanup. Test cleartext loopback HTTP on macOS 14 before considering any `Info.plist` change.

- [ ] **Step 5: Commit documentation after validation**

```bash
git add README.md docs/PRIVACY.md docs/TROUBLESHOOTING.md
git commit -m "docs(chat): explain local inference and history"
```

---

## Coverage check

- **Island opening and back-and-forth:** Tasks 3 and 6 add the shared turn lifecycle, `.aiChat` module, direct route, focus, transcript, and composer.
- **Ollama, LM Studio, and compatible local models:** Task 2 implements both documented wire formats, model discovery, endpoint validation, streaming, and cancellation.
- **Chat animations:** Tasks 5 and 6 use existing island shape motion plus accessible message insertion, waiting dots, streaming updates, and bottom-following scroll.
- **Saved conversations:** Tasks 1 and 3 provide owner-only, corruption-safe persistence and save checkpoints for complete, stopped, and failed turns.
- **Larger Chats experience:** Task 5 adds the dedicated resizable window, searchable history, previous-chat selection, and New Chat/Rename/Delete actions.
- **Native feature behavior:** Task 4 adds opt-in installation, settings, localization, backup boundaries, and teardown; Task 7 verifies real providers and lifecycle behavior.

## Implementation handoff

Execute the tasks in order. Use a fresh reviewer for each task's diff and do not advance while its focused tests fail. The preferred execution mode is subagent-driven TDD with review between tasks; inline execution in one session is also suitable when the same TDD and review gates are retained.
