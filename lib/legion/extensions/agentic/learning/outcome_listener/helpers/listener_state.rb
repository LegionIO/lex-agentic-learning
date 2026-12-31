# frozen_string_literal: true

require 'concurrent-ruby'
require 'legion/logging/helper'
require 'legion/extensions/agentic/learning/meta_learning/client'
require 'legion/extensions/agentic/learning/scaffolding/client'
require 'legion/extensions/agentic/learning/learning_rate/client'

module Legion
  module Extensions
    module Agentic
      module Learning
        module OutcomeListener
          module Helpers
            # The runner and standalone clients share one delivery history. Keep
            # the same lock when replacing the models so a reset cannot race a delivery.
            module ListenerState
              class << self
                include Legion::Logging::Helper

                attr_reader :outcome_mutex, :meta_client, :scaffolding_client, :learning_rate_client, :domain_map, :processed_outcomes

                def reset!(**)
                  outcome_mutex.synchronize do
                    @meta_client = Legion::Extensions::Agentic::Learning::MetaLearning::Client.new
                    @scaffolding_client = Legion::Extensions::Agentic::Learning::Scaffolding::Client.new
                    @learning_rate_client = Legion::Extensions::Agentic::Learning::LearningRate::Client.new
                    @domain_map = {}
                    @processed_outcomes = {}
                  end
                end

                # Preserve compatibility locks across resets for existing callers.
                # Internal publication uses Apollo's conditional receipt instead.
                def target_lock(target:, **)
                  outcome_mutex.synchronize { @target_locks[target] ||= Mutex.new }
                end

                def start_observing!(registration: nil, **)
                  return unless local_events_enabled?

                  current = observation_registration.get
                  return current[:token] if current && (registration.nil? || current[:token].equal?(registration)) && current[:token].get.equal?(current)

                  token = registration || Concurrent::AtomicReference.new
                  return unless token.compare_and_set(nil, :installing)

                  handles = {}
                  installed = { token: token, handles: handles }.freeze
                  %w[task.completed task.failed].each do |event|
                    handles[event] = Legion::Events.on(event) { |payload| observe_outcome(payload: payload, event: event, registration: installed) }
                  end
                  handles.freeze
                  return unless token.get == :installing

                  retired = observation_registration.get_and_set(installed)
                  detach_observation(registration: retired) if retired
                  return unless token.compare_and_set(:installing, installed)

                  activated = true
                  token
                rescue IOError, SystemCallError => e
                  handle_exception(e, level: :warn, operation: :start_outcome_observation)
                  nil
                ensure
                  if installed && !activated
                    observation_registration.compare_and_set(installed, nil)
                    detach_observation(registration: installed)
                  end
                end

                def stop_observing!(registration:, **)
                  return false unless registration

                  registration.get_and_set(false)
                  current = observation_registration.get
                  return false unless current && current[:token].equal?(registration)
                  return false unless observation_registration.compare_and_set(current, nil)

                  detach_observation(registration: current)
                  true
                end

                private

                attr_reader :observation_registration, :observations_in_flight

                def local_events_enabled?(**)
                  learning = Legion::Extensions::Agentic::Learning.settings
                  return false if learning.key?(:enabled) && ![true, false].include?(learning[:enabled])

                  policy = learning[:outcome_listener]
                  if learning[:enabled] != false && policy.is_a?(Hash) && policy[:enabled] == true && policy[:local_events_enabled] == true &&
                     defined?(Legion::Events) && defined?(Legion::Dispatch) && defined?(Legion::Runner)
                    true
                  else
                    false
                  end
                end

                def detach_observation(registration:, **)
                  registration[:token].get_and_set(false)
                  registration[:handles].each { |event, callback| Legion::Events.off(event, callback) }
                  nil
                end

                def observe_outcome(payload:, event:, registration:, **)
                  return unless observation_registration.get.equal?(registration) && registration[:token].get.equal?(registration) && local_events_enabled?

                  projection = native_projection(payload: payload, event: event)
                  return unless projection

                  policy = Legion::Extensions::Agentic::Learning.settings[:outcome_listener]
                  limit = policy[:history_limit]
                  runner = Legion::Extensions::Agentic::Learning::OutcomeListener::Runners::OutcomeListener
                  runner.__send__(:validate_delivery!, limit: limit)
                  id = projection[:message_id]
                  reservation = Object.new
                  pending = observations_in_flight.update do |entries|
                    next entries if entries.key?(id) || entries.size >= limit

                    entries.merge(id => reservation).freeze
                  end
                  reserved = pending[id].equal?(reservation)
                  return unless reserved && observation_registration.get.equal?(registration) && registration[:token].get.equal?(registration)

                  queued = Legion::Dispatch.submit do
                    Legion::Runner.run(runner_class: runner, function: :process_outcome, args: projection, generate_task: false, check_subtask: false)
                  ensure
                    release_observation(id: id, reservation: reservation)
                  end
                rescue IOError, SystemCallError, Concurrent::RejectedExecutionError => e
                  handle_exception(e, level: :warn, operation: :observe_task_outcome)
                ensure
                  release_observation(id: id, reservation: reservation) if reserved && !queued
                end

                def release_observation(id:, reservation:, **)
                  observations_in_flight.update do |entries|
                    entries[id].equal?(reservation) ? entries.except(id).freeze : entries
                  end
                end

                def native_projection(payload:, event:, **)
                  return unless payload.is_a?(Hash) && (payload[:event] || payload['event']).to_s == event

                  runner = Legion::Extensions::Agentic::Learning::OutcomeListener::Runners::OutcomeListener
                  return if private_native_outcome?(payload: payload, runner: runner)

                  fields = event_fields(payload: payload,
                                        fields:  %i[runner_class function status task_id attempt_id event_id message_id
                                                    outcome_code task_reference])
                  return unless native_context?(fields: fields, runner: runner)

                  identity = native_event_identity(fields: fields, event: event)
                  return unless identity

                  source = Legion::Extensions::Agentic::Learning.settings[:outcome_listener][:observer_source]
                  runner.__send__(:validate_observer_source!, source: source)
                  projection = { runner_class: fields[:runner_class].to_s.dup.freeze, function: fields[:function].to_s.dup.freeze,
                                 status: identity[:status], source_agent: source.dup.freeze, message_id: identity[:id] }
                  if fields.key?(:task_reference)
                    reference = native_task_reference(fields: fields, runner: runner)
                    return unless reference

                    projection[:task_reference] = reference
                  end
                  projection[:outcome_code] = fields[:outcome_code] if fields.key?(:outcome_code)
                  observation = runner.__send__(:outcome_observation, payload: projection)
                  projection.merge(observation).freeze if observation
                end

                def private_native_outcome?(payload:, runner:, **)
                  return true if runner.__send__(:private_outcome?, payload)

                  scopes = %w[local private team]
                  [payload, payload[:metadata], payload['metadata'], payload[:context], payload['context']].any? do |row|
                    row.is_a?(Hash) && (row[:incognito] || row['incognito'] ||
                      scopes.include?((row[:access_scope] || row['access_scope']).to_s.strip.downcase))
                  end
                end

                def native_context?(fields:, runner:, **)
                  fields && !fields[:task_id].to_s.strip.empty? && runner.__send__(:valid_task_context?, fields) &&
                    fields[:runner_class].to_s.delete_prefix('::') != runner.to_s
                end

                def native_event_identity(fields:, event:, **)
                  return if fields.key?(:event_id) && fields.key?(:message_id) && fields[:event_id] != fields[:message_id]

                  id = fields[:event_id] || fields[:message_id]
                  format = Legion::Extensions::Agentic::Learning::OutcomeListener::Helpers::Constants::RECEIPT_ID
                  return unless id.is_a?(String) && id.ascii_only? && id.match?(format)

                  status = fields[:status].to_s
                  status = event if status.empty?
                  return unless event == 'task.completed' ? status == event : %w[task.failed task.exception].include?(status)

                  { id: id.dup.freeze, status: status.dup.freeze }
                end

                def native_task_reference(fields:, runner:, **)
                  reference = fields[:task_reference]
                  return unless reference.is_a?(Hash) && reference.keys.map(&:to_s).uniq.sort == %w[attempt_id scope_sha256 task_id]

                  reference = event_fields(payload: reference, fields: %i[task_id attempt_id scope_sha256])
                  reference = runner.__send__(:outcome_task_reference, reference: reference)
                  return unless reference && reference[:task_id].to_s == fields[:task_id].to_s && !reference[:attempt_id].empty?
                  return if fields[:attempt_id] && fields[:attempt_id].to_s != reference[:attempt_id]

                  reference
                end

                def event_fields(payload:, fields:, **)
                  return if fields.any? { |key| payload.key?(key) && payload.key?(key.to_s) && payload[key] != payload[key.to_s] }

                  fields.each_with_object({}) do |key, values|
                    values[key] = payload.key?(key) ? payload[key] : payload[key.to_s] if payload.key?(key) || payload.key?(key.to_s)
                  end
                end
              end

              @outcome_mutex = Mutex.new
              @target_locks = {} # rubocop:disable ThreadSafety/MutableClassInstanceVariable
              @observation_registration = Concurrent::AtomicReference.new
              @observations_in_flight = Concurrent::AtomicReference.new({}.freeze)
              reset!
            end
          end
        end
      end
    end
  end
end
