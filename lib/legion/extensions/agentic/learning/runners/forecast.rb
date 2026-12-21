# frozen_string_literal: true

require 'legion/extensions/agentic/learning/settings'
require 'legion/extensions/agentic/learning/habit/helpers/forecast_history'
require 'legion/extensions/agentic/learning/helpers/forecast_routes'
require 'legion/extensions/definitions' if Gem.loaded_specs.key?('legionio')

module Legion
  module Extensions
    module Agentic
      module Learning
        module Runners
          module Forecast
            extend self
            extend Legion::Extensions::Agentic::Learning::Helpers::ForecastRoutes

            # GAIA stores up to four evidence IDs in each forecast receipt.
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
              history = Legion::Extensions::Agentic::Learning::Habit::Helpers::ForecastHistory
              task = history.task_label(value: task)
              return history.abstain(reason: :invalid_task, success: false) unless task

              forecast = Legion::Extensions::Agentic::Learning.settings[:forecast]
              raise ArgumentError, 'forecast must be a hash' unless forecast.is_a?(Hash)

              window, required, input_limit = forecast.values_at(:max_episodes, :min_support, :input_limit)
              validate_forecast_limits!(window: window, required: required, input_limit: input_limit)

              # Filter duplicate and unrelated rows before applying a smaller working window.
              return history.abstain(reason: :invalid_history, success: false) unless episodes.is_a?(Array) && episodes.size <= [window, input_limit].max

              # Allow one exception in the recent window. Both latest
              # independent conversations must support the same focus.
              rows = history.independent_episodes(task: task, episodes: episodes)
              rows = rows.last(window) if rows.size > window
              recent = rows.last([rows.size, required + 1].min)
              focus = recent.last&.fetch(:follow_up)
              supporting = recent.select { |row| row[:follow_up] == focus }
              counts = { support: supporting.size, opportunities: recent.size, **history.accuracy(rows: rows) }
              return history.abstain(reason: :insufficient_history, **counts) if recent.size < required
              return history.abstain(reason: :uncertain, **counts) unless supporting.size >= required && recent[-2][:follow_up] == focus

              { success: true, status: :predicted, reason: :repeated_sequence, focus: focus,
                evidence_ids: supporting.last(RECEIPT_LIMIT).map { |row| row[:id] }, **counts }
            end

            private

            def validate_forecast_limits!(window:, required:, input_limit:)
              raise ArgumentError, 'forecast.max_episodes must be an integer of at least 2' unless window.is_a?(Integer) && window >= 2
              raise ArgumentError, 'forecast.min_support must be between 2 and max_episodes' unless required.is_a?(Integer) && required.between?(2, window)
              raise ArgumentError, 'forecast.input_limit must be a positive integer' unless input_limit.is_a?(Integer) && input_limit.positive?
            end
          end
        end
      end
    end
  end
end
