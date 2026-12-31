# frozen_string_literal: true

require 'legion/extensions/agentic/learning/turn_jobs'
require 'legion/extensions/definitions' if Gem.loaded_specs.key?('legionio')

module Legion
  module Extensions
    module Agentic
      module Learning
        module Runners
          module Turns
            include Legion::Logging::Helper
            extend self
            extend Legion::Extensions::Agentic::Learning::TurnJobs::Routes

            if Legion::Extensions.const_defined?(:Definitions, false)
              extend Legion::Extensions::Definitions

              definition :interpret,
                         desc:             'Interpret one accepted local turn and report its disposition.',
                         remote_invocable: false,
                         mcp_exposed:      false,
                         inputs:           { operation_id: { type: :string, required: true } },
                         outputs:          {
                           success: { type: :boolean },
                           status:  { type: %i[symbol string], description: 'Standalone or host task status.' }
                         }
            end

            def interpret(operation_id:, **metadata)
              unless valid_reference?(operation_id)
                log.warn('Turn invocation declined reason=invalid_reference')
                return { success: false, status: :stale }
              end

              Legion::Extensions::Agentic::Learning::TurnJobs.interpret(operation_id: operation_id, task_id: metadata[:task_id])
            end

            private

            def valid_reference?(value)
              value.is_a?(String) && value.ascii_only? && value.match?(/\A[0-9a-f]{64}\z/)
            end
          end
        end
      end
    end
  end
end
