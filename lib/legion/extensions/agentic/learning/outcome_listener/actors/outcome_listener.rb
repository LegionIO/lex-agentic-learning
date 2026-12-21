# frozen_string_literal: true

require 'legion/extensions/actors/subscription'
require 'legion/extensions/agentic/learning/settings'
require 'legion/extensions/agentic/learning/outcome_listener/runners/outcome_listener'

module Legion
  module Extensions
    module Agentic
      module Learning
        module OutcomeListener
          module Actor
            class OutcomeListener < Legion::Extensions::Actors::Subscription
              # A delivery is already a terminal task notification. Starting a second
              # task or checking relationships here would feed completion back into itself.
              use_runner false
              check_subtask false

              def runner_function
                'process_outcome'
              end

              def enabled? # rubocop:disable Legion/Extension/ActorEnabledSideEffects
                Legion::Extensions::Agentic::Learning.settings[:outcome_listener][:enabled] == true && transport_connected?
              rescue IOError, SystemCallError => e
                handle_exception(e, level: :warn, operation: :outcome_listener_enabled)
                false
              end
            end
          end
        end
      end
    end
  end
end
