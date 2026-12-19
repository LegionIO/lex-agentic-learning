# frozen_string_literal: true

require 'legion/settings'
require 'legion/settings/helper'
require 'legion/settings/deep_merge'
require 'legion/extensions/agentic/learning/settings'

module Legion
  module Extensions
    module Agentic
      module Learning
        module Helpers
          module PreferenceSettings
            extend Legion::Settings::Helper

            # Standalone clients may run before the host installs extension defaults.
            def self.current(**)
              defaults = Legion::Extensions::Agentic::Learning.default_settings
              policy = Legion::Settings::DeepMerge.merge_defaults(defaults: defaults, settings: settings)[:preference_learning]
              snapshot(policy: policy)
            end

            def self.snapshot(policy:, **)
              defaults = Legion::Extensions::Agentic::Learning.default_settings[:preference_learning]
              raise ArgumentError, 'preference_learning must be a hash' unless policy.is_a?(Hash)

              # Keep an independent snapshot containing only the scalar fields we use.
              policy = policy.slice(*defaults.keys)
              defaults.except(:strategy_window, :min_wins, :min_margin).each_key do |key|
                value = policy[key]
                raise ArgumentError, "preference_learning.#{key} must be a fraction" unless fraction?(value: value)
              end
              unless policy[:preference_floor] < policy[:default_preference] && policy[:default_preference] < policy[:preference_ceiling]
                raise ArgumentError, 'default_preference must be between preference_floor and preference_ceiling'
              end

              validate_strategy!(policy: policy)
              policy.freeze
            end

            def self.validate_strategy!(policy:, **)
              window = policy[:strategy_window]
              raise ArgumentError, 'preference_learning.strategy_window must be an integer from 2 to 32' unless window.is_a?(Integer) && window.between?(2, 32)

              wins = policy[:min_wins]
              unless wins.is_a?(Integer) && wins.between?(2, window)
                raise ArgumentError, 'preference_learning.min_wins must be an integer from 2 to strategy_window'
              end

              margin = policy[:min_margin]
              return if fraction?(value: margin) && margin.positive?

              raise ArgumentError, 'preference_learning.min_margin must be a positive fraction'
            end

            def self.fraction?(value:, **)
              value.is_a?(Numeric) && value.real? && value.finite? && value.between?(0.0, 1.0)
            end
          end
        end
      end
    end
  end
end
