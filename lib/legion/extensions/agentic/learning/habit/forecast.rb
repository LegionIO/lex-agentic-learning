# frozen_string_literal: true

require 'legion/extensions/agentic/learning/habit/helpers/constants'

module Legion
  module Extensions
    module Agentic
      module Learning
        module Habit
          # A task followed by the person's next request is one action sequence.
          # GAIA supplies one relationship's chronological evidence. A forecast
          # never creates an episode or advances the caller's state.
          def self.forecast_follow_up(task:, episodes:, **)
            Legion::Extensions::Agentic::Learning::Habit::Forecast.call(task: task, episodes: episodes)
          end

          module Forecast
            MAX_EPISODES = 256
            ID = /\A[a-zA-Z0-9][a-zA-Z0-9_.:-]{0,127}\z/
            FIELDS = %i[id task conversation follow_up predicted source].freeze

            # A closed subset of partner signals. The learner only sees
            # validated labels and receipt IDs, never the original conversation.
            TASKS = %w[release_review debugging code_review writing research planning general].freeze
            FOCI = %w[rollback upgrade compatibility verification reproduction root_cause examples explanation evidence
                      risks next_steps summary alternatives sources action_items tests performance].freeze

            module_function

            def call(task:, episodes:, **)
              task = label(value: task, allowed: TASKS)
              return abstain(reason: :invalid_task) unless task
              return abstain(reason: :invalid_history) unless episodes.is_a?(Array) && episodes.size <= MAX_EPISODES

              # Allow one exception to the ActionSequence learning threshold,
              # but require agreement in both latest episodes.
              required = Legion::Extensions::Agentic::Learning::Habit::Helpers::Constants::MATURITY_THRESHOLDS[:learning]
              rows = independent_episodes(task: task, episodes: episodes)
              recent = rows.last(required + 1)
              focus = recent.last&.fetch(:follow_up)
              supporting = recent.select { |row| row[:follow_up] == focus }
              counts = { support: supporting.size, opportunities: recent.size, **accuracy(rows: rows) }
              return abstain(reason: :insufficient_history, **counts) if recent.size < required
              return abstain(reason: :uncertain, **counts) unless supporting.size >= required && recent[-2][:follow_up] == focus

              { status: :predicted, reason: :repeated_sequence, focus: focus,
                evidence_ids: supporting.map { |row| row[:id] }, **counts }
            end

            def independent_episodes(task:, episodes:, **)
              ids = {}
              conversations = {}
              episodes.filter_map do |raw|
                row = observation(raw: raw, task: task)
                next unless row
                next if ids.key?(row[:id]) || conversations.key?(row[:conversation])

                ids[row[:id]] = true
                conversations[row[:conversation]] = true
                row
              end
            end

            def observation(raw:, task:, **)
              return unless raw.is_a?(Hash) && raw.size <= FIELDS.size

              row = raw.transform_keys { |key| FIELDS.find { |field| field == key || field.to_s == key } }
              return if row.size != raw.size || row.key?(nil)
              return unless label(value: row[:task], allowed: TASKS) == task && row.fetch(:source, 'human').to_s == 'human'
              return unless reference?(value: row[:id]) && reference?(value: row[:conversation])

              actual = label(value: row[:follow_up], allowed: FOCI)
              predicted = label(value: row[:predicted], allowed: FOCI)
              return unless actual && (row[:predicted].nil? || predicted)

              { id: row[:id].dup.freeze, conversation: row[:conversation], follow_up: actual, predicted: predicted }
            end

            def label(value:, allowed:, **)
              return unless value.is_a?(String) || value.is_a?(Symbol)

              text = value.to_s
              text.dup.freeze if allowed.include?(text)
            end

            def reference?(value:, **)
              value.is_a?(String) && value.ascii_only? && ID.match?(value)
            end

            def accuracy(rows:, **)
              evaluated = rows.select { |row| row[:predicted] }
              { correct: evaluated.count { |row| row[:predicted] == row[:follow_up] }, evaluated: evaluated.size }
            end

            def abstain(reason:, **counts)
              { status: :abstained, reason: reason, focus: nil, evidence_ids: [],
                support: 0, opportunities: 0, correct: 0, evaluated: 0 }.merge(counts)
            end

            private_class_method :independent_episodes, :observation, :label, :reference?, :accuracy, :abstain
          end
        end
      end
    end
  end
end
