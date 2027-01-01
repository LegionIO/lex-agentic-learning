# lex-agentic-learning

Domain consolidation gem for learning, adaptation, and knowledge acquisition. Bundles 15 sub-modules into one loadable unit under `Legion::Extensions::Agentic::Learning`.

## Overview

**Gem**: `lex-agentic-learning`
**Version**: 0.1.27
**Namespace**: `Legion::Extensions::Agentic::Learning`

## Sub-Modules

| Sub-Module | Purpose |
|---|---|
| `Learning::Curiosity` | Intrinsic curiosity — knowledge gap detection, wonder queue, salience decay |
| `Learning::EpistemicCuriosity` | Information-gap theory — specific vs. diversive curiosity |
| `Learning::Hebbian` | Cell assembly formation — neurons that fire together wire together |
| `Learning::Habit` | Habit formation — action sequence pattern recognition, maturity stages |
| `Learning::LearningRate` | Dynamic learning rate adaptation based on accuracy and stability |
| `Learning::MetaLearning` | Learning-to-learn — strategy selection per domain |
| `Learning::PreferenceLearning` | Learns stable preferences from choices over time |
| `Learning::Procedural` | Skill acquisition through practice — automatization |
| `Learning::Anchoring` | Anchoring bias in estimation |
| `Learning::Plasticity` | Neural-style plasticity — synaptic weight adjustment |
| `Learning::Scaffolding` | Temporary learning assists that fade as competence grows |
| `Learning::Fermentation` | Time-based transformation of knowledge |
| `Learning::Chrysalis` | Metamorphic state change — transformation through withdrawal |
| `Learning::Catalyst` | Accelerating cognitive transformation |
| `Learning::OutcomeListener` | Outcome-gated learning — listens for task completions and updates meta-learning, learning rate, and scaffolding models |

## Actors

The submodules supply six actor classes. LegionIO discovers the bundled actors
at boot. This package leaves generated remote subscriptions and MCP tools disabled.

Under `extensions.agentic.learning`, each of `curiosity`, `epistemic_curiosity`,
`habit`, `hebbian` and `preference_learning` has its own `decay_interval`.
The host reads a positive finite number of seconds when the timer starts.

- `Learning::Curiosity::Actor::Decay` — every 300s, decays wonder salience
- `Learning::EpistemicCuriosity::Actor::Decay` — every 300s, decays knowledge gaps
- `Learning::Habit::Actor::Decay` — every 300s, prunes stale habits
- `Legion::Extensions::Agentic::Learning::Hebbian::Actor::Decay` calls `update_hebbian` every 60 seconds.
- `Legion::Extensions::Agentic::Learning::PreferenceLearning::Actor::Decay` decays scores every 300 seconds by default.
- `Learning::OutcomeListener::Actor::OutcomeListener` selects the local task outcome runner. The host's task observer submits tracked completions and failures to Learning.

## Installation

```ruby
gem 'lex-agentic-learning'
```

LegionIO registers forecast and turn interpretation as local runners. For standalone use, require
the client or helper shown in each example. Its settings file registers
`Legion::Extensions::Agentic::Learning.default_settings` with the native loader
under `extensions.agentic.learning`. Partial overrides, explicit zeroes and
disabled features survive registration and settings reloads.

## Local turn interpretation

After accepting a human turn, a host can submit interpretation and review to
`Legion::Extensions::Agentic::Learning::TurnJobs`. The host supplies the worker
principal and a private Proc with no required arguments. The Proc owns permission checks,
model calls and the final update to the original turn. It must recheck current
ownership and evidence before applying a delayed result.

An operation that declares the optional keyword `current:` receives a local
zero-argument predicate. Check `current.call` before starting another model
step and again inside the transaction before writing a delayed result.
It becomes false when the job ends, the queue resets, the runner registration
changes or admission is disabled. This check complements the operation's
owner and evidence checks. It cannot roll back a completed write. A callback
with no named `current:` keyword still gets no arguments. The predicate is
never part of the Ingress payload or result.

```ruby
require 'legion/extensions/agentic/learning/turn_jobs'

jobs = Legion::Extensions::Agentic::Learning::TurnJobs
receipt = jobs.submit(principal: worker, operation: interpret_turn, cleanup: release_unstarted,
                      conversation_id: conversation_id, exchange_id: exchange_id)
```

