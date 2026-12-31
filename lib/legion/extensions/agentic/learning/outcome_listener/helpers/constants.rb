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
              PUBLICATION_REASONS = %i[not_started protected_history source_changed storage_error publication_history_unavailable
                                       publication_storage_error publication_predecessor_mismatch publication_predecessor_unavailable
                                       conflicting_publication].freeze
            end
          end
        end
      end
    end
  end
end
