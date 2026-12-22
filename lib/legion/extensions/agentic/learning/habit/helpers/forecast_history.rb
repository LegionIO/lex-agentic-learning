# frozen_string_literal: true

module Legion
  module Extensions
    module Agentic
      module Learning
        module Habit
          module Helpers
            # A task and its next human request form one observation. Only
            # scoped labels and receipt IDs are eligible for a projection.
            module ForecastHistory
              module_function

              ID = /\A[a-zA-Z0-9][a-zA-Z0-9_.:-]{0,127}\z/
              FIELDS = %i[id task conversation follow_up predicted source].freeze

              # A closed subset of partner signals. The learner only sees
              # validated labels and receipt IDs, never the original conversation.
              TASKS = %w[release_review debugging code_review writing research planning general].freeze
              FOCI = %w[rollback upgrade compatibility verification reproduction root_cause examples explanation evidence
                        risks next_steps summary alternatives sources action_items tests performance].freeze

              def task_label(value:, **)
                label(value: value, allowed: TASKS)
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

              def abstain(reason:, success: true, **counts)
                { success: success, status: :abstained, reason: reason, focus: nil, evidence_ids: [],
                  support: 0, opportunities: 0, correct: 0, evaluated: 0 }.merge(counts)
              end
            end
          end
        end
      end
    end
  end
end