`hosted?` reports whether Learning has a host registration. `available?` checks
whether the local runner and dispatcher are ready and admission is enabled.
Submission can still return `full` or `rejected`. A standalone client gets
`unavailable` and never runs the callback inline.

Dispatch queues work on the same node. Ingress checks the supplied worker's
permission to execute `runners/agentic/learning/runners/turns/interpret`.
The job carries only a random operation ID. Runner requests task tracking and
reports the outcome with subtask checks disabled. When the host tracks
the task, its outcome observer can record technical execution evidence. That
evidence does not count as a human observation or a preference.

The caller receives `queued` on admission. A completed callback returns
`{ success: true, status: :learned }` when it retained new partner evidence
or `{ success: true, status: :interpreted }` when it processed the turn
without retaining new evidence. Both complete the task. The runner returns
only `success` and `status`. Failures require `success: false` and a status of
`stale`, `deferred`, `unavailable`, `failed` or `cancelled`.

In a matching host task, stale work, queue expiry during admission and
interpretations explicitly deferred as ineligible return `task.skipped`.
Cancellation returns `task.cancelled`. Neither teaches a technical failure.
Other deferred results can signal a storage problem and remain visible as
failed attempts.
Standalone calls keep their original symbolic statuses.
The wire statuses require a host that canonicalizes runner outcomes
(`Legion::Runner::Outcome`). Older hosts receive the standalone symbolic
disposition instead of a status they could misclassify as completed.

Under `extensions.agentic.learning.turn_jobs`, `max_pending` defaults to 16
queued and running turns together. Zero disables admission. `queue_timeout`
defaults to 30 seconds. Learning discards expired work on the next submission
or delivery. The optional cleanup callback runs once if an operation never
starts. The operation owns cleanup once it starts. Call `jobs.reset!` when
retiring a host to cancel waiting work and invalidate its receipts. Callbacks
stay in memory and do not survive process restart.

### Learning logs

The optional `conversation_id:` and `exchange_id:` keywords keep queue and worker
logs correlated across threads. They enter native log fields only. The callback,
IDs and human text stay out of task arguments. Native logging preserves the host's
request context. Debug messages show admission depth, capacity, evidence counts
and abstention decisions. Read-only reports include aggregate counts and rates.
Info messages report job start, queue delay and successful
completion, including elapsed milliseconds. Warnings identify refusals,
expired turns, denied handoffs and failed results. Forecasts, strategy choices,
curiosity updates, fermentation, plasticity and task outcomes report decisions without
copying the callback, operation ID, question or evidence into the message.

Immediately before a curiosity chat, Learning emits `action=gaia_llm_call`
through `log.unknown`. Color-enabled output shows the marker in purple.
It includes the prompt byte count, wonder ID and attempt number. Skipping a
question or finding no chat service emits no marker.

## Curiosity agendas

`Curiosity::Client#form_agenda` reads `extensions.agentic.learning.curiosity.agenda_limit`
on every call. Set it to a nonnegative integer to choose how many active questions
to return in the usual domain-balanced order. The default is five. Zero returns an
empty agenda. Changing the limit leaves the queue and resolved questions intact.

`detect_gaps[:top_wonders]` retains each selected question's original `wonder_id`,
`question` and `score`, plus its stored symbol `domain` and a copied `source_trace_ids`
array in the original order. An unsupported question has an empty reference array.
These local references do not resolve trace content or persist the in-memory queue.

The following settings live under `extensions.agentic.learning.curiosity`.

| Key | Default | Effect |
| --- | --- | --- |
| `max_wonders` | 20 | Positive active queue capacity. Reducing it limits the agenda immediately and removes the lowest-scored excess on the next insertion. Resolved questions remain available. |
| `report_limit` | 5 | Maximum questions in a default `top_wonders` report. Pass `limit:` to override it. |
| `detection_limit` | 3 | Maximum questions reported by `detect_gaps`. Zero suppresses that list while preserving gap detection. |
| `domain_balance_factor` | 0.7 | Ranking penalty for frequent domains, from zero to one. Zero ranks by score alone. |
| `intensity_weights` | `{ fullness: 0.3, salience: 0.4, explorable: 0.3 }` | Nonnegative weights summing to one. |
| `default_actual_gain` | 0.5 | Gain used when a manual resolution omits `actual_gain:`. |
| `reward_multiplier` | 1.5 | Nonnegative factor applied to a manual resolution's gain. |

