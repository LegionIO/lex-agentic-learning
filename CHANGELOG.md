# Changelog

## [0.1.30] - 2027-01-01

### Changed
- Enable Learning's native canonical outcome observer by default while preserving an explicit `outcome_listener.local_events_enabled: false` override.

## [0.1.29] - 2027-01-01

### Fixed
- Log redacted Local-writer capability booleans when an optional Apollo lesson write is unavailable, distinguishing a missing Local constant from a reference-only Local namespace without exposing outcome content.

## [0.1.28] - 2027-01-01

### Fixed
- Validate canonical event identity and bounded technical observations before changing shared learning models.
- Reconcile Apollo's accepted and pending receipts before model updates after restart, retaining the original publication predecessor.
- Distinguish unavailable, invalid and incomplete technical history, including mismatched counts and row order.
- Load the remaining Catalyst, Fermentation and Plasticity entrypoints through gem-rooted require paths.
- Fully qualify inherited sibling Ruby references while preserving their existing classes, constants and caller signatures.

### Added
- Prepare native committed-event observation through a cancellable Once actor and bounded local Dispatch. The new `outcome_listener.local_events_enabled` setting defaults to false until the host transfers observation ownership.

## [0.1.27] - 2026-12-31

### Fixed
- Render the bounded publication stage and actual typed owner reason in the existing warning message so native text and JSON logs preserve them. Publication outcomes, storage and retries remain unchanged.

## [0.1.26] - 2026-12-31

### Fixed
- Preserve bounded upstream publication stage/reason and failed receipt checks in the existing unacknowledged-lesson warning, without changing outcomes, acknowledgment, storage or retry behavior.

## [0.1.25] - 2026-12-31

### Fixed
- Read technical outcome history through Apollo's public scoped query instead of reaching into its database.
- Use Apollo 0.5.21 conditional publication receipts for tracked lessons without holding Learning locks across storage calls. Preserve the first predecessor on retry and isolate supersession by task scope.
- Keep standalone model updates and ordinary lesson writes compatible. A durable observer write requires its actual task reference; older valid history remains readable.

### Dependencies
- Require released `legion-data >= 1.11.12` for named local model support, and exercise the optional Apollo `>= 0.5.21` contract in the full development suite.

## [0.1.24] - 2026-12-30

### Fixed
- Preserve each selected wonder's stored domain and copied source trace references in `detect_gaps`, retaining its original identity, question and score.

## [0.1.23] - 2026-12-28

### Added
- Preserve bounded outcome codes and opaque task execution references in tracked local lessons and return them after restart.
- Freeze the first delivery's diagnostic projection across publication retries; reject malformed metadata as tracked evidence without exposing arbitrary task data.

### Fixed
- Build SQLite from source on Ruby 4.1 previews to avoid the precompiled extension's `ruby_abi_version` load failure in CI.

## [0.1.22] - 2026-12-26

### Fixed
- Require the keyword-compatible optional chat helper before spending a self-inquiry attempt.
- Keep older-host turn dispositions standalone, preserve tracked receipt retries and identity across settings changes, serialize tracked publication ordering, and drain all retired cleanup callbacks.
- Make wonder resolution keyword-only and validate observer delivery settings before mutation.

### Changed
- Describe both turn status shapes and use bracket reads for registered listener settings.

## [0.1.21] - 2026-12-24

### Changed
- Read turn admission limits directly from the current Learning settings at submission, delivery and cancellation checks. Keep the original queue limits and deadline behavior.
- Configure Curiosity capacity, report sizes, domain balancing, intensity weights and measured rewards in Learning settings. Existing defaults and positional calls remain available. Model answers still carry no measured gain.

## [0.1.20] - 2026-12-24

### Fixed
- Give an opted-in turn operation a live check for cancellation, replacement or disabled admission before another model step or a delayed write. Existing callbacks keep their zero-argument call and Ingress still receives only the operation ID.

## [0.1.19] - 2026-12-24

### Fixed
- Use the native chat helper for self-inquiry and accept only completed assistant text. Attribute hypotheses to the model, report private local Apollo writes separately, and propagate provider errors. Apply the hourly salience rate according to each timer’s scheduled duration.

## [0.1.18] - 2026-12-24

### Fixed
- Read the Curiosity, Epistemic Curiosity, Habit and Hebbian decay intervals from Legion Settings. The first three keep their 300-second defaults and Hebbian still runs every 60 seconds.

## [0.1.17] - 2026-12-23

### Added
- Keep the task observer’s receipt ID with technical lessons in local Apollo. The same delivery can be replayed after restart without replacing the original timestamp.
- Read a bounded local history through `Legion::Extensions::Agentic::Learning::OutcomeListener::Client#technical_outcomes`. Only tracked task observations contribute. Mind Growth can use these records to check whether repeated failures have recovered.

