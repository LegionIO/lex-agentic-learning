# frozen_string_literal: true

require 'securerandom'
require 'legion/extensions/agentic/learning/settings'
require 'legion/extensions/agentic/learning/preference_learning/helpers/constants'
require 'legion/extensions/agentic/learning/preference_learning/helpers/scoring'

module Legion
  module Extensions
    module Agentic
      module Learning
        module PreferenceLearning
          module Helpers
            class Option
              attr_reader :id, :label, :domain, :created_at
              attr_accessor :preference_score, :wins, :losses, :times_seen

              def initialize(label:, domain: :general, **)
                preferences = Legion::Extensions::Agentic::Learning.settings[:preference_learning]
                Legion::Extensions::Agentic::Learning::PreferenceLearning::Helpers::Scoring.validate!(values: preferences)
                @id               = SecureRandom.uuid
                @label            = label
                @domain           = domain
                @preference_score = preferences[:default_preference]
                @wins             = 0
                @losses           = 0
                @times_seen       = 0
                @created_at       = Time.now.utc
              end

              def win!(**)
                preferences = Legion::Extensions::Agentic::Learning.settings[:preference_learning]
                Legion::Extensions::Agentic::Learning::PreferenceLearning::Helpers::Scoring.validate!(values: preferences)
                record!(won: true, change: preferences[:win_boost], bounds: preferences[:preference_floor]..preferences[:preference_ceiling])
              end

              def lose!(**)
                preferences = Legion::Extensions::Agentic::Learning.settings[:preference_learning]
                Legion::Extensions::Agentic::Learning::PreferenceLearning::Helpers::Scoring.validate!(values: preferences)
                record!(won: false, change: -preferences[:loss_penalty], bounds: preferences[:preference_floor]..preferences[:preference_ceiling])
              end

              def record!(won:, change:, bounds:, **)
                @preference_score = Legion::Extensions::Agentic::Learning::PreferenceLearning::Helpers::Scoring.adjust(
                  score: @preference_score, change: change, bounds: bounds
                )
                if won
                  @wins += 1
                else
                  @losses += 1
                end
                @times_seen += 1
                @preference_score
              end

              def win_rate(**)
                total = @wins + @losses
                return 0.0 if total.zero?

                @wins.to_f / (total + 1)
              end

              def preference_label(**)
                preferences = Legion::Extensions::Agentic::Learning.settings[:preference_learning]
                Legion::Extensions::Agentic::Learning::PreferenceLearning::Helpers::Scoring.validate!(values: preferences)
                # Labels use a normalized midpoint even with an asymmetric scale.
                neutral = preferences[:default_preference]
                span = @preference_score < neutral ? neutral - preferences[:preference_floor] : preferences[:preference_ceiling] - neutral
                normalized = 0.5 + (@preference_score - neutral).fdiv(2 * span)
                labels = Legion::Extensions::Agentic::Learning::PreferenceLearning::Helpers::Constants::PREFERENCE_LABELS
                thresholds = preferences[:label_thresholds]
                labels.fetch(labels.drop(1).count { |label| normalized >= thresholds[label] })
              end

              def to_h(**)
                {
                  id:               @id,
                  label:            @label,
                  domain:           @domain,
                  preference_score: @preference_score,
                  wins:             @wins,
                  losses:           @losses,
                  times_seen:       @times_seen,
                  win_rate:         win_rate,
                  preference_label: preference_label,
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