`self_inquire` examines up to `curiosity.inquiry_limit` eligible questions
per call (one by default). An explicit `max_wonders:` overrides that count.
The optional native LLM helper submits each question as the GAIA service
without tools, debate or provider pins. An offline host leaves attempts
untouched. A partial turn, tool request, empty answer or wrong role leaves
the question open. Provider exceptions reach the caller.
The optional helper must accept the keyword chat contract (legion-llm 0.16.61
or newer); older helpers are reported as unavailable before any attempt is
spent.

An accepted answer closes the local inquiry with `resolution_source: :llm`
and no measured gain. The full answer stays with the question. The result
shows the first `curiosity.insight_preview_chars` characters (121 by default).
With `write_to_apollo` enabled, the host may also record the answer as a
private local inference attributed to Learning and its question ID. The
result reports `apollo` as `stored`, `deduplicated`, `disabled`, `unavailable`
or `failed`. A rejected write reports failure while retaining the local answer.

Curiosity salience decays by hours. Twelve default 300-second timer callbacks
apply one hour of decay. A standalone `decay_wonders` still defaults to one
hour and accepts `hours_elapsed:` for explicit durations.

## Choosing a strategy from human decisions

The caller owns the evidence. Supply a chronological list of observed human
decisions for one relationship and context. Use one immutable ID per independent
judgment. A correction carries a new ID and identifies the earlier decision in
`supersedes`. When passing `agent_id:` and `identity:`, include both on every row.
Omit both fields on the call and rows only for already partitioned evidence.

```ruby
require 'legion/extensions/agentic/learning/preference_learning/helpers/strategy_choice'

choice = Legion::Extensions::Agentic::Learning::PreferenceLearning::Helpers::StrategyChoice.choose(
  task: :release_review,
  options: %i[rollback compatibility],
  evidence: [
    { id: 'review-1', task: :release_review, winner: :rollback, loser: :compatibility },
    { id: 'review-2', task: :release_review, action: :rollback, outcome: :accepted }
  ]
)
choice[:choice] # => 'rollback'
```

Use `accepted` or `rejected` for feedback about one delivered action. A rejection
resets the count of endorsements for that action. Use `winner` and `loser` for
an actual choice between two available actions. An optional `source` must be
`human` or `explicit`. The caller verifies attribution and authority.
Successful tasks, silence, retries and channel activity provide no preference
evidence.

The helper holds no state between calls. By default it ranks the last 32 valid
decisions. Each independent decision moves earlier scores 25% toward neutral
before updating its targets. The leading action needs at least two wins and a
score at least 0.08 above both neutral and the next action. Confidence divides
that margin by the distance from neutral to the ceiling, giving twice the
margin at the defaults. On abstention, `choice` is nil and `reason` explains
why. Each ranked action includes its score, wins, losses and evidence IDs.
The decision has no external effects.

### Preference settings

Set any subset of these defaults under `extensions.agentic.learning.preference_learning`.

```json
{
  "max_options": 200,
  "report_limit": 5,
  "comparison_limit": 10,
  "stability_threshold": 0.1,
  "decay_interval": 300,
  "decay_rate": 0.01,
  "decision_decay": 0.25,
  "strategy_window": 32,
  "min_wins": 2,
  "min_margin": 0.08,
  "default_preference": 0.5,
  "preference_floor": 0.0,
  "preference_ceiling": 1.0,
  "win_boost": 0.08,
  "loss_penalty": 0.06,
  "label_thresholds": {
    "disliked": 0.2,
    "neutral": 0.4,
    "preferred": 0.6,
    "strongly_preferred": 0.8
  }
}
```

`max_options` caps both the number of registered options per engine and
the distinct actions offered to a replay. Setting it to zero blocks new
registrations and makes replay abstain. Lowering it preserves existing options.
`report_limit` controls top and bottom lists. `comparison_limit` controls
the most compared list. An explicit `limit:` overrides the report default.
All three counts accept nonnegative integers.