### Fixed
- Let local technical reviews exclude specific runner and function pairs before the receipt limit. A separate `history_scan_limit` bounds the filtered lookup. Ordinary reads retain all operation types.
- Report tracked stale work, expiry before execution and screened interpretations as `task.skipped`. Use `task.cancelled` on cancellation. Keep genuine failures visible and preserve standalone receipts.
- Retry an unacknowledged local lesson on redelivery of the same tracked receipt. Keep one model update and ignore older failures after recovery.
- Distinguish a prepared lesson from an acknowledged write. A missing provider, rejected write or unreadable history no longer looks like evidence of success.

## [0.1.16] - 2026-12-22

### Dependencies
- Require `legion-logging` 1.5.6 or later so turn jobs can pass context fields to the native logger.

### Added
- Emit a native `log.unknown` marker immediately before each curiosity chat, with the input byte count, wonder ID and attempt number. Skipped calls stay silent.
- Return `:interpreted` for successfully processed turns that retained no new partner evidence. Reserve `:learned` for turns that retained new evidence.
- Run deferred turn interpretation through Learning's local `Turns.interpret` runner. The host supplies a worker principal and a private callback. Dispatch sends only a random operation ID through Ingress.
- Limit queued and running turns with `turn_jobs.max_pending` and expire waiting work with `turn_jobs.queue_timeout`. Cancel waiting callbacks on reset and release unused reservations on rejection.
- Report queue delay, run time, admission failures and learning decisions through native logging. Preserve host context and keep callback content out of lifecycle messages.
- Request task tracking without chaining subtasks. Keep technical outcomes distinct from human learning.
- Carry optional conversation and exchange identifiers across workers in native logging fields. Report fermentation and plasticity changes without copying user labels or content.
- Log aggregate counts and rates for chrysalis, curiosity, habit and learning rate reports. Distinguish an empty inquiry from a repeated resolution.
- Read `extensions.agentic.learning.curiosity.agenda_limit` when forming an agenda. The default remains five. A limit of zero returns an empty agenda and preserves every queued question.

### Fixed
- Reuse existing counts when logging curiosity updates. Agenda diagnostics report the number selected without scanning the stored questions, even when the limit is zero.
- Report an unsupported substrate type as a failed creation instead of returning an empty success.
- Load logging and Learning settings when requiring the standalone Curiosity client.

## [0.1.15] - 2026-12-19

### Dependencies
- Require `legion-logging` 1.5.0 or later for native exception reporting in standalone and hosted use.
- Require `legion-settings` 1.4.5 or later for nested defaults registration.

### Added
- `Legion::Extensions::Agentic::Learning::Runners::Forecast#forecast_follow_up` predicts a recurring human request from independent conversations. The local runner tracks correct and incorrect predictions without registering a public route or tool.
- `Legion::Extensions::Agentic::Learning::OutcomeListener::Helpers::InitiativeAttempts.replay` connects an attempt to verification and subsequent human feedback. Each call uses only the supplied scope and history.
- `Legion::Extensions::Agentic::Learning::PreferenceLearning::Helpers::StrategyChoice.choose` ranks available actions from independent human decisions and returns the supporting receipt IDs. Sparse or ambiguous evidence makes the learner abstain.
- `Legion::Extensions::Agentic::Learning::PreferenceLearning::Helpers::PreferenceEngine#record_feedback` scores a single accepted or rejected action.

### Changed
- Apply `preference_learning.max_options` to both live registration and distinct replay choices. Read report limits, stability and label thresholds, and the decay interval from the same extension settings. Lower capacity leaves existing options intact.
- Support `forecast.max_misses` and `forecast.min_consecutive` to adjust disagreement tolerance and recent corroboration. Keep the four-ID receipt format required by GAIA and Inference.
- Configure independent forecast history, minimum support and initiative report retention under `extensions.agentic.learning`. Larger windows admit larger batches. Smaller windows preserve the default input budgets so duplicate filtering and receipt matching happen before selection. A forecast still cites at most four IDs.
- Configure the delivery history, scaffold difficulty and lesson confidence under `outcome_listener`. Each delivery validates its settings before updating models.
- Configure strategy replay with `strategy_window`, `min_wins` and `min_margin` under `extensions.agentic.learning.preference_learning`. The stateless helper defaults to 32 decisions, two wins and a 0.08 margin.
- Read decay rates, neutral score, score bounds and feedback weights from `extensions.agentic.learning.preference_learning`. Existing defaults and explicit per-call decay rates are preserved.
- Share the outcome lock, models and deduplication history through `OutcomeListener::Helpers::ListenerState` across runner and client calls.
- Register defaults once under `extensions.agentic.learning` for both hosted and standalone clients. Use the active settings for each operation, including request overlays. The `forecast.input_limit` and `initiative_attempts.input_limit` settings control raw batch sizes independently of shorter retention windows.
- Read publication settings from the extension and check the original event against the local Apollo visibility policy before writing.
- The listener accepts task fields as keywords. Replayed attempts retain symbol keys across serialization.
- Discover Apollo's local writer independently of the full client. A reference-only installation keeps the technical result without publishing a lesson.

