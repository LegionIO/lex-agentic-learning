# frozen_string_literal: true

require 'legion/json'
require 'legion/json/helper'
require 'legion/logging'
require 'digest/sha2'
require 'legion/extensions/agentic/learning/settings'
require 'legion/extensions/agentic/learning/outcome_listener/helpers/constants'
require 'legion/extensions/agentic/learning/outcome_listener/helpers/domain_extractor'
require 'legion/extensions/agentic/learning/outcome_listener/helpers/lesson_builder'
require 'legion/extensions/agentic/learning/outcome_listener/helpers/listener_state'

module Legion
  module Extensions
    module Agentic
      module Learning
        module OutcomeListener
          module Runners
            module OutcomeListener
              extend self
              include Legion::Logging::Helper
              include Legion::JSON::Helper

              def process_outcome(**payload)
                started = ::Process.clock_gettime(::Process::CLOCK_MONOTONIC)
                statuses = Legion::Extensions::Agentic::Learning::OutcomeListener::Helpers::Constants::TERMINAL_STATUSES
                return skip_outcome(:unrecognized_status) unless statuses.include?(payload[:status].to_s)
                return skip_outcome(:missing_task_context) unless valid_task_context?(payload)

                learning = Legion::Extensions::Agentic::Learning.settings
                listener = learning[:outcome_listener]
                raise ArgumentError, 'outcome_listener must be a hash' unless listener.is_a?(Hash)

                refusal = observation_refusal(payload: payload, learning: learning, listener: listener)
                return skip_outcome(refusal) if refusal

                payload = canonical_payload(payload: payload)

                limit, difficulty, completed, failed = listener.values_at(:history_limit, :default_difficulty, :success_confidence, :failure_confidence)
                validate_delivery!(limit: limit, default_difficulty: difficulty, success_confidence: completed, failure_confidence: failed)
                validate_observer_source!(source: listener[:observer_source])

                log.debug("Outcome received identified=#{!payload[:message_id].to_s.strip.empty?} history_limit=#{limit}")
                diagnostics = {}
                prepared = prepare_observation(payload: payload, observer: listener[:observer_source], diagnostics: diagnostics)
                result, receipt = admit_outcome(payload: payload, limit: limit, default_difficulty: difficulty,
                                                observer: listener[:observer_source], prepared: prepared)
                # Never hold the shared model lock across an Apollo call.
                if result[:skipped] && !receipt
                  log.debug("Outcome skipped reason=#{result[:reason]}")
                  return result
                end

                if result[:success] && learning[:write_to_apollo] == true
                  add_lesson(result: result, payload: payload, confidence: result[:outcome] ? completed : failed,
                             threshold: learning[:min_lesson_severity], receipt: receipt, diagnostics: diagnostics)
                end
                finish_outcome(result: result, receipt: receipt, status: payload[:status], started: started)
              rescue IOError, SystemCallError => e
                handle_exception(e, level: :warn, operation: :outcome_lesson_policy)
                settle_pending(receipt: receipt, result: result, status: payload[:status])
                # Without model settings, leave the delivery unprocessed. A publication failure
                # after model updates must preserve the technical result.
                result || skip_outcome(:settings_unavailable)
              end

              private

              def observation_refusal(payload:, learning:, listener:, **)
                return :disabled if learning[:enabled] == false || listener[:enabled] != true
                return :self_observation if payload[:runner_class].to_s.delete_prefix('::') ==
                                            Legion::Extensions::Agentic::Learning::OutcomeListener::Runners::OutcomeListener.to_s
                return :conflicting_event_identity if payload.key?(:event_id) && payload.key?(:message_id) && payload[:message_id] != payload[:event_id]

                :invalid_observation unless outcome_observation(payload: payload)
              end

              def canonical_payload(payload:, **)
                canonical = payload.key?(:event_id) ? payload.except(:event_id).merge(message_id: payload[:event_id]) : payload.dup
                %i[runner_class function status source_agent message_id].each do |key|
                  canonical[key] = canonical[key].dup.freeze if canonical[key].is_a?(String)
                end
                canonical
              end

              def admit_outcome(payload:, **)
                state = Legion::Extensions::Agentic::Learning::OutcomeListener::Helpers::ListenerState
                state.outcome_mutex.synchronize do
                  current = Legion::Extensions::Agentic::Learning.settings
                  policy = current[:outcome_listener]
                  raise ArgumentError, 'outcome_listener must be a hash' unless policy.is_a?(Hash)
                  next [skip_outcome(:disabled), nil] if current[:enabled] == false || policy[:enabled] != true

                  process_unique_outcome(payload: payload, **)
                end
              end

              def finish_outcome(result:, receipt:, status:, started:, **)
                settle_pending(receipt: receipt, result: result, status: status)
                duration_ms = ((::Process.clock_gettime(::Process::CLOCK_MONOTONIC) - started) * 1000).round(2)
                if result[:skipped]
                  log.info("Outcome lesson redelivered lesson_status=#{result[:lesson_status] || :skipped} duration_ms=#{duration_ms}")
                elsif result[:success]
                  log.info("Outcome learned task_success=#{result[:outcome]} lesson_prepared=#{result[:updates].key?(:lesson)} " \
                           "lesson_status=#{result[:lesson_status] || :skipped} duration_ms=#{duration_ms}")
                else
                  log.warn("Outcome update failed reason=model_update duration_ms=#{duration_ms}")
                end
                result
              end

              def settle_pending(receipt:, result:, status:, **)
                return unless receipt
                return if %i[stored deduplicated superseded].include?(result[:lesson_status])

                state = Legion::Extensions::Agentic::Learning::OutcomeListener::Helpers::ListenerState
                state.outcome_mutex.synchronize { receipt[:pending] = status.to_s.dup.freeze }
              end

              def validate_observer_source!(source:, **)
                return if source.is_a?(String) && source.ascii_only? && source.match?(/\A[A-Za-z0-9][A-Za-z0-9_:.-]{0,127}\z/)

                raise ArgumentError, 'outcome_listener.observer_source must identify a task observer'
              end

              def validate_delivery!(limit:, **fractions)
                raise ArgumentError, 'outcome_listener.history_limit must be an integer from 1 to 1000' unless limit.is_a?(Integer) && limit.between?(1, 1000)

                fractions.each do |key, value|
                  next if value.is_a?(Numeric) && value.real? && value.finite? && value.between?(0.0, 1.0)

                  raise ArgumentError, "outcome_listener.#{key} must be a finite fraction"
                end
              end

              def skip_outcome(reason)
                if reason == :disabled
                  log.debug('Outcome skipped reason=disabled')
                else
                  log.warn("Outcome skipped reason=#{reason}")
                end
                { success: false, skipped: true, reason: reason, outcome: nil }
              end

              def valid_task_context?(payload)
                runner = payload[:runner_class].to_s
                function = payload[:function].to_s
                runner.bytesize <= 256 && runner.ascii_only? && runner.match?(/\A(?:::)?[A-Za-z_]\w*(?:::[A-Za-z_]\w*)*\z/) &&
                  function.ascii_only? && function.match?(/\A[A-Za-z_]\w{0,127}[?!]?\z/)
              end

              def prepare_observation(payload:, observer:, diagnostics:, **)
                observation = outcome_observation(payload: payload)
                return unless observation[:task_reference] && observer_receipt?(payload: payload, source: observer)

                state = Legion::Extensions::Agentic::Learning::OutcomeListener::Helpers::ListenerState
                key = [payload[:source_agent], payload[:message_id]]
                return if state.outcome_mutex.synchronize { state.processed_outcomes.key?(key) }
                return unless local_history_available?
                return if private_outcome?(payload)

                technical = technical_outcome(payload: payload)
                lesson = Legion::Extensions::Agentic::Learning::OutcomeListener::Helpers::LessonBuilder.build(
                  runner_class: payload[:runner_class].to_s, function: payload[:function].to_s, domain: technical[:domain],
                  success: technical[:outcome], source_agent: payload[:source_agent]
                ).except(:recorded_at, :confidence).merge(observation).merge(event_id: payload[:message_id])
                receipt = { lesson_digest: Digest::SHA256.hexdigest(json_dump(lesson)) }
                receipt[:publication] = prepare_publication(lesson: lesson, source: observer, diagnostics: diagnostics, receipt: receipt)
                receipt[:publication_prepared] = receipt[:publication].is_a?(Hash)
                receipt.freeze
              end

              def process_unique_outcome(payload:, limit:, default_difficulty:, observer:, prepared: nil, **)
                history = Legion::Extensions::Agentic::Learning::OutcomeListener::Helpers::ListenerState.processed_outcomes
                history.shift while history.size > limit
                message_id = payload[:message_id].to_s
                return [update_models(payload, default_difficulty: default_difficulty), nil] if message_id.strip.empty?

                source = payload[:source_agent] || payload[:agent_id]
                key = [source.to_s.dup.freeze, message_id.dup.freeze]
                observation = outcome_observation(payload: payload)
                target = observation_target(payload: payload, observation: observation, observer: observer)
                return redelivery(history: history, entry: history.fetch(key), target: target, status: payload[:status].to_s) if history.key?(key)

                result = durable_outcome(payload: payload, prepared: prepared)
                return [result, nil] if result && result[:lesson_status]

                result ||= update_models(payload, default_difficulty: default_difficulty)
                entry = outcome_entry(result: result, target: target, observation: observation, prepared: prepared)
                history[key] = entry
                history.shift if history.size > limit
                [result, target && entry]
              end

              def observation_target(payload:, observation:, observer:, **)
                return unless observation && observer_receipt?(payload: payload, source: observer)

                [payload[:source_agent], payload[:runner_class].to_s.delete_prefix('::'), payload[:function].to_s,
                 observation.dig(:task_reference, :scope_sha256)].map { |value| value&.dup&.freeze }.freeze
              end

              def durable_outcome(payload:, prepared:, **)
                return unless prepared && prepared[:existing]

                result = technical_outcome(payload: payload).merge(success: true, updates: {}, skipped: true, reason: :duplicate_outcome)
                if prepared[:durable_state] == 'accepted' && prepared[:publication]
                  result[:lesson_status] = prepared[:head_event_id] == payload[:message_id] ? :deduplicated : :superseded
                end
                result
              end

              def outcome_entry(result:, target:, observation:, prepared:, **)
                entry = result.slice(:success, :domain, :outcome, :evidence)
                return entry unless target

                entry[:target] = target
                entry[:observation] = observation
                entry.merge!(prepared) if prepared
                entry[:reconciled] = true if prepared && prepared[:existing]
                entry
              end

              # Claim only a failed publication. The original model update stands.
              # Replaying an older failure after recovery would reopen a closed check.
              def redelivery(history:, entry:, target:, status:, **)
                result = entry.slice(:success, :domain, :outcome, :evidence).merge(skipped: true, reason: :duplicate_outcome)
                result[:updates] = {} if entry[:reconciled]
                return [result, nil] unless target && entry[:target] == target && entry[:pending] == status
                return [result, nil] if superseded?(history: history, entry: entry)

                entry.delete(:pending)
                [result, entry]
              end

              def superseded?(history:, entry:, **)
                history.values.reverse_each do |newer|
                  break if newer.equal?(entry)
                  return true if newer[:target] == entry[:target] && newer[:outcome] != entry[:outcome]
                end
                false
              end

              def technical_outcome(payload:, **)
                runner_class_name = payload[:runner_class].to_s
                domain = Legion::Extensions::Agentic::Learning::OutcomeListener::Helpers::DomainExtractor.extract(runner_class_name: runner_class_name)
                success = payload[:status].to_s == Legion::Extensions::Agentic::Learning::OutcomeListener::Helpers::Constants::COMPLETED_STATUS
                { domain: domain, outcome: success, evidence: :technical_execution }
              end

              def update_models(payload, default_difficulty:)
                technical = technical_outcome(payload: payload)
                domain, success = technical.values_at(:domain, :outcome)
                updates = {}
                updates[:meta_learning] = update_meta_learning_model(domain, success)
                updates[:learning_rate] = update_learning_rate_model(domain, success)
                updates[:scaffolding] = update_scaffolding_model(domain, success, payload, default_difficulty: default_difficulty)

                technical.merge(success: updates.values.all? { |update| update.is_a?(Hash) && !update.key?(:error) }, updates: updates)
              end

              def add_lesson(result:, payload:, confidence:, threshold:, receipt:, diagnostics: {}, **)
                return unless threshold.is_a?(Numeric) && threshold.real? && threshold.finite? && threshold.between?(0.0, 1.0)
                return if confidence < threshold

                source = (payload[:source_agent] || payload[:agent_id]).to_s
                return unless source.ascii_only? && source.match?(/\A[A-Za-z0-9][A-Za-z0-9_:.-]{0,127}\z/)
                return if private_outcome?(payload)

                lesson = outcome_lesson(result: result, payload: payload, confidence: confidence, receipt: receipt, source: source)

                result[:updates][:lesson] = lesson unless result[:skipped]
                result[:lesson_status] = :unavailable
                # Standalone GAIA can load only the optional local writer. A
                # reference-only install has the namespace but cannot ingest.
                # Record only capability booleans so an unavailable write can
                # distinguish those states without logging outcome content.
                local_defined = !defined?(Legion::Apollo::Local).nil?
                local_ingest = local_defined && Legion::Apollo::Local.respond_to?(:ingest)
                unless local_ingest
                  log.debug(
                    "Outcome lesson unavailable apollo_local_defined=#{local_defined} " \
                    "apollo_local_ingest=#{local_ingest}"
                  )
                  return
                end

                if receipt
                  publish_tracked_lesson(result: result, payload: payload, receipt: receipt, lesson: lesson, source: source, diagnostics: diagnostics)
                else
                  response = write_apollo_lesson(writer: Legion::Apollo::Local, lesson: lesson, source_agent: source, diagnostics: diagnostics)
                  result[:lesson_status] = lesson_status(response: response)
                end
                return unless result[:lesson_status] == :unacknowledged

                stage = "publication_stage=#{diagnostics[:publication_stage]}"
                reason = " publication_reason=#{diagnostics[:publication_reason]}".delete_suffix(' publication_reason=')
                log.warn("Outcome lesson unacknowledged runner=#{payload[:runner_class]} function=#{payload[:function]} #{stage}#{reason}")
              end

              def outcome_lesson(result:, payload:, confidence:, receipt:, source:)
                lesson = Legion::Extensions::Agentic::Learning::OutcomeListener::Helpers::LessonBuilder.build(
                  runner_class: payload[:runner_class].to_s, function: payload[:function].to_s, domain: result[:domain],
                  success: result[:outcome], source_agent: source, confidence: confidence
                )
                lesson.merge!(receipt[:observation]) if receipt && receipt[:observation]
                lesson
              end

              def publish_tracked_lesson(result:, payload:, receipt:, lesson:, source:, diagnostics: {}, **)
                return unless receipt[:observation][:task_reference] && local_history_available?

                state = Legion::Extensions::Agentic::Learning::OutcomeListener::Helpers::ListenerState
                stale = state.outcome_mutex.synchronize { superseded?(history: state.processed_outcomes, entry: receipt) }
                if stale
                  result[:lesson_status] = :superseded
                  log.warn('Outcome lesson retry superseded')
                  return
                end

                tracked = lesson.except(:recorded_at, :confidence).merge(event_id: payload.fetch(:message_id))
                if receipt.key?(:publication)
                  diagnostics.replace(publication_stage: :prepare, publication_check: :previous_preparation) if diagnostics.empty?
                else
                  receipt[:publication] = prepare_publication(lesson: tracked, source: source, diagnostics: diagnostics, receipt: receipt)
                  receipt[:publication_prepared] = receipt[:publication].is_a?(Hash)
                end
                result[:lesson_status] = :unacknowledged
                return unless receipt[:publication]

                response = write_apollo_lesson(writer: Legion::Apollo::Local, lesson: tracked, source_agent: source,
                                               confidence: lesson[:confidence], publication: receipt[:publication], diagnostics: diagnostics)
                result[:lesson_status] = lesson_status(response: response, tracked: true)
              end

              # Apollo is optional. Before 0.5.21 scoped reads and conditional
              # receipts cannot establish the required publication contract.
              def local_history_available?(**)
                return false unless defined?(Legion::Apollo::Local)

                package = Gem.loaded_specs['legion-apollo']
                package && package.version >= Gem::Version.new('0.5.21') && Legion::Apollo::Local.started?
              end

              def complete_history?(response:, **)
                return false unless response.is_a?(Hash) && response[:success] == true && response[:complete] == true && response[:results].is_a?(Array)

                rows = response[:results]
                return false unless response[:count].is_a?(Integer) && response[:count] == rows.size

                ids = rows.map { |row| row[:id] if row.is_a?(Hash) }
                ids.all? { |id| id.is_a?(Integer) && id.positive? } && ids.each_cons(2).all? { |newer, older| newer > older }
              end

              def prepare_publication(lesson:, source:, diagnostics: {}, receipt: {}, **)
                reference = lesson.fetch(:task_reference)
                runner, function = lesson.fetch(:situation).split('#', 2)
                diagnostics.replace(publication_stage: :prepare)
                response = Legion::Apollo::Local.query_by_tags(
                  tags: [], limit: 1, source_agent: source, source_channel: 'task_outcome', order: :id_desc,
                  scope: { access_scope: 'private', latest: true, inferences: false, owner: :none },
                  publication_target: { runner_class: runner, function: function, scope_sha256: reference[:scope_sha256], event_id: lesson[:event_id] }
                )
                publication_diagnostics(response: response, stage: :prepare, diagnostics: diagnostics)
                diagnostics[:publication_check] = :complete_history
                return false unless complete_history?(response: response) && response.key?(:publication_head) && response.key?(:publication_receipt)

                existing, head = response.values_at(:publication_receipt, :publication_head)
                diagnostics.replace(publication_stage: :receipt_validation, publication_check: :event_task_content)
                return false unless record_publication_receipt(existing: existing, head: head, lesson: lesson, receipt: receipt)

                build_publication(lesson: lesson, existing: existing, head: head, diagnostics: diagnostics)
              rescue IOError, SystemCallError => e
                handle_exception(e, level: :warn, operation: :prepare_outcome_publication)
                false
              end

              def record_publication_receipt(existing:, head:, lesson:, receipt:, **)
                receipt[:existing] = !existing.nil?
                return false unless valid_publication_head?(head: head, lesson: lesson)
                return true unless existing
                return false unless existing.is_a?(Hash) && %w[pending accepted].include?(existing[:state])

                receipt[:durable_state] = existing[:state].dup.freeze
                if existing[:state] == 'accepted'
                  return false unless existing[:knowledge_id].is_a?(Integer) && existing[:knowledge_id].positive? && head
                else
                  return false unless existing[:knowledge_id].nil?
                end
                receipt[:head_event_id] = head[:event_id].dup.freeze if head
                true
              end

              def valid_publication_head?(head:, lesson:, **)
                return true if head.nil?
                return false unless head.is_a?(Hash)

                format = Legion::Extensions::Agentic::Learning::OutcomeListener::Helpers::Constants::RECEIPT_ID
                return false unless head.values_at(:event_id, :content_digest).all? { |value| value.is_a?(String) && value.ascii_only? && value.match?(format) }

                reference = outcome_task_reference(reference: head[:task_reference])
                return false unless reference && reference[:scope_sha256] == lesson[:task_reference][:scope_sha256]
                return true unless head[:event_id] == lesson[:event_id]

                reference == lesson[:task_reference] && head[:content_digest] == Digest::SHA256.hexdigest(json_dump(lesson))
              end

              def build_publication(lesson:, existing:, head:, diagnostics: {}, **)
                reference = lesson.fetch(:task_reference)
                diagnostics.replace(publication_stage: :receipt_validation)
                if existing
                  diagnostics[:publication_check] = :event_task_content
                  return false unless existing.is_a?(Hash) && existing.key?(:predecessor_event_id) &&
                                      existing[:event_id] == lesson[:event_id] && existing[:task_reference] == reference &&
                                      existing[:content_digest] == Digest::SHA256.hexdigest(json_dump(lesson))

                  predecessor = existing[:predecessor_event_id]
                else
                  diagnostics[:publication_check] = :head_shape
                  return false unless head.nil? || head.is_a?(Hash)

                  diagnostics[:publication_check] = :head_identity
                  return false if head && !head[:event_id].is_a?(String)

                  predecessor = head&.[](:event_id)
                end
                format = Legion::Extensions::Agentic::Learning::OutcomeListener::Helpers::Constants::RECEIPT_ID
                diagnostics[:publication_check] = :predecessor_identity
                return false unless predecessor.nil? || (predecessor.is_a?(String) && predecessor.match?(format))

                { event_id: lesson[:event_id], task_reference: reference, predecessor_event_id: predecessor }.freeze
              end

              def publication_diagnostics(response:, stage:, diagnostics:, **)
                diagnostics.replace(publication_stage: stage)
                return unless response.is_a?(Hash)

                reasons = Legion::Extensions::Agentic::Learning::OutcomeListener::Helpers::Constants::PUBLICATION_REASONS
                diagnostics[:publication_reason] = response[:error] if reasons.include?(response[:error])
                diagnostics[:publication_complete] = response[:complete] if [true, false].include?(response[:complete])
                diagnostics[:publication_status] = response[:publication_status] if %i[accepted superseded unresolved].include?(response[:publication_status])
              end

              def lesson_status(response:, tracked: false)
                return :unacknowledged unless response.is_a?(Hash) && response[:success] == true

                if tracked
                  return :unacknowledged unless response[:id].is_a?(Integer) && response[:id].positive?
                  return :unacknowledged unless %i[local deduplicated].include?(response[:mode])
                  return :superseded if response[:publication_status] == :superseded && response[:mode] == :deduplicated
                  return :unacknowledged unless response[:publication_status] == :accepted
                end
                return :deduplicated if response[:mode] == :deduplicated

                response[:id].is_a?(Integer) && response[:id].positive? ? :stored : :unacknowledged
              end

              # TaskOutcomeObserver emits this projection only for a tracked
              # execution. Broader standalone envelopes remain ordinary lessons.
              def observer_receipt?(payload:, source:)
                return false unless payload[:source_agent] == source
                return false unless (payload.keys - Legion::Extensions::Agentic::Learning::OutcomeListener::Helpers::Constants::OBSERVER_FIELDS).empty?

                id = payload[:message_id]
                id.is_a?(String) && id.ascii_only? && id.match?(Legion::Extensions::Agentic::Learning::OutcomeListener::Helpers::Constants::RECEIPT_ID)
              end

              # Keep only bounded identifiers, never result bodies or free text.
              # The first delivery owns this frozen projection across retries.
              def outcome_observation(payload:)
                observation = {}
                if payload.key?(:task_reference)
                  reference = outcome_task_reference(reference: payload[:task_reference])
                  return unless reference

                  observation[:task_reference] = reference
                end
                if payload.key?(:outcome_code)
                  code = payload[:outcome_code]
                  return unless observation[:task_reference] && code.is_a?(String) && code.ascii_only? && code.match?(/\A[a-z][a-z0-9_]{0,63}\z/)

                  observation[:outcome_code] = code.dup.freeze
                end
                observation.freeze
              end

              def outcome_task_reference(reference:)
                return unless reference in { task_id: Integer => id, attempt_id: String => attempt, scope_sha256: String => scope, **nil }
                return unless id.between?(1, 9_223_372_036_854_775_807) && attempt.ascii_only? && attempt.match?(/\A[A-Za-z0-9_.:-]{0,128}\z/)
                return unless scope.ascii_only? && scope.match?(/\A[0-9a-f]{64}\z/)

                { task_id: id, attempt_id: attempt.dup.freeze, scope_sha256: scope.dup.freeze }.freeze
              end

              def private_outcome?(payload)
                # Check the original envelope before reducing it to a technical
                # summary. Otherwise projection would drop the privacy markers.
                # Apollo is optional. Before 0.5.14 the visibility policy was unavailable,
                # so do not pass lessons to an older provider.
                if defined?(Legion::Apollo)
                  return true unless defined?(Legion::Apollo::Helpers::GaiaState.restricted?)
                  return true if Legion::Apollo::Helpers::GaiaState.restricted?(payload: payload)
                end

                [payload, payload[:metadata], payload['metadata'], payload[:context], payload['context']].any? do |layer|
                  next false unless layer.is_a?(Hash)

                  layer[:gaia_private] || layer['gaia_private'] ||
                    [layer[:source_channel], layer['source_channel']].any? { |channel| channel.to_s.strip.casecmp?('gaia') }
                end
              end

              def update_meta_learning_model(domain, success)
                meta = Legion::Extensions::Agentic::Learning::OutcomeListener::Helpers::ListenerState.meta_client
                domain_id = resolve_domain_id(meta, domain)
                meta.record_learning_episode(domain_id: domain_id, success: success)
              rescue IOError, SystemCallError => e
                handle_exception(e, level: :warn, operation: :outcome_meta_learning)
                { error: :meta_learning_failed }
              end

              def update_learning_rate_model(domain, success)
                lr = Legion::Extensions::Agentic::Learning::OutcomeListener::Helpers::ListenerState.learning_rate_client
                lr.record_prediction(correct: success, domain: domain.to_sym)
              rescue IOError, SystemCallError => e
                handle_exception(e, level: :warn, operation: :outcome_learning_rate)
                { error: :learning_rate_failed }
              end

              def update_scaffolding_model(domain, success, payload, default_difficulty:)
                sc = Legion::Extensions::Agentic::Learning::OutcomeListener::Helpers::ListenerState.scaffolding_client
                scaffolds = sc.engine.by_domain(domain: domain)
                return { skipped: true, reason: :no_scaffold } if scaffolds.empty?

                scaffold = scaffolds.first
                difficulty = payload[:complexity].nil? ? default_difficulty : payload[:complexity].to_f
                sc.attempt_scaffolded_task(scaffold_id: scaffold.id, difficulty: difficulty, success: success)
              rescue IOError, SystemCallError => e
                handle_exception(e, level: :warn, operation: :outcome_scaffolding)
                { error: :scaffolding_failed }
              end

              def resolve_domain_id(meta, domain)
                map = Legion::Extensions::Agentic::Learning::OutcomeListener::Helpers::ListenerState.domain_map
                return map[domain] if map.key?(domain)

                result = meta.create_learning_domain(name: domain)
                map[domain] = result[:id] if result[:id]
                result[:id]
              end

              def write_apollo_lesson(writer:, lesson:, source_agent:, confidence: nil, publication: nil, diagnostics: {}, **)
                channel = Legion::Extensions::Agentic::Learning::OutcomeListener::Helpers::Constants::TECHNICAL_CHANNEL if lesson[:event_id]
                diagnostics.replace(publication_stage: :write)
                response = writer.ingest(
                  content:                 json_dump(lesson),
                  tags:                    ['task_outcome', lesson[:domain]].compact,
                  source_agent:            source_agent,
                  source_channel:          channel,
                  scope:                   :local,
                  access_scope:            'private',
                  content_type:            'task_outcome_lesson',
                  knowledge_domain:        'learning',
                  confidence:              confidence,
                  publication:             publication,
                  identity_principal_id:   nil,
                  identity_canonical_name: nil,
                  identity_id:             nil
                )
                publication_diagnostics(response: response, stage: :write, diagnostics: diagnostics)
                diagnostics[:publication_check] = :acknowledgment
                response
              rescue IOError, SystemCallError => e
                handle_exception(e, level: :warn, operation: :outcome_apollo_ingest)
                nil
              end
            end
          end
        end
      end
    end
  end
end
