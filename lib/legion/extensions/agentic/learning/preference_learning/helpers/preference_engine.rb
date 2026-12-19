# frozen_string_literal: true

require 'legion/extensions/agentic/learning/helpers/preference_settings'
require 'legion/extensions/agentic/learning/preference_learning/helpers/option'

module Legion
  module Extensions
    module Agentic
      module Learning
        module PreferenceLearning
          module Helpers
            class PreferenceEngine
              # A replay uses one validated policy for its entire history.
              # Long-lived clients read current settings on each operation.
              def initialize(policy: nil, **)
                @policy = Legion::Extensions::Agentic::Learning::Helpers::PreferenceSettings.snapshot(policy: policy) unless policy.nil?
                @options      = {} # id => Option
                @comparisons  = 0
              end

              def register_option(label:, domain: :general, **)
                if @options.size >= Legion::Extensions::Agentic::Learning::PreferenceLearning::Helpers::Constants::MAX_OPTIONS
                  return { error: 'max options reached' }
                end

                policy = scoring_policy
                option = Legion::Extensions::Agentic::Learning::PreferenceLearning::Helpers::Option.new(label: label, domain: domain, policy: policy)
                @options[option.id] = option
                option.to_h(policy: policy)
              end

              def record_comparison(winner_id:, loser_id:, **)
                winner = @options[winner_id]
                loser  = @options[loser_id]
                return { error: 'option not found' } unless winner && loser

                policy = scoring_policy
                winner.win!(policy: policy)
                loser.lose!(policy: policy)
                @comparisons += 1

                {
                  winner_id:    winner_id,
                  loser_id:     loser_id,
                  comparisons:  @comparisons,
                  winner_score: winner.preference_score,
                  loser_score:  loser.preference_score
                }
              end

              # A single delivered action can receive feedback without its
              # alternatives having been shown or compared.
              def record_feedback(option_id:, outcome:, **)
                option = @options[option_id]
                return { error: 'option not found' } unless option

                case outcome
                when :accepted then option.win!(policy: scoring_policy)
                when :rejected then option.lose!(policy: scoring_policy)
                else return { error: 'invalid feedback' }
                end

                { option_id: option_id, score: option.preference_score }
              end

              def predict_preference(option_a_id:, option_b_id:)
                a = @options[option_a_id]
                b = @options[option_b_id]
                return { error: 'option not found' } unless a && b

                diff       = (a.preference_score - b.preference_score).abs
                confidence = diff.clamp(0.0, 1.0)
                preferred  = a.preference_score >= b.preference_score ? a : b

                {
                  preferred_id:    preferred.id,
                  preferred_label: preferred.label,
                  confidence:      confidence,
                  score_a:         a.preference_score,
                  score_b:         b.preference_score
                }
              end

              def top_preferences(domain: nil, limit: 5)
                serialize(filtered(domain).sort_by { |o| -o.preference_score }.first(limit))
              end

              def bottom_preferences(domain: nil, limit: 5)
                serialize(filtered(domain).sort_by(&:preference_score).first(limit))
              end

              def preferences_by_domain(domain:)
                serialize(@options.values.select { |option| option.domain == domain }.sort_by { |option| -option.preference_score })
              end

              def preference_stability
                scores = @options.values.map(&:preference_score)
                return 0.0 if scores.size < 2

                mean = scores.sum / scores.size.to_f
                variance = scores.sum { |s| (s - mean)**2 } / scores.size.to_f
                Math.sqrt(variance)
              end

              def most_compared(limit: 10)
                serialize(@options.values.sort_by { |option| -option.times_seen }.first(limit))
              end

              def decay_all(**overrides)
                policy = scoring_policy
                rate = overrides.fetch(:rate, policy[:decay_rate])
                raise ArgumentError, 'rate must be a fraction' unless Legion::Extensions::Agentic::Learning::Helpers::PreferenceSettings.fraction?(value: rate)

                baseline, floor, ceiling = policy.values_at(:default_preference, :preference_floor, :preference_ceiling)
                @options.each_value do |option|
                  delta = (option.preference_score - baseline) * rate
                  option.preference_score = (option.preference_score - delta).clamp(floor, ceiling)
                end
                @options.size
              end

              def to_h
                {
                  total_options: @options.size,
                  comparisons:   @comparisons,
                  stability:     preference_stability,
                  options:       serialize(@options.values)
                }
              end

              private

              def scoring_policy
                @policy || Legion::Extensions::Agentic::Learning::Helpers::PreferenceSettings.current
              end

              def serialize(options)
                policy = scoring_policy
                options.map { |option| option.to_h(policy: policy) }
              end

              def filtered(domain)
                return @options.values if domain.nil?

                @options.values.select { |o| o.domain == domain }
              end
            end
          end
        end
      end
    end
  end
end
