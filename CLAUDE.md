# lex-agentic-learning

The 15 modules under `Legion::Extensions::Agentic::Learning` cover learning, adaptation and knowledge acquisition. Version 0.1.28 registers [defaults](lib/legion/extensions/agentic/learning/settings.rb) under `extensions.agentic.learning`. See the [README](README.md) for the full module list, examples and verification commands.

## Key Sub-Modules

| Module | Purpose | Entry points |
| --- | --- | --- |
| Curiosity | Identify knowledge gaps and maintain the wonder queue | `detect_gaps`, `generate_wonder`, `decay_wonders` |
| Hebbian | Learn connection weights from co-activation | `co_activate_units`, `query_weight`, `update_hebbian` |
| Habit | Learn recurring actions and track maturity | `observe_action`, `suggest_habit`, `habit_stats` |
| MetaLearning | Compare strategies within each domain | `record_learning_episode`, `recommend_learning_strategy` |
| Procedural | Acquire skills through repeated practice | `create_skill`, `practice_skill`, `execute_production` |
| PreferenceLearning | Score observed choices and decay preferences | `record_preference_comparison`, `update_preference_learning` |
| OutcomeListener | Turn terminal task events into technical evidence | `process_outcome` |

## Key Design Notes

- GAIA maps Curiosity's `detect_gaps` to `working_memory_integration`. OutcomeListener receives events through a subscription.
- `Legion::Extensions::Agentic::Learning::Runners::Forecast.forecast_follow_up(task:, episodes:)` is local. Supply independent conversations for one partnership. A prediction cites at most four evidence IDs.
- `Legion::Extensions::Agentic::Learning::TurnJobs.submit` uses the host's Dispatch and Ingress for `Runners::Turns.interpret`. Pass optional `conversation_id:` and `exchange_id:` for native logging. Only the opaque operation ID enters the tracked job. Keep technical outcomes separate from human evidence and call `TurnJobs.reset!` when the host retires.
- `Legion::Extensions::Agentic::Learning::PreferenceLearning::Helpers::StrategyChoice.choose` replays explicit judgments. Keep each relationship separate. Technical success alone cannot establish that the partner found a result helpful.
- The outcome runner accepts keyword fields. The standalone client also accepts a task envelope. Identified redeliveries share a bounded process-local history across clients.

## Actors

The host must wire these nested actors explicitly. Preference decay uses the configured interval in seconds.

| Actor | Type | Interval / Trigger | Target Method |
|---|---|---|---|
| `Legion::Extensions::Agentic::Learning::Curiosity::Actor::Decay` | Every | 300s | `decay_wonders` |
| `Legion::Extensions::Agentic::Learning::EpistemicCuriosity::Actor::Decay` | Every | 300s | `decay_gaps` |
| `Legion::Extensions::Agentic::Learning::Habit::Actor::Decay` | Every | 300s | `decay_habits` |
| `Legion::Extensions::Agentic::Learning::Hebbian::Actor::Decay` | Every | 60s | `update_hebbian` |
| `Legion::Extensions::Agentic::Learning::PreferenceLearning::Actor::Decay` | Every | `preference_learning.decay_interval`, 300s by default | `update_preference_learning` |
| `Legion::Extensions::Agentic::Learning::OutcomeListener::Actor::OutcomeListener` | Subscription | task outcome events | `process_outcome` |

The optional nested `OutcomeListener` subscription requires a host binding and connected transport. Set `extensions.agentic.learning.outcome_listener.enabled` to false to skip work on every delivery path. Eligible task outcomes update meta-learning, learning rate and scaffolding, with optional private lessons in local Apollo.

## Dependencies

| Gem | Purpose |
|---|---|
| `concurrent-ruby` >= 1.2 | Atomic turn admission and cancellation |
| `legion-cache` >= 1.3.11 | Cache access |
| `legion-crypt` >= 1.4.9 | Encryption/Vault |
| `legion-data` >= 1.11.12 | DB persistence and named local model support |
| `legion-json` >= 1.2.1 | JSON serialization |
| `legion-logging` >= 1.5.6 | Turn job logging with conversation and exchange IDs |
| `legion-settings` >= 1.4.5 | Settings |
| `legion-transport` >= 1.3.9 | AMQP |
