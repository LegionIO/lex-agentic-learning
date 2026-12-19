# frozen_string_literal: true

require 'forwardable'
require 'legion/extensions/agentic/learning/outcome_listener/helpers/listener_state'
require 'legion/extensions/agentic/learning/outcome_listener/runners/outcome_listener'

module Legion
  module Extensions
    module Agentic
      module Learning
        module OutcomeListener
          class Client
            include Legion::Extensions::Agentic::Learning::OutcomeListener::Runners::OutcomeListener
            extend SingleForwardable

            def_delegators Legion::Extensions::Agentic::Learning::OutcomeListener::Helpers::ListenerState,
                           :outcome_mutex, :meta_client, :scaffolding_client, :learning_rate_client, :domain_map, :processed_outcomes, :reset!
          end
        end
      end
    end
  end
end
