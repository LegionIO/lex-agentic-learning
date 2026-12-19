# frozen_string_literal: true

require 'legion/json'
require 'legion/json/helper'
require 'legion/logging'
require 'legion/settings'
require 'legion/settings/helper'
require 'legion/settings/deep_merge'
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
              include Legion::Settings::Helper
              include Legion::JSON::Helper

              # Both the subscription and the standalone client use this gem's settings.
              def segments(**)
                %i[agentic learning]
              end

              # Existing clients pass a task envelope. Runner dispatch supplies its fields as keywords.
              def process_outcome(payload = {}, **options)
                payload = payload.merge(options)
                statuses = Legion::Extensions::Agentic::Learning::OutcomeListener::Helpers::Constants::TERMINAL_STATUSES
                return skip_outcome(:unrecognized_status) unless statuses.include?(payload[:status].to_s)
                return skip_outcome(:missing_task_context) unless valid_task_context?(payload)

                result = Legion::Extensions::Agentic::Learning::OutcomeListener::Helpers::ListenerState.outcome_mutex.synchronize do
                  process_unique_outcome(payload)
                end
                # Never hold the shared model lock across an Apollo call.
                add_lesson(result, payload) if result[:success] && !result[:skipped]
                result
              end

              private

              def skip_outcome(reason)
                { success: false, skipped: true, reason: reason, outcome: nil }
              end

              def valid_task_context?(payload)
                runner = payload[:runner_class].to_s
                function = payload[:function].to_s
                runner.bytesize <= 256 && runner.ascii_only? && runner.match?(/\A(?:::)?[A-Za-z_]\w*(?:::[A-Za-z_]\w*)*\z/) &&
                  function.ascii_only? && function.match?(/\A[A-Za-z_]\w{0,127}[?!]?\z/)
              end

              def process_unique_outcome(payload)
                message_id = payload[:message_id].to_s
                return update_models(payload) if message_id.strip.empty?

                source = payload[:source_agent] || payload[:agent_id]
                key = [source.to_s.dup.freeze, message_id.dup.freeze]
                history = Legion::Extensions::Agentic::Learning::OutcomeListener::Helpers::ListenerState.processed_outcomes
                return history[key].merge(skipped: true, reason: :duplicate_outcome) if history.key?(key)

                result = update_models(payload)
                history[key] = result.slice(:success, :domain, :outcome, :evidence)
                history.shift if history.size > Legion::Extensions::Agentic::Learning::OutcomeListener::Helpers::Constants::MAX_OUTCOME_HISTORY
                result
              end

              def update_models(payload)
                runner_class_name = payload[:runner_class].to_s
                status = payload[:status].to_s
                domain = Legion::Extensions::Agentic::Learning::OutcomeListener::Helpers::DomainExtractor.extract(runner_class_name: runner_class_name)
                success = status == Legion::Extensions::Agentic::Learning::OutcomeListener::Helpers::Constants::COMPLETED_STATUS
                updates = {}
                updates[:meta_learning] = update_meta_learning_model(domain, success)
                updates[:learning_rate] = update_learning_rate_model(domain, success)
                updates[:scaffolding] = update_scaffolding_model(domain, success, payload)

                log.debug "[outcome_listener] domain=#{domain} success=#{success} updates=#{updates.keys}"
                { success: updates.values.all? { |update| update.is_a?(Hash) && !update.key?(:error) },
                  domain: domain, outcome: success, evidence: :technical_execution, updates: updates }
              end

              def add_lesson(result, payload)
                # Standalone clients can run before the host has merged extension defaults.
                policy = Legion::Settings::DeepMerge.merge_defaults(
                  defaults: Legion::Extensions::Agentic::Learning.default_settings, settings: settings
                )
                return unless policy[:write_to_apollo] == true

                threshold = policy[:min_lesson_severity]
                return unless threshold.is_a?(Numeric) && (0.0..1.0).cover?(threshold)

                source = (payload[:source_agent] || payload[:agent_id]).to_s
                return unless source.ascii_only? && source.match?(/\A[A-Za-z0-9][A-Za-z0-9_:.-]{0,127}\z/)
                return if private_outcome?(payload)

                lesson = Legion::Extensions::Agentic::Learning::OutcomeListener::Helpers::LessonBuilder.build(
                  runner_class: payload[:runner_class].to_s, function: payload[:function].to_s, domain: result[:domain],
                  success: result[:outcome], source_agent: source
                )
                return if lesson[:confidence] < threshold

                result[:updates][:lesson] = lesson
                # Standalone GAIA can load only the optional local writer. A
                # reference-only install has the namespace but cannot ingest.
                return unless defined?(Legion::Apollo::Local) && Legion::Apollo::Local.respond_to?(:ingest)

                write_apollo_lesson(writer: Legion::Apollo::Local, lesson: lesson, source_agent: source)
              rescue IOError, SystemCallError => e
                error = IOError.new('Unable to read lesson policy')
                frames = e.backtrace_locations || caller_locations(0, 8)
                error.set_backtrace(frames.first(8).map { |frame| "#{File.basename(frame.path)}:#{frame.lineno}:in '#{frame.base_label}'" })
                handle_exception(error, level: :warn, operation: :outcome_lesson_policy, source_class: e.class.name)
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
                error = IOError.new('Unable to update task model')
                frames = e.backtrace_locations || caller_locations(0, 8)
                error.set_backtrace(frames.first(8).map { |frame| "#{File.basename(frame.path)}:#{frame.lineno}:in '#{frame.base_label}'" })
                handle_exception(error, level: :warn, operation: :outcome_meta_learning, source_class: e.class.name)
                { error: :meta_learning_failed }
              end

              def update_learning_rate_model(domain, success)
                lr = Legion::Extensions::Agentic::Learning::OutcomeListener::Helpers::ListenerState.learning_rate_client
                lr.record_prediction(correct: success, domain: domain.to_sym)
              rescue IOError, SystemCallError => e
                error = IOError.new('Unable to update task model')
                frames = e.backtrace_locations || caller_locations(0, 8)
                error.set_backtrace(frames.first(8).map { |frame| "#{File.basename(frame.path)}:#{frame.lineno}:in '#{frame.base_label}'" })
                handle_exception(error, level: :warn, operation: :outcome_learning_rate, source_class: e.class.name)
                { error: :learning_rate_failed }
              end

              def update_scaffolding_model(domain, success, payload)
                sc = Legion::Extensions::Agentic::Learning::OutcomeListener::Helpers::ListenerState.scaffolding_client
                scaffolds = sc.engine.by_domain(domain: domain)
                return { skipped: true, reason: :no_scaffold } if scaffolds.empty?

                scaffold = scaffolds.first
                difficulty = payload[:complexity]&.to_f || Legion::Extensions::Agentic::Learning::OutcomeListener::Helpers::Constants::DEFAULT_DIFFICULTY
                sc.attempt_scaffolded_task(scaffold_id: scaffold.id, difficulty: difficulty, success: success)
              rescue IOError, SystemCallError => e
                error = IOError.new('Unable to update task model')
                frames = e.backtrace_locations || caller_locations(0, 8)
                error.set_backtrace(frames.first(8).map { |frame| "#{File.basename(frame.path)}:#{frame.lineno}:in '#{frame.base_label}'" })
                handle_exception(error, level: :warn, operation: :outcome_scaffolding, source_class: e.class.name)
                { error: :scaffolding_failed }
              end

              def resolve_domain_id(meta, domain)
                map = Legion::Extensions::Agentic::Learning::OutcomeListener::Helpers::ListenerState.domain_map
                return map[domain] if map.key?(domain)

                result = meta.create_learning_domain(name: domain)
                map[domain] = result[:id] if result[:id]
                result[:id]
              end

              def write_apollo_lesson(writer:, lesson:, source_agent:)
                writer.ingest(
                  content:                 json_dump(lesson),
                  tags:                    ['task_outcome', lesson[:domain]].compact,
                  source_agent:            source_agent,
                  scope:                   :local,
                  access_scope:            'private',
                  content_type:            'task_outcome_lesson',
                  knowledge_domain:        'learning',
                  identity_principal_id:   nil,
                  identity_canonical_name: nil,
                  identity_id:             nil
                )
              rescue IOError, SystemCallError => e
                error = IOError.new('Unable to store local lesson')
                frames = e.backtrace_locations || caller_locations(0, 8)
                error.set_backtrace(frames.first(8).map { |frame| "#{File.basename(frame.path)}:#{frame.lineno}:in '#{frame.base_label}'" })
                handle_exception(error, level: :warn, operation: :outcome_apollo_ingest, source_class: e.class.name)
              end
            end
          end
        end
      end
    end
  end
end