The decay actor reads `decay_interval` in positive seconds when the host
schedules it. `decay_rate` applies during each update. An explicit `decay_all(rate:)`
overrides it for one call. `decision_decay` applies once per independent decision
during replay. A replay uses one settings snapshot. New options start at
`default_preference` and decay toward it. Feedback stays within the configured
bounds.

Reports classify scores as stable when their standard deviation falls below
`stability_threshold`. Preference labels use the inclusive lower bounds in
`label_thresholds`. The bounds must increase in the order shown and leave
the normalized midpoint of 0.5 neutral. Lower scores fall into the
`strongly_disliked` category.

`strategy_window` is an integer from 2 to 32. `min_wins` is an integer from 2
through that window size. Only wins after the latest direct rejection count.
`min_margin` must be a positive finite number no greater than 1. The remaining
settings accept finite fractions from zero to one, with the floor strictly below
the default and the ceiling strictly above it. Invalid settings raise
`ArgumentError` before a score changes. Long-lived clients read the current
extension settings for each operation. A strategy replay uses one copy of
the scoring values for all decisions in that call.

## Predicting a follow-up

LegionIO registers `Legion::Extensions::Agentic::Learning::Runners::Forecast`
with one local operation, `forecast_follow_up`. The standalone Habit client
includes the same runner. No extra subscription, HTTP route or MCP tool is needed.
The caller supplies chronological episodes for one authenticated person, agent,
relationship and project. The default input budget is 256 entries. Each entry captures the first
actual follow-up in an independent conversation. Supply the earlier prediction
in `predicted`, or nil if GAIA abstained.

```ruby
require 'legion/extensions/agentic/learning/habit/client'

episodes = [
  { id: 'e1', task: 'release_review', conversation: 'c1', follow_up: 'sources', predicted: nil },
  { id: 'e2', task: 'release_review', conversation: 'c2', follow_up: 'sources', predicted: nil },
  { id: 'e3', task: 'release_review', conversation: 'c3', follow_up: 'sources', predicted: nil }
]
prediction = Legion::Extensions::Agentic::Learning::Habit::Client.new.forecast_follow_up(
  task: 'release_review', episodes: episodes
)
prediction[:focus] # => 'sources'
```

Supply only opaque event IDs, conversation digests and task and focus labels
from the closed partner vocabulary. Only the optional `source: 'human'` field
is accepted beyond the keys shown. The caller authenticates and scopes the
events before projection. Replayed IDs, generated content, missing outcomes and
unknown labels add no evidence.

Successful evaluation returns `success: true` for both predictions and
abstentions. Invalid tasks or malformed histories return `success: false`.
By default the forecast requires three matching observations in the last four eligible
conversations, including both of the latest two. A change immediately pauses
prediction. Three new consistent conversations can reverse the forecast.
`support` counts matches to the latest label among those `opportunities`.
`correct` and `evaluated` count the retained independent episodes for that task
with a recorded forecast and an observed follow-up. Abstentions earn no credit.

Set `extensions.agentic.learning.forecast.max_episodes` to choose how many
independent episodes per task to keep. The default is 256. A setting of 300
accepts up to 300 raw rows and rejects 301 before scanning them. A setting of
3 still accepts up to 256 raw rows because `forecast.input_limit` defaults to
256. Learning filters unrelated rows, repeated
event IDs and repeated conversations before taking the latest three.
`forecast.min_support` defaults to 3 and must be an integer from 2 through
`max_episodes`. The decision considers the most recent `min_support + max_misses`
observations within the retained history. `forecast.max_misses` defaults to
1 and accepts integers from zero to one below `min_support`, preserving a
majority. Set it to zero for unanimous support. `forecast.min_consecutive`
defaults to 2 and requires that many consecutive matching conversations at
the end of the window. It accepts integers from 2 through `min_support`.

GAIA storage and Inference accept at most four evidence IDs per receipt.
Forecasts cite the four most recent supporting IDs when support exceeds four.

## Technical task evidence

