# frozen_string_literal: true

require 'legion/extensions/agentic/learning/preference_learning/helpers/constants'

module Legion
  module Extensions
    module Agentic
      module Learning
        module PreferenceLearning
          module Helpers
            # The live learner and replay use identical arithmetic. These operations
            # take their inputs explicitly and never read or retain extension state.
            module Scoring
              def self.adjust(score:, change:, bounds:, **)
                (score + change).clamp(bounds)
              end

              def self.decay(score:, neutral:, rate:, bounds:, **)
                (score - ((score - neutral) * rate)).clamp(bounds)
              end

              def self.fraction?(value:, **)
                value.is_a?(Numeric) && value.real? && value.finite? && value.between?(0.0, 1.0)
              end

              def self.validate_count!(name:, value:, **)
                return if value.is_a?(Integer) && value >= 0

                raise ArgumentError, "preference_learning.#{name} must be a nonnegative integer"
              end

              def self.validate_labels!(thresholds:, **)
                raise ArgumentError, 'preference_learning.label_thresholds must be a hash' unless thresholds.is_a?(Hash)

                labels = Legion::Extensions::Agentic::Learning::PreferenceLearning::Helpers::Constants::PREFERENCE_LABELS
                cutoffs = thresholds.values_at(*labels.drop(1))
                return if cutoffs.all? { |value| fraction?(value: value) } && cutoffs.each_cons(2).all? { |low, high| low < high } &&
                          thresholds[:neutral] <= 0.5 && thresholds[:preferred] > 0.5

                raise ArgumentError, 'preference_learning.label_thresholds must increase from disliked through strongly_preferred and keep 0.5 neutral'
              end

              def self.validate!(values:, **)
                raise ArgumentError, 'preference_learning must be a hash' unless values.is_a?(Hash)

                validate_count!(name: :max_options, value: values[:max_options])
                validate_labels!(thresholds: values[:label_thresholds])
                %i[decay_rate decision_decay default_preference preference_floor preference_ceiling win_boost loss_penalty].each do |key|
                  raise ArgumentError, "preference_learning.#{key} must be a fraction" unless fraction?(value: values[key])
                end
                unless values[:preference_floor] < values[:default_preference] && values[:default_preference] < values[:preference_ceiling]
                  raise ArgumentError, 'default_preference must be between preference_floor and preference_ceiling'
                end

                window = values[:strategy_window]
                unless window.is_a?(Integer) && window.between?(2, 32)
                  raise ArgumentError, 'preference_learning.strategy_window must be an integer from 2 to 32'
                end

                wins = values[:min_wins]
                unless wins.is_a?(Integer) && wins.between?(2, window)
                  raise ArgumentError, 'preference_learning.min_wins must be an integer from 2 to strategy_window'
                end

                margin = values[:min_margin]
                return if fraction?(value: margin) && margin.positive?

                raise ArgumentError, 'preference_learning.min_margin must be a positive fraction'
              end
            end
          end
        end
      end
    end
  end
end
