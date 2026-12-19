# frozen_string_literal: true

require 'forwardable'
require 'legion/extensions/agentic/learning/meta_learning/client'
require 'legion/extensions/agentic/learning/scaffolding/client'
require 'legion/extensions/agentic/learning/learning_rate/client'
require 'legion/extensions/agentic/learning/outcome_listener/helpers/constants'
require 'legion/extensions/agentic/learning/outcome_listener/helpers/domain_extractor'
require 'legion/extensions/agentic/learning/outcome_listener/helpers/lesson_builder'
require 'legion/extensions/agentic/learning/outcome_listener/runners/outcome_listener'

module Legion
  module Extensions
    module Agentic
      module Learning
        module OutcomeListener
          # Module dispatch and standalone clients share the same lock and models.
          class ListenerState
            attr_reader :outcome_mutex, :meta_client, :scaffolding_client, :learning_rate_client, :domain_map, :processed_outcomes

            def initialize(**)
              @outcome_mutex = Mutex.new
              reset!
            end

            def reset!(**)
              @outcome_mutex.synchronize do
                @meta_client = Legion::Extensions::Agentic::Learning::MetaLearning::Client.new
                @scaffolding_client = Legion::Extensions::Agentic::Learning::Scaffolding::Client.new
                @learning_rate_client = Legion::Extensions::Agentic::Learning::LearningRate::Client.new
                @domain_map = {}
                @processed_outcomes = {}
              end
            end
          end

          class Client
            include Legion::Extensions::Agentic::Learning::OutcomeListener::Runners::OutcomeListener
            extend SingleForwardable

            @state = Legion::Extensions::Agentic::Learning::OutcomeListener::ListenerState.new
            def_delegators :@state, :outcome_mutex, :meta_client, :scaffolding_client, :learning_rate_client,
                           :domain_map, :processed_outcomes, :reset!
          end
        end
      end
    end
  end
end
