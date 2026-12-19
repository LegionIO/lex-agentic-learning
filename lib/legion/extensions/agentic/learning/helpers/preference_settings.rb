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
              raise ArgumentError, 'preference_learning must be a hash' unless policy.is_a?(Hash)

              defaults[:preference_learning].each_key do |key|
                value = policy[key]
                raise ArgumentError, "preference_learning.#{key} must be a fraction" unless fraction?(value: value)
              end
              unless policy[:preference_floor] < policy[:default_preference] && policy[:default_preference] < policy[:preference_ceiling]
                raise ArgumentError, 'default_preference must be between preference_floor and preference_ceiling'
              end

              policy.freeze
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
