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
            end
          end
        end
      end
    end
  end
end
