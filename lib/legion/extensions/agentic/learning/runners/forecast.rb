# frozen_string_literal: true

require 'legion/extensions/agentic/learning/helpers/evidence_settings'
require 'legion/extensions/agentic/learning/habit/helpers/forecast_history'
require 'legion/extensions/agentic/learning/helpers/forecast_routes'
require 'legion/extensions/definitions' if Gem.loaded_specs.key?('legionio')

module Legion
  module Extensions
    module Agentic
      module Learning
        module Runners
          module Forecast
            include Legion::Extensions::Helpers::Lex if defined?(Legion::Extensions::Helpers::Lex)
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

              policy = Legion::Extensions::Agentic::Learning::Helpers::EvidenceSettings.forecast
              return history.abstain(reason: :invalid_history, success: false) unless episodes.is_a?(Array) && episodes.size <= policy[:input_limit]

              # Allow one exception in the recent window. Both latest
              # independent conversations must support the same focus.
              required = policy[:min_support]
              rows = history.independent_episodes(task: task, episodes: episodes)
              rows = rows.last(policy[:max_episodes]) if rows.size > policy[:max_episodes]
              recent = rows.last([rows.size, required + 1].min)
              focus = recent.last&.fetch(:follow_up)
              supporting = recent.select { |row| row[:follow_up] == focus }
              counts = { support: supporting.size, opportunities: recent.size, **history.accuracy(rows: rows) }
              return history.abstain(reason: :insufficient_history, **counts) if recent.size < required
              return history.abstain(reason: :uncertain, **counts) unless supporting.size >= required && recent[-2][:follow_up] == focus

              { success: true, status: :predicted, reason: :repeated_sequence, focus: focus,
                evidence_ids: supporting.last(RECEIPT_LIMIT).map { |row| row[:id] }, **counts }
            end
          end
        end
      end
    end
  end
end
