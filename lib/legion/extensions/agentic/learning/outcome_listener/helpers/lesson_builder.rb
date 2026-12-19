# frozen_string_literal: true

require 'legion/extensions/agentic/learning/helpers/evidence_settings'

module Legion
  module Extensions
    module Agentic
      module Learning
        module OutcomeListener
          module Helpers
            module LessonBuilder
              module_function

              def build(runner_class:, domain:, success:, function: nil, source_agent: nil, **options)
                policy = options.fetch(:policy) do
                  Legion::Extensions::Agentic::Learning::Helpers::EvidenceSettings.outcome_listener[:outcome_listener]
                end
                {
                  situation:    build_situation(runner_class: runner_class, function: function),
                  outcome:      success ? :success : :failure,
                  evidence:     :technical_execution,
                  lesson:       build_lesson(domain: domain, success: success),
                  domain:       domain,
                  confidence:   success ? policy[:success_confidence] : policy[:failure_confidence],
                  source_agent: source_agent,
                  recorded_at:  Time.now.utc
                }
              end

              def build_situation(runner_class:, function:, **)
                parts = [runner_class.to_s]
                parts << "##{function}" if function
                parts.join
              end

              def build_lesson(domain:, success:, **)
                if success
                  "Task execution in domain '#{domain}' completed without an exception"
                else
                  "Task execution in domain '#{domain}' failed — review for corrective action"
                end
              end
            end
          end
        end
      end
    end
  end
end