The outcome listener accepts `task.completed`, `task.failed` and `task.exception`
with a runner and function. By default it checks the last 1,000 identified deliveries by
agent and message ID in the current process. Separate executions can share a
task ID. The listener reports technical execution evidence only. Eligible
lessons use local Apollo with private access, without task bodies or process
identity. The listener skips lesson publication for missing agents, private
GAIA events and unreadable publication settings. The extension settings under
`extensions.agentic.learning` default to `write_to_apollo: true` and `min_lesson_severity: 0.3`.
A local writer and its GAIA visibility policy must both be available.

Set these fields under `extensions.agentic.learning.outcome_listener`. Each delivery
uses one validated snapshot. Invalid values raise `ArgumentError` before the
listener changes model scores or delivery history.

| Setting | Default | Effect |
| --- | --- | --- |
| `enabled` | true | Set to false to skip deliveries before updating models, delivery history or Apollo. |
| `history_limit` | 1000 | Retain 1 to 1,000 recent agent and message ID pairs. A lower limit takes effect on the next delivery. |
| `history_scan_limit` | 4096 | Maximum recent scoped rows inspected by a filtered read. Use an integer at least as large as `history_limit`. |
| `observer_source` | `system:task_observer` | Match the observer that issued the local task receipts. |
| `default_difficulty` | 0.5 | Scaffold difficulty for tasks missing `complexity`. An explicit zero takes precedence. |
| `success_confidence` | 0.7 | Lesson confidence for completed tasks. |
| `failure_confidence` | 0.5 | Lesson confidence for failed tasks and task exceptions. |

Difficulty and confidence must be finite fractions from zero to one. The top-level
`min_lesson_severity` threshold still applies to both lesson types.

The listener passes the original I/O exception to `handle_exception` at
`:warn` with the operation name. It adds no task payload to the exception
metadata or returned result. A failed model update sets `success: false`
and reports an error code for that model. A policy or Apollo write failure
preserves the technical outcome when the models have already been updated.
If the listener cannot read its model settings, it returns
`reason: :settings_unavailable` without processing the delivery. Programming
errors propagate.

### Read technical outcomes after a restart

The host observer submits a receipt for a tracked task with a runner, function,
terminal status, source and SHA-256 message ID. Learning keeps that ID on the
local Apollo lesson. Apollo timestamps the first write and deduplicates matching
content across restarts. Producers must preserve the ID on retries. An ordinary
standalone lesson, an untracked timer or a generated narrative supplies no receipt.

```ruby
require 'legion/extensions/agentic/learning/outcome_listener/client'

client = Legion::Extensions::Agentic::Learning::OutcomeListener::Client.new
history = client.technical_outcomes
history[:outcomes].each do |row|
  puts row.values_at(:runner_class, :function, :success, :at).inspect
end
```

This client-only read requires Apollo 0.5.21 or later with a started local store.
It uses Apollo's public scoped query and the configured observer,
never another installation or the shared database. It selects up to
`outcome_listener.history_limit` recent rows, removes replayed IDs and returns
the rows in insertion order. Each includes `id`, `runner_class`, `function`,
boolean `success` and `at` in UTC epoch seconds. `invocation_count` counts the
retained receipts. An empty successful read means no evidence. A disabled policy,
missing store, failed read or inconsistent history returns `success: false` and
a reason. Incomplete collections, mismatched counts and changed row order report
`incomplete_history`; they never become a healthy empty result. Mind Growth can
use this history for a technical check. It supplies no human preference, consent
or grade of usefulness.

The host observer supplies `outcome_code` when available and the actual
`task_reference: { task_id:, attempt_id:, scope_sha256: }`. The code is a bounded
identifier declared by the executing function; the scope is an opaque
database/tenant namespace, not a credential or an approval. Learning preserves
these fields in the tracked lesson and reader result. New durable observer writes
require the actual task reference and Apollo 0.5.21's conditional receipt. Missing
identity leaves `lesson_status: :unavailable`, while ordinary standalone model
updates and non-durable lessons retain their existing behavior. A pending retry
uses the first delivery's frozen values, not substituted caller metadata.
Malformed diagnostic envelopes cannot become tracked evidence. Older receipts
remain readable without manufactured references.

