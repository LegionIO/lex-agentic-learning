# frozen_string_literal: true

require 'securerandom'
require 'legion/extensions/agentic/learning/helpers/preference_settings'
require 'legion/extensions/agentic/learning/preference_learning/helpers/constants'

module Legion
  module Extensions
    module Agentic
      module Learning
        module PreferenceLearning
          module Helpers
            class Option
              attr_reader :id, :label, :domain, :created_at
              attr_accessor :preference_score, :wins, :losses, :times_seen

              def initialize(label:, domain: :general, policy: Legion::Extensions::Agentic::Learning::Helpers::PreferenceSettings.current, **)
                policy = Legion::Extensions::Agentic::Learning::Helpers::PreferenceSettings.snapshot(policy: policy)
                @id               = SecureRandom.uuid
                @label            = label
                @domain           = domain
                @preference_score = policy[:default_preference]
                @wins             = 0
                @losses           = 0
                @times_seen       = 0
                @created_at       = Time.now.utc
              end

              def win!(policy: Legion::Extensions::Agentic::Learning::Helpers::PreferenceSettings.current, **)
                policy = Legion::Extensions::Agentic::Learning::Helpers::PreferenceSettings.snapshot(policy: policy)
                score = (@preference_score + policy[:win_boost]).clamp(policy[:preference_floor], policy[:preference_ceiling])
                @wins += 1
                @times_seen += 1
                @preference_score = score
              end

              def lose!(policy: Legion::Extensions::Agentic::Learning::Helpers::PreferenceSettings.current, **)
                policy = Legion::Extensions::Agentic::Learning::Helpers::PreferenceSettings.snapshot(policy: policy)
                score = (@preference_score - policy[:loss_penalty]).clamp(policy[:preference_floor], policy[:preference_ceiling])
                @losses += 1
                @times_seen += 1
                @preference_score = score
              end

              def win_rate
                total = @wins + @losses
                return 0.0 if total.zero?

                @wins.to_f / (total + 1)
              end

              def preference_label(policy: Legion::Extensions::Agentic::Learning::Helpers::PreferenceSettings.current, **)
                policy = Legion::Extensions::Agentic::Learning::Helpers::PreferenceSettings.snapshot(policy: policy)
                # Labels use a normalized midpoint even with an asymmetric scale.
                neutral = policy[:default_preference]
                span = @preference_score < neutral ? neutral - policy[:preference_floor] : policy[:preference_ceiling] - neutral
                normalized = 0.5 + (@preference_score - neutral).fdiv(2 * span)
                Legion::Extensions::Agentic::Learning::PreferenceLearning::Helpers::Constants::PREFERENCE_LABELS.each do |range, label|
                  return label if range.cover?(normalized)
                end
                :neutral
              end

              def to_h(policy: Legion::Extensions::Agentic::Learning::Helpers::PreferenceSettings.current, **)
                {
                  id:               @id,
                  label:            @label,
                  domain:           @domain,
                  preference_score: @preference_score,
                  wins:             @wins,
                  losses:           @losses,
                  times_seen:       @times_seen,
                  win_rate:         win_rate,
                  preference_label: preference_label(policy: policy),
                  created_at:       @created_at
                }
              end
            end
          end
        end
      end
    end
  end
end
