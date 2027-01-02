# frozen_string_literal: true

require 'legion/settings'

module Legion
  module Extensions
    module Agentic
      module Learning
        # GAIA runner hosts and nested clients share the extension's namespace.
        extend Legion::Settings::Helper

        def self.default_settings(**)
          {
            enabled:             true,
            write_to_apollo:     true,
            min_lesson_severity: 0.3,
            curiosity:           {
              agenda_limit: 5, decay_interval: 300, inquiry_limit: 1, insight_preview_chars: 121,
              max_wonders: 20, report_limit: 5, detection_limit: 3, domain_balance_factor: 0.7,
              default_actual_gain: 0.5, reward_multiplier: 1.5,
              intensity_weights: { fullness: 0.3, salience: 0.4, explorable: 0.3 }
            },
            epistemic_curiosity: { decay_interval: 300 },
            habit:               { decay_interval: 300 },
            hebbian:             { decay_interval: 60 },
            turn_jobs:           { max_pending: 16, queue_timeout: 30 },
            forecast:            { max_episodes: 256, min_support: 3, input_limit: 256, max_misses: 1, min_consecutive: 2 },
            initiative_attempts: { report_limit: 128, input_limit: 128 },
            outcome_listener:    {
              enabled: true, local_events_enabled: true, history_limit: 1000, default_difficulty: 0.5, success_confidence: 0.7, failure_confidence: 0.5,
              observer_source: 'system:task_observer', history_scan_limit: 4096
            },
            preference_learning: {
              max_options: 200, report_limit: 5, comparison_limit: 10, stability_threshold: 0.1,
              decay_interval: 300, decay_rate: 0.01, decision_decay: 0.25,
              strategy_window: 32, min_wins: 2, min_margin: 0.08,
              default_preference: 0.5, preference_floor: 0.0, preference_ceiling: 1.0,
              win_boost: 0.08, loss_penalty: 0.06,
              label_thresholds: { disliked: 0.2, neutral: 0.4, preferred: 0.6, strongly_preferred: 0.8 }
            }
          }
        end
      end
    end
  end
end

# Standalone clients can run before LegionIO discovers this extension.
Legion::Settings.get.load_module_settings(extensions: { agentic: { learning: Legion::Extensions::Agentic::Learning.default_settings } })