The runner also accepts the native `event_id` alias for `message_id`; supplying
both requires exact equality. Invalid observation metadata, disabled Learning and
self-observation are refused before model changes. After restart, a matching
accepted or pending Apollo receipt suppresses another model update. An accepted
receipt needs no second write; a pending receipt can retry only its original
bounded observation and frozen predecessor. A conflicting receipt remains
unacknowledged.

`outcome_listener.local_events_enabled` defaults to false. The dormant native
Once actor is ready to receive `task.completed` and `task.failed` after the host
transfers observation ownership. Its local Dispatch calls preserve the observed
runner and function, create no new task and check no subtasks. Cancellation retires
only its own event handles. Keep this flag false while Core owns observation.

To keep a monitor's own receipts from displacing the work it measures,
pass exact runner and function pairs to the local client.

```ruby
history = client.technical_outcomes(
  exclude_operations: [['Legion::Extensions::Garden::Runners::Monitor', 'review']]
)
```

The filtered read considers the newest `history_scan_limit` eligible rows
from the configured observer. It excludes the requested operations before
applying `history_limit`. A leading `::` on a runner name is optional.
Older rows outside that scan stay outside the result, even if every recent
receipt was excluded. The default read and stored receipts are unchanged.

For eligible lessons, `process_outcome` reports `lesson_status` as `stored`,
`deduplicated`, `superseded`, `unavailable` or `unacknowledged`. The existing model-update
result and standalone positional call remain unchanged.

When the local writer cannot acknowledge a tracked receipt, redelivery of the
same receipt can retry just its write while it remains in the bounded listener
history. The response still reports `skipped: true` for the duplicate model
update and includes `lesson_status` for the retried publication. A newer
opposite result for the same operation and task scope prevents a stale retry.
Apollo checks the original predecessor atomically; a conflicting or unacknowledged
write keeps that predecessor and cannot silently rebase onto newer history.
Learning holds no model or target lock across an Apollo call and starts no
background retry worker. Its in-memory models remain process-local; a durable
lesson receipt does not restore their previous state after restart.

An unacknowledged lesson's existing warning message includes the bounded
publication stage and upstream typed reason when supplied. These values are
rendered in the message because native Logging accepts but discards unrelated
keyword context. The ordinary runner and function fields remain present.
Diagnostics contain no lesson content or source references and are not retained
in listener history. A later retry of a failed preparation reports the preparation
stage without repeating its query or inventing the unavailable reason.

## Private initiative feedback

Require `legion/extensions/agentic/learning/outcome_listener/helpers/initiative_attempts`
and call `Legion::Extensions::Agentic::Learning::OutcomeListener::Helpers::InitiativeAttempts.replay(scope:, history:, agent_id:, identity:, generation:)`.
The caller authenticates the events and supplies records in chronological
order. The default input budget is 128. The scope is the SHA-256 hex digest of the Legion JSON
array of agent ID, pseudonymous identity digest and generation digest.
An attempt identifies the need, domain, topic and approach. A verified check
grades that attempt. An explicit human benefit report is eligible only after a
passing check for the same attempt. A failed re-check removes any prior vote.
Corrections use fresh IDs. Duplicate IDs, quoted or replayed events and unrelated scopes
provide no credit. Replay returns only the labels, identifiers, receipt order
and boolean grades needed by the initiative selector. No lessons are published.

`extensions.agentic.learning.initiative_attempts.report_limit` sets how many
human reports to retain per domain, topic and approach. Set a positive integer.
The default is 128. Raising it to 300 admits up to 300 raw events. Lowering it
preserves room for 128 raw events. The selector still sees earlier attempts and
verified checks. A newer report on a different topic cannot erase a direct
rejection. When an earlier attempt gets a late correction, the newest attempt’s
answer also remains visible so it cannot be mistaken for a pending question.
Changing this setting does not invalidate older receipt IDs.

The raw batch limit is the larger of `initiative_attempts.input_limit` (128
by default) and `initiative_attempts.report_limit`. Forecasting uses the
larger of `forecast.input_limit` and `forecast.max_episodes`. Each
`input_limit` must be a positive integer. Both checks run before filtering.

## Development

```bash
bundle install
mkdir -p tmp
bundle exec rspec --format json --out tmp/rspec_results.json --format progress --out tmp/rspec_progress.txt
bundle exec rubocop -A
```

## License

MIT
