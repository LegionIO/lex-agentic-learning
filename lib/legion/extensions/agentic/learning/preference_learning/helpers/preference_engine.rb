# frozen_string_literal: true

require 'legion/extensions/agentic/learning/settings'
require 'legion/extensions/agentic/learning/preference_learning/helpers/option'
require 'legion/extensions/agentic/learning/preference_learning/helpers/scoring'
require 'legion/logging'

module Legion
  module Extensions
    module Agentic
      module Learning
        module PreferenceLearning
          module Helpers
            class PreferenceEngine
              include Legion::Logging::Helper

              def initialize(**)
                @options      = {} # id => Option
                @comparisons  = 0
              end

              def register_option(label:, domain: :general, **)
                preferences = Legion::Extensions::Agentic::Learning.settings[:preference_learning]
                Legion::Extensions::Agentic::Learning::PreferenceLearning::Helpers::Scoring.validate!(values: preferences)
                return { error: 'max options reached' } if @options.size >= preferences[:max_options]

                option = Legion::Extensions::Agentic::Learning::PreferenceLearning::Helpers::Option.new(label: label, domain: domain)
                attributes = option.to_h
                @options[option.id] = option
                attributes
              end

              def record_comparison(winner_id:, loser_id:, **)
                winner = @options[winner_id]
                loser  = @options[loser_id]
                return { error: 'option not found' } unless winner && loser

                preferences = Legion::Extensions::Agentic::Learning.settings[:preference_learning].dup
                Legion::Extensions::Agentic::Learning::PreferenceLearning::Helpers::Scoring.validate!(values: preferences)
                bounds = preferences[:preference_floor]..preferences[:preference_ceiling]
                winner.record!(won: true, change: preferences[:win_boost], bounds: bounds)
                loser.record!(won: false, change: -preferences[:loss_penalty], bounds: bounds)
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
                started = ::Process.clock_gettime(::Process::CLOCK_MONOTONIC)
                option = @options[option_id]
                unless option
                  log.warn('Preference feedback declined reason=unknown_option')
                  return { error: 'option not found' }
                end

                case outcome
                when :accepted then option.win!
                when :rejected then option.lose!
                else
                  log.warn('Preference feedback declined reason=invalid_feedback')
                  return { error: 'invalid feedback' }
                end

                duration = ((::Process.clock_gettime(::Process::CLOCK_MONOTONIC) - started) * 1000).round(2)
                log.info("Preference feedback outcome=#{outcome} score=#{option.preference_score.round(3)} duration_ms=#{duration}")
                { option_id: option_id, score: option.preference_score }
              end

              def predict_preference(option_a_id:, option_b_id:, **)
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

              def top_preferences(domain: nil, limit: Legion::Extensions::Agentic::Learning.settings[:preference_learning][:report_limit], **)
                Legion::Extensions::Agentic::Learning::PreferenceLearning::Helpers::Scoring.validate_count!(name: :report_limit, value: limit)
                filtered(domain).sort_by { |o| -o.preference_score }.first([limit, @options.size].min).map(&:to_h)
              end

              def bottom_preferences(domain: nil, limit: Legion::Extensions::Agentic::Learning.settings[:preference_learning][:report_limit], **)
                Legion::Extensions::Agentic::Learning::PreferenceLearning::Helpers::Scoring.validate_count!(name: :report_limit, value: limit)
                filtered(domain).sort_by(&:preference_score).first([limit, @options.size].min).map(&:to_h)
              end

              def preferences_by_domain(domain:, **)
                @options.values.select { |option| option.domain == domain }.sort_by { |option| -option.preference_score }.map(&:to_h)
              end

              def preference_stability(**)
                scores = @options.values.map(&:preference_score)
                return 0.0 if scores.size < 2

                mean = scores.sum / scores.size.to_f
                variance = scores.sum { |s| (s - mean)**2 } / scores.size.to_f
                Math.sqrt(variance)
              end

              def most_compared(limit: Legion::Extensions::Agentic::Learning.settings[:preference_learning][:comparison_limit], **)
                Legion::Extensions::Agentic::Learning::PreferenceLearning::Helpers::Scoring.validate_count!(name: :comparison_limit, value: limit)
                @options.values.sort_by { |option| -option.times_seen }.first([limit, @options.size].min).map(&:to_h)
              end

              def decay_all(**overrides)
                preferences = Legion::Extensions::Agentic::Learning.settings[:preference_learning]
                scoring = Legion::Extensions::Agentic::Learning::PreferenceLearning::Helpers::Scoring
                scoring.validate!(values: preferences)
                rate = overrides.fetch(:rate, preferences[:decay_rate])
                raise ArgumentError, 'rate must be a fraction' unless scoring.fraction?(value: rate)

                baseline, floor, ceiling = preferences.values_at(:default_preference, :preference_floor, :preference_ceiling)
                @options.each_value do |option|
                  option.preference_score = scoring.decay(score: option.preference_score, neutral: baseline, rate: rate, bounds: floor..ceiling)
                end
                @options.size
              end

              def to_h(**)
                {
                  total_options: @options.size,
                  comparisons:   @comparisons,
                  stability:     preference_stability,
                  options:       @options.values.map(&:to_h)
                }
              end

              private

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