### Fixed
- Validate the active preference values before updating scores and counters. One replay uses a consistent set of scoring values even if the host changes settings mid-call.
- Honor `outcome_listener.enabled` for direct and subscription deliveries. Unreadable model settings leave the delivery unprocessed.
- Use the native logger for Chrysalis and surface programming errors raised by the engine.
- Pass original model, publication policy and Apollo I/O exceptions to `handle_exception` so warnings retain their real class and backtrace. Keep task payloads out of added metadata and results.
- Retain the 0.1.13 terminal task checks, shared listener state and bounded delivery deduplication when running from a local checkout. Mark lessons as technical evidence. Send eligible lessons only to private local Apollo storage and skip publication when the policy cannot be read.

## [0.1.13] - 2026-10-29
### Fixed
- Accept framework keyword/module outcome dispatch and reject unknown statuses or missing task attribution without updating learning models.
- Deduplicate explicit transport message identities across concurrent listener clients using bounded process-local history and a stable, eagerly initialized lock shared with state resets; repeated task IDs remain distinct executions.
- Report model update failures and identify task lessons as technical execution evidence, not demonstrated human acceptance.
- Fail closed when Apollo publication settings cannot be read. Event subscription activation and durable deduplication are unchanged.

## [0.1.12] - 2026-05-15
### Fixed
- Curiosity `store_insight_in_apollo` now calls `Legion::Apollo.ingest` directly (replacing `Legion::Extensions::Apollo.store` which was a non-existent method and silently failed on every call); adds `access_scope: 'private'` and `identity_principal_id: nil`.
- OutcomeListener `write_apollo_lesson` now calls `Legion::Apollo.ingest` directly (replacing `ingest_knowledge(content: ...)` which was a dormant `ArgumentError` in Ruby 3.x due to missing positional arg); adds `access_scope: 'private'` and `identity_principal_id: nil`.

## [0.1.11] - 2026-05-07
### Fixed
- Curiosity self-inquiry now uses native `Legion::LLM.chat` response hashes directly and avoids obsolete legacy LLM fallback calls after native chat succeeds.

## [0.1.10] - 2026-04-28
### Fixed
- Curiosity self-inquiry now prefers the current `Legion::LLM.ask` router before legacy helper fallbacks, preventing old `lex(:llm, :complete)` failures from hiding native LLM availability.

## [0.1.9] - 2026-04-28
### Fixed
- Curiosity self-inquiry now uses the current `Legion::LLM.ask` API before falling back to legacy `Legion::LLM.complete`, preserving compatibility with the LLM routing uplift.

## [0.1.8] - 2026-04-22
### Added
- 3 new decay actors: Curiosity::Decay (300s), EpistemicCuriosity::Decay (300s), Habit::Decay (300s)
- OutcomeListener documented in CLAUDE.md
### Fixed
- CognitiveChrysalis `include Helpers::Lex` rescue now logs error instead of swallowing silently

## [0.1.7] - 2026-04-15
### Changed
- Set `mcp_tools?`, `mcp_tools_deferred?`, and `transport_required?` to `false` — internal cognitive pipeline extension

## [Unreleased]

### Fixed
- fix form_agenda return key from agenda_items to agenda to match GAIA phase wiring expectations

## [0.1.5] - 2026-03-31

### Added
- OutcomeListener sub-module: subscription actor wiring task completion events to cognitive model updates (#4)
- DomainExtractor helper: extracts learning domain from runner class names
- LessonBuilder helper: generates structured situation-lesson pairs for Apollo persistence
- MetaLearning, LearningRate, and Scaffolding models updated on each task outcome
- Per-agent scoped lessons written to Apollo knowledge store
- Settings toggles: outcome_listener, write_to_apollo, min_lesson_severity

## [0.1.4] - 2026-03-30

### Changed
- update to rubocop-legion 0.1.7, resolve all offenses

## [0.1.3] - 2026-03-26

### Changed
- fix remote_invocable? to use class method for local dispatch

## [0.1.2] - 2026-03-22

### Changed
- Add legion-* sub-gems as runtime dependencies (logging, settings, json, cache, crypt, data, transport)
- Replace direct Legion::Logging calls with injected log helper in all runner modules
- Update spec_helper with real sub-gem helper stubs

## [0.1.1] - 2026-03-18

### Changed
- Enforce SUBSTRATE_TYPES validation in FermentationEngine#create_substrate (returns nil for invalid type)
- Enforce CATALYST_TYPES validation in FermentationEngine#catalyze (returns nil for invalid catalyst)

## [0.1.0] - 2026-03-18

### Added
- Initial release as domain consolidation gem
- Consolidated source extensions into unified domain gem under `Legion::Extensions::Agentic::<Domain>`
- All sub-modules loaded from single entry point
- Full spec suite with zero failures
- RuboCop compliance across all files
