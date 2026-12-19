# frozen_string_literal: true

module Legion
  module Extensions
    module Agentic
      module Learning
        def self.default_settings(**)
          {
            write_to_apollo:     true,
            min_lesson_severity: 0.3,
            preference_learning: {
              decay_rate: 0.01, decision_decay: 0.25,
              strategy_window: 32, min_wins: 2, min_margin: 0.08,
              default_preference: 0.5, preference_floor: 0.0, preference_ceiling: 1.0,
              win_boost: 0.08, loss_penalty: 0.06
            }
          }
        end
      end
    end
  end
end
