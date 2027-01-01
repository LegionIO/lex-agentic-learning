# frozen_string_literal: true

require 'forwardable'
require 'time'
require 'legion/extensions/agentic/learning/outcome_listener/helpers/listener_state'
require 'legion/extensions/agentic/learning/outcome_listener/runners/outcome_listener'

module Legion
  module Extensions
    module Agentic
      module Learning
        module OutcomeListener
          class Client
            include Legion::Extensions::Agentic::Learning::OutcomeListener::Runners::OutcomeListener
            extend SingleForwardable

            def_delegators Legion::Extensions::Agentic::Learning::OutcomeListener::Helpers::ListenerState,
                           :outcome_mutex, :meta_client, :scaffolding_client, :learning_rate_client, :domain_map, :processed_outcomes, :reset!

            # The 0.1.13 standalone client accepts a positional task envelope.
            def process_outcome(payload = {}, **fields)
              super(**payload, **fields)
            end

            # This read belongs to the local client, never to a runner or tool.
            # A technical result says nothing about the partner's preferences.
            def technical_outcomes(exclude_operations: [], **)
              learning = Legion::Extensions::Agentic::Learning.settings
              policy = learning[:outcome_listener]
              raise ArgumentError, 'outcome_listener must be a hash' unless policy.is_a?(Hash)

              return unavailable_outcomes(reason: :disabled) if learning[:enabled] == false || policy[:enabled] != true || learning[:write_to_apollo] != true

              source = policy[:observer_source]
              validate_observer_source!(source: source)

              limit = policy[:history_limit]
              validate_delivery!(limit: limit)
              excluded = excluded_situations(operations: exclude_operations)
              unless excluded.empty?
                scan_limit = policy[:history_scan_limit]
                unless scan_limit.is_a?(Integer) && scan_limit >= limit
                  raise ArgumentError, 'outcome_listener.history_scan_limit must be an integer at least as large as history_limit'
                end
              end

              return unavailable_outcomes(reason: :unavailable) unless local_history_available?

              channel = Legion::Extensions::Agentic::Learning::OutcomeListener::Helpers::Constants::TECHNICAL_CHANNEL
              response = Legion::Apollo::Local.query_by_tags(
                tags: [], limit: limit, source_agent: source, source_channel: channel,
                scope: { access_scope: 'private', latest: true, inferences: false, owner: :none }, order: :id_desc,
                exclude_situations: excluded, scan_limit: excluded.empty? ? nil : scan_limit
              )
              return unavailable_outcomes(reason: history_failure(response: response)) unless complete_history?(response: response)

              read_outcomes(rows: response[:results], source: source)
            rescue IOError, SystemCallError => e
              handle_exception(e, level: :warn, operation: :read_technical_outcomes)
              unavailable_outcomes(reason: :storage_error)
            end

            private

            def history_failure(response:, **)
              return :storage_error unless response.is_a?(Hash)

              case response[:error]
              when :not_started, :source_changed then :unavailable
              when :protected_history then :invalid_history
              else response[:success] == true ? :incomplete_history : :storage_error
              end
            end

            def excluded_situations(operations:)
              raise ArgumentError, 'exclude_operations must be an array of runner and function pairs' unless operations.is_a?(Array)

              operations.flat_map do |pair|
                unless pair.is_a?(Array) && pair.size == 2 && pair.first.is_a?(String) && (pair.last.is_a?(String) || pair.last.is_a?(Symbol)) &&
                       valid_task_context?({ runner_class: pair.first, function: pair.last })
                  raise ArgumentError, 'exclude_operations must contain valid runner and function pairs'
                end

                name = "#{pair.first.delete_prefix('::')}##{pair.last}"
                [name, "::#{name}"]
              end.uniq
            end

            def read_outcomes(rows:, source:)
              events = {}
              rows.reverse_each do |row|
                event = decode_outcome(row: row, source: source)
                return unavailable_outcomes(reason: :invalid_history) unless event

                previous = events[event[:id]]
                return unavailable_outcomes(reason: :conflicting_outcomes) if previous && previous.except(:at) != event.except(:at)

                events[event[:id]] ||= event
              end
              log.debug { "Read technical outcomes count=#{events.size} sampled=#{rows.size}" }
              { success: true, outcomes: events.values, invocation_count: events.size }
            end

            def decode_outcome(row:, source:)
              return if Legion::Apollo::Helpers::GaiaState.protected_row?(row: row)
              return unless row[:content].is_a?(String) && row[:created_at].is_a?(String)

              begin
                record = json_load(row[:content])
                at = Time.iso8601(row[:created_at]).to_i
              rescue Legion::JSON::ParseError, ArgumentError => e
                handle_exception(e, level: :warn, operation: :decode_technical_outcome)
                return
              end
              return unless record.is_a?(Hash) && record[:source_agent] == source && record[:evidence] == 'technical_execution'
              return unless %w[success failure].include?(record[:outcome]) && record[:situation].is_a?(String)

              id = record[:event_id]
              unless id.is_a?(String) && id.ascii_only? && id.match?(Legion::Extensions::Agentic::Learning::OutcomeListener::Helpers::Constants::RECEIPT_ID)
                return
              end

              runner, function = record[:situation].split('#', 2)
              return unless valid_task_context?({ runner_class: runner, function: function })

              observation = outcome_observation(payload: record)
              return unless observation

              { id: id, runner_class: runner, function: function, success: record[:outcome] == 'success', at: at }.merge(observation)
            end

            def unavailable_outcomes(reason:)
              log.debug { "Technical outcomes unavailable reason=#{reason}" }
              { success: false, reason: reason, outcomes: [], invocation_count: 0 }
            end
          end
        end
      end
    end
  end
end
