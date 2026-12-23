# frozen_string_literal: true

require 'forwardable'
require 'time'
require 'sequel'
require 'legion/data/helper'
require 'legion/extensions/agentic/learning/outcome_listener/helpers/listener_state'
require 'legion/extensions/agentic/learning/outcome_listener/runners/outcome_listener'

module Legion
  module Extensions
    module Agentic
      module Learning
        module OutcomeListener
          class Client
            include Legion::Extensions::Agentic::Learning::OutcomeListener::Runners::OutcomeListener
            include Legion::Data::Helper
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

              source = policy.fetch(:observer_source)
              unless source.is_a?(String) && source.ascii_only? && source.match?(/\A[A-Za-z0-9][A-Za-z0-9_:.-]{0,127}\z/)
                raise ArgumentError, 'outcome_listener.observer_source must identify a task observer'
              end

              limit = policy.fetch(:history_limit)
              validate_delivery!(limit: limit)
              excluded = excluded_situations(operations: exclude_operations)
              unless excluded.empty?
                scan_limit = policy.fetch(:history_scan_limit)
                unless scan_limit.is_a?(Integer) && scan_limit >= limit
                  raise ArgumentError, 'outcome_listener.history_scan_limit must be an integer at least as large as history_limit'
                end
              end

              # Apollo is optional. Its local adapter defines this model only
              # after migrating and opening the installation's SQLite store.
              return unavailable_outcomes(reason: :unavailable) unless defined?(Legion::Data::Model::Local::Apollo::Knowledge)
              return unavailable_outcomes(reason: :unavailable) unless Legion::Apollo::Local.started?

              channel = Legion::Extensions::Agentic::Learning::OutcomeListener::Helpers::Constants::TECHNICAL_CHANNEL
              scope = Legion::Data::Model::Local::Apollo::Knowledge.on(database: local_data_connection)
              rows = scope.active(now: Time.now.utc.iso8601(3))
                          .where(source_channel: channel, source_agent: source, access_scope: 'private', is_inference: false,
                                 is_latest: true, identity_principal_id: nil, identity_id: nil, identity_canonical_name: nil)
                          .select(:content, :created_at, :access_scope, :tags, :source_channel)
                          .order(Sequel.desc(:id))
              unless excluded.empty?
                # Bound the newest eligible source rows even if each one is a
                # diagnostic. Keep invalid JSON for the normal decoder.
                payload = Sequel.case({ Sequel.function(:json_valid, :content) => :content }, '{}')
                situation = Sequel.function(:coalesce, Sequel.function(:json_extract, payload, '$.situation'), '')
                rows = rows.select_append(:id).limit(scan_limit).from_self.exclude(situation => excluded).order(Sequel.desc(:id))
              end
              read_outcomes(rows: rows.limit(limit).all, source: source)
            rescue Sequel::DatabaseError, Sequel::PoolTimeout, IOError, SystemCallError => e
              handle_exception(e, level: :warn, operation: :read_technical_outcomes)
              unavailable_outcomes(reason: :storage_error)
            end

            private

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

              { id: id, runner_class: runner, function: function, success: record[:outcome] == 'success', at: at }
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
