# frozen_string_literal: true

module Legion
  module Extensions
    module Agentic
      module Learning
        module OutcomeListener
          module Helpers
            module Constants
              COMPLETED_STATUS = 'task.completed'
              FAILED_STATUS = 'task.failed'
              EXCEPTION_STATUS = 'task.exception'
              TERMINAL_STATUSES = [COMPLETED_STATUS, FAILED_STATUS, EXCEPTION_STATUS].freeze
              TECHNICAL_CHANNEL = 'task_outcome'
              RECEIPT_ID = /\A[0-9a-f]{64}\z/
              OBSERVER_FIELDS = %i[runner_class function status source_agent message_id outcome_code task_reference].freeze
            end
          end
        end
      end
    end
  end
end
