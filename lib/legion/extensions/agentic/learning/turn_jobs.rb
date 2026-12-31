# frozen_string_literal: true

require 'securerandom'
require 'concurrent/atomic/atomic_reference'
require 'legion/extensions/agentic/learning/settings'
require 'legion/logging'

module Legion
  module Extensions
    module Agentic
      module Learning
        # The host supplies the private operation. Only the random reference
        # enters Dispatch and Ingress. Runner owns completion events.
        module TurnJobs
          module Routes
            def skip_routes(**) = [:interpret]
          end

          SUCCESSES = %i[learned interpreted].freeze
          FAILURES = %i[stale deferred unavailable failed cancelled].freeze
          @registry = Concurrent::AtomicReference.new({ generation: Object.new, jobs: {}.freeze }.freeze)

          class << self
            include Legion::Logging::Helper

            def hosted?(**)
              !!host_handle
            end

            def available?(**)
              return false unless registration

              policy = Legion::Extensions::Agentic::Learning.settings[:turn_jobs]
              validate_limits!(policy: policy)
              policy[:max_pending].positive?
            end

            def submit(principal:, operation:, cleanup: nil, conversation_id: nil, exchange_id: nil, **)
              context = { conv_id: identifier(conversation_id), exchange_id: identifier(exchange_id) }.compact.freeze
              return decline(:invalid, **context) unless cleanup.nil? || callback?(cleanup)

              callbacks = Concurrent::AtomicReference.new([operation, cleanup].freeze)
              generation = registry.get[:generation]
              target = registration
              return decline(:unavailable, **context) unless target
              return decline(:invalid, **context) unless worker?(principal) && operation.is_a?(Proc) && callback?(operation)

              policy = Legion::Extensions::Agentic::Learning.settings[:turn_jobs]
              validate_limits!(policy: policy)
              return decline(:unavailable, **context) if policy[:max_pending].zero?

              now = ::Process.clock_gettime(::Process::CLOCK_MONOTONIC)
              expire(now)
              id = SecureRandom.hex(32).freeze
              job = { callbacks: callbacks, queued_at: now, deadline: now + policy[:queue_timeout], target: target,
                      worker: Concurrent::AtomicReference.new, context: context }.freeze
              published = admit(id, job, generation, policy[:max_pending])
              return decline(:cancelled, **context) unless published[:generation].equal?(generation)
              return decline(:full, **context) unless published[:jobs][id].equal?(job)

              log.debug("Turn admitted pending=#{published[:jobs].size} capacity=#{policy[:max_pending]}", **context)
              submitting = true
              accepted = dispatch(id, principal, generation)
              return { success: false, status: :rejected } unless accepted

              { success: true, status: :queued }
            ensure
              cancel(id, callbacks, reason: submitting ? :rejected : nil, **context) if callbacks && !accepted
            end

            def reset!(**)
              retired = registry.get_and_set({ generation: Object.new, jobs: {}.freeze }.freeze)
              log.debug("Turn admission reset pending=#{retired[:jobs].size}")
              failures = []
              retired[:jobs].each_value do |job|
                cancel(nil, job[:callbacks])
              rescue StandardError => e
                failures << e
              end

              # Drain every retired reservation before surfacing the first
              # failure. Otherwise the remaining cleanups are unreachable.
              unless failures.empty?
                failures[1..].each { |failure| handle_exception(failure, level: :warn, operation: :turn_reset_cleanup) }
                raise failures.first
              end

              nil
            end

            def interpret(operation_id:, task_id: nil, **)
              job = registry.get[:jobs][operation_id]
              return decline(:stale, task_id: task_id) unless job && job[:worker].get.equal?(Thread.current)

              pair = job[:callbacks].get_and_set(nil)
              return decline(:stale, task_id: task_id, **job[:context]) unless pair
              return decline(:cancelled, task_id: task_id, **job[:context]) unless current?(operation_id, job)
              return decline(:deferred, reason: :expired, task_id: task_id, **job[:context]) if expired?(job)

              started = true
              execute(operation_id, job, pair.first, task_id)
            ensure
              if pair
                remove(operation_id, job[:callbacks])
                pair.last&.call unless started
              end
            end

            private

            attr_reader :registry

            def identifier(value)
              value.dup.freeze if value.is_a?(String) && value.valid_encoding? && !value.empty?
            end

            def decline(status, reason: status, task_id: nil, **context)
              log.warn("Turn declined reason=#{reason} pending=#{registry.get[:jobs].size}", reason: reason, **context)
              task_receipt(result: { success: false, status: status }, task_id: task_id, reason: reason)
            end

            # Only the host knows whether a task is being tracked. A callback's
            # deferred result can mean a storage failure. Only the queue can
            # identify an expired operation that never started.
            def task_receipt(result:, task_id:, reason:, **)
              return result unless %i[stale cancelled expired ineligible].include?(reason)
              # Wire statuses are honored only by hosts that canonicalize
              # runner outcomes. An older host marks the task completed, so
              # keep the standalone result it can still interpret.
              return result unless defined?(Legion::Runner::Outcome)
              return result unless task_id && defined?(Legion::Context.current_task_context)

              task = Legion::Context.current_task_context
              return result unless task && task[:task_id] == task_id && task[:function].to_s == 'interpret'
              return result unless task[:runner_class] == Legion::Extensions::Agentic::Learning::Runners::Turns.name

              { success: false, status: reason == :cancelled ? 'task.cancelled' : 'task.skipped' }
            end

            def execute(id, job, operation, task_id)
              task_id = nil unless task_id.is_a?(Integer) && task_id.positive?
              started = ::Process.clock_gettime(::Process::CLOCK_MONOTONIC)
              queue_ms = ((started - job[:queued_at]) * 1000).round(2)
              log.info("Turn started task_id=#{task_id || 'untracked'} queue_ms=#{queue_ms}", task_id: task_id, queue_ms: queue_ms, **job[:context])
              # Only explicitly opted-in operations receive this check. It
              # stays local to the worker and never enters the job payload.
              result = if operation.parameters.include?(%i[key current])
                         operation.call(current: -> { current?(id, job) })
                       else
                         operation.call
                       end
              outcome = current?(id, job) ? receipt(result) : { success: false, status: :cancelled }
              reason = outcome[:status] == :deferred && result[:reason] == :ineligible ? :ineligible : outcome[:status]
              task_receipt(result: outcome, task_id: task_id, reason: reason)
            ensure
              duration_ms = ((::Process.clock_gettime(::Process::CLOCK_MONOTONIC) - started) * 1000).round(2)
              status = outcome&.fetch(:status) || :failed
              message = "Turn finished task_id=#{task_id || 'untracked'} status=#{status} duration_ms=#{duration_ms}"
              if outcome && outcome[:success]
                log.info(message, task_id: task_id, status: status, duration_ms: duration_ms, **job[:context])
              else
                log.warn(message, task_id: task_id, status: status, duration_ms: duration_ms, **job[:context])
              end
            end

            # A standalone client loads Learning before the optional engine.
            def host_handle
              Legion::Extensions.extension_handle('lex-agentic-learning') if defined?(Legion::Extensions.extension_handle)
            end

            def registration
              return unless host_handle&.dispatchable?
              return unless defined?(Legion::Dispatch.submit) && defined?(Legion::Ingress.run) && defined?(Legion::Rbac::Principal)
              return unless defined?(Legion::Extensions::Agentic::Learning.runners)

              entry = Legion::Extensions::Agentic::Learning.runners&.fetch(:turns, nil)
              entry if entry&.dig(:class_methods, :interpret) && entry[:runner_module].equal?(Legion::Extensions::Agentic::Learning::Runners::Turns)
            end

            def validate_limits!(policy:)
              raise ArgumentError, 'turn_jobs must be a hash' unless policy.is_a?(Hash)

              capacity, timeout = policy.values_at(:max_pending, :queue_timeout)
              raise ArgumentError, 'turn_jobs.max_pending must be a nonnegative integer' unless capacity.is_a?(Integer) && capacity >= 0
              return if timeout.is_a?(Numeric) && timeout.real? && timeout.finite? && timeout.positive?

              raise ArgumentError, 'turn_jobs.queue_timeout must be positive seconds'
            end

            def worker?(principal)
              principal.is_a?(Legion::Rbac::Principal) && principal.type == :worker && !principal.id.to_s.strip.empty?
            end

            def callback?(operation)
              (operation.is_a?(Proc) || operation.is_a?(Method)) && operation.parameters.none? { |kind, _| %i[req keyreq].include?(kind) }
            end

            def admit(id, job, generation, capacity)
              registry.update do |state|
                jobs = state[:jobs]
                next state unless state[:generation].equal?(generation) && jobs.size < capacity && !jobs.key?(id)

                state.merge(jobs: jobs.merge(id => job).freeze).freeze
              end
            end

            # The queue retains the boot token, worker and ID. It never closes
            # over the private operation, including after a reset.
            def dispatch(id, principal, generation)
              Legion::Dispatch.submit do
                state = registry.get
                next unless state[:generation].equal?(generation)

                job = state[:jobs][id]
                next unless job && job[:worker].compare_and_set(nil, Thread.current)

                begin
                  reason = :unavailable
                  next unless current?(id, job)

                  reason = :expired
                  next if expired?(job)

                  reason = :ingress_denied
                  # The host can track execution independently of the human turn.
                  Legion::Ingress.run(
                    runner_class:  Legion::Extensions::Agentic::Learning::Runners::Turns,
                    function:      'interpret',
                    source:        'lex-agentic-learning',
                    payload:       { args: { operation_id: id } },
                    principal:     principal,
                    generate_task: true,
                    check_subtask: false
                  )
                ensure
                  cancel(id, job[:callbacks], reason: reason, **job[:context])
                end
              end
            end

            def current?(id, job)
              return false unless registry.get[:jobs][id].equal?(job)
              return false unless registration.equal?(job[:target])

              policy = Legion::Extensions::Agentic::Learning.settings[:turn_jobs]
              validate_limits!(policy: policy)
              return false unless policy[:max_pending].positive?

              # Reset can retire this job during the host registration lookup.
              registry.get[:jobs][id].equal?(job)
            end

            def expired?(job)
              ::Process.clock_gettime(::Process::CLOCK_MONOTONIC) >= job[:deadline]
            end

            def expire(now)
              registry.get[:jobs].each do |id, job|
                cancel(id, job[:callbacks], reason: :expired, **job[:context]) if now >= job[:deadline]
              end
            end

            def cancel(id, callbacks, reason: nil, **context)
              pair = callbacks.get_and_set(nil)
              return unless pair

              remove(id, callbacks) if id
              log.warn("Turn not started reason=#{reason} pending=#{registry.get[:jobs].size}", reason: reason, **context) if reason
              pair.last&.call
            end

            def remove(id, callbacks)
              registry.update do |state|
                jobs = state[:jobs]
                next state unless jobs.dig(id, :callbacks).equal?(callbacks)

                state.merge(jobs: jobs.except(id).freeze).freeze
              end
            end

            def receipt(result)
              if result.is_a?(Hash)
                status = result[:status]
                return { success: true, status: status } if result[:success] == true && SUCCESSES.include?(status)
                return { success: false, status: status } if result[:success] == false && FAILURES.include?(status)
              end

              { success: false, status: :failed }
            end
          end
        end
      end
    end
  end
end
