# frozen_string_literal: true

require 'legion/settings'
require 'legion/settings/helper'
require 'legion/settings/deep_merge'
require 'legion/extensions/agentic/learning/settings'
require 'legion/extensions/agentic/learning/helpers/preference_settings'

module Legion
  module Extensions
    module Agentic
      module Learning
        module Helpers
          module EvidenceSettings
            extend Legion::Settings::Helper

            class << self
              def forecast(**)
                policy = replay_policy(name: :forecast, window: :max_episodes, minimum: 2)
                count!(name: :min_support, section: :forecast, policy: policy, range: 2..policy[:max_episodes])
                policy.freeze
              end

              def initiative_attempts(**)
                replay_policy(name: :initiative_attempts, window: :report_limit, minimum: 1).freeze
              end

              # A single delivery uses one snapshot, including the existing top-level
              # Apollo settings. Reject bad model settings before updating any client.
              def outcome_listener(configured: settings, **)
                configuration = merged(configured: configured)
                policy = section(name: :outcome_listener, configuration: configuration)
                count!(name: :history_limit, section: :outcome_listener, policy: policy, range: 1..1000)
                %i[default_difficulty success_confidence failure_confidence].each do |key|
                  next if Legion::Extensions::Agentic::Learning::Helpers::PreferenceSettings.fraction?(value: policy[key])

                  raise ArgumentError, "outcome_listener.#{key} must be a finite fraction"
                end
                policy.freeze
                configuration.freeze
              end

              private

              # A smaller working window still needs room to reject duplicate
              # records and relate judgments to checks before selecting evidence.
              def replay_policy(name:, window:, minimum:)
                defaults = Legion::Extensions::Agentic::Learning.default_settings
                policy = section(name: name, configuration: merged(configured: settings, defaults: defaults))
                count!(name: window, section: name, policy: policy, range: minimum..)
                policy.merge(input_limit: [defaults[name][window], policy[window]].max)
              end

              def merged(configured:, defaults: Legion::Extensions::Agentic::Learning.default_settings)
                raise ArgumentError, 'agentic.learning must be a hash' unless configured.is_a?(Hash)

                Legion::Settings::DeepMerge.merge_defaults(defaults: defaults, settings: configured)
              end

              def section(name:, configuration:)
                policy = configuration[name]
                raise ArgumentError, "#{name} must be a hash" unless policy.is_a?(Hash)

                policy
              end

              def count!(name:, section:, policy:, range:)
                value = policy[name]
                return if value.is_a?(Integer) && range.cover?(value)

                bounds = range.end ? "from #{range.begin} to #{range.end}" : "of at least #{range.begin}"
                raise ArgumentError, "#{section}.#{name} must be an integer #{bounds}"
              end
            end
          end
        end
      end
    end
  end
end
