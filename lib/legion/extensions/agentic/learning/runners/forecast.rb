# frozen_string_literal: true

require 'legion/extensions/agentic/learning/settings'
require 'legion/extensions/agentic/learning/habit/helpers/forecast_history'
require 'legion/extensions/agentic/learning/helpers/forecast_routes'
require 'legion/logging'
require 'legion/extensions/definitions' if Gem.loaded_specs.key?('legionio')

module Legion
  module Extensions
    module Agentic
      module Learning
        module Runners
          module Forecast
            include Legion::Logging::Helper
            extend self
            extend Legion::Extensions::Agentic::Learning::Helpers::ForecastRoutes

            # GAIA's forecast store and Inference's forecast evaluator
            # both reject a stored receipt with more than four evidence IDs.
            RECEIPT_LIMIT = 4

            # Standalone callers can use the runner before the host boots.
            if Legion::Extensions.const_defined?(:Definitions, false)
              extend Legion::Extensions::Definitions

              definition :forecast_follow_up,
                         desc:             'Predict a follow-up from independent conversations for one partnership.',
                         remote_invocable: false,
                         mcp_exposed:      false,
                         idempotent:       true,
                         inputs:           {
                           task: { type: :string, required: true }, episodes: { type: :array, required: true }
                         },
                         outputs:          {
                           success: { type: :boolean }, status: { type: :symbol }, reason: { type: :symbol },
                           focus: { type: :string }, evidence_ids: { type: :array }, support: { type: :integer },
                           opportunities: { type: :integer }, correct: { type: :integer }, evaluated: { type: :integer }
                         }
            end

            def forecast_follow_up(task:, episodes:, **)
              started = ::Process.clock_gettime(::Process::CLOCK_MONOTONIC)
              history = Legion::Extensions::Agentic::Learning::Habit::Helpers::ForecastHistory
              task = history.task_label(value: task)
              unless task
                log.warn('Follow-up forecast declined reason=invalid_task')
                return history.abstain(reason: :invalid_task, success: false)
              end

              forecast = Legion::Extensions::Agentic::Learning.settings[:forecast]
              raise ArgumentError, 'forecast must be a hash' unless forecast.is_a?(Hash)

              window, required, input_limit, misses, consecutive = forecast.values_at(:max_episodes, :min_support, :input_limit, :max_misses, :min_consecutive)
              validate_forecast_limits!(window: window, required: required, input_limit: input_limit, misses: misses, consecutive: consecutive)

              # Filter duplicate and unrelated rows before applying a smaller working window.
              unless episodes.is_a?(Array) && episodes.size <= [window, input_limit].max
                log.warn('Follow-up forecast declined reason=invalid_history')
                return history.abstain(reason: :invalid_history, success: false)
              end

              rows = history.independent_episodes(task: task, episodes: episodes)
              rows = rows.last(window) if rows.size > window
              log.debug("Follow-up forecast episodes=#{episodes.size} independent=#{rows.size} required=#{required}")
              result = predict(rows, required, misses, consecutive)
              if result[:status] == :predicted
                elapsed = ((::Process.clock_gettime(::Process::CLOCK_MONOTONIC) - started) * 1000).round(2)
                log.info("Follow-up predicted support=#{result[:support]} opportunities=#{result[:opportunities]} duration_ms=#{elapsed}")
              else
                log.debug("Follow-up forecast abstained reason=#{result[:reason]} support=#{result[:support]}")
              end
              result
            end

            private

            # A majority must also be corroborated by consecutive recent conversations.
            def predict(rows, required, misses, consecutive)
              history = Legion::Extensions::Agentic::Learning::Habit::Helpers::ForecastHistory
              recent = rows.last([rows.size, required + misses].min)
              focus = recent.last&.fetch(:follow_up)
              supporting = recent.select { |row| row[:follow_up] == focus }
              counts = { support: supporting.size, opportunities: recent.size, **history.accuracy(rows: rows) }
              return history.abstain(reason: :insufficient_history, **counts) if recent.size < required
              unless supporting.size >= required && recent.last(consecutive).all? { |row| row[:follow_up] == focus }
                return history.abstain(reason: :uncertain, **counts)
              end

              { success: true, status: :predicted, reason: :repeated_sequence, focus: focus,
                evidence_ids: supporting.last(RECEIPT_LIMIT).map { |row| row[:id] }, **counts }
            end

            def validate_forecast_limits!(window:, required:, input_limit:, misses:, consecutive:)
              raise ArgumentError, 'forecast.max_episodes must be an integer of at least 2' unless window.is_a?(Integer) && window >= 2
              raise ArgumentError, 'forecast.min_support must be between 2 and max_episodes' unless required.is_a?(Integer) && required.between?(2, window)
              raise ArgumentError, 'forecast.input_limit must be a positive integer' unless input_limit.is_a?(Integer) && input_limit.positive?
              raise ArgumentError, 'forecast.max_misses must be an integer below min_support' unless misses.is_a?(Integer) && misses.between?(0, required - 1)
              return if consecutive.is_a?(Integer) && consecutive.between?(2, required)

              raise ArgumentError, 'forecast.min_consecutive must be an integer between 2 and min_support'
            end
          end
        end
      end
    end
  end
end
