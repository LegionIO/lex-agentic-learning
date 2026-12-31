# frozen_string_literal: true

require 'legion/extensions/agentic/learning/meta_learning/client'
require 'legion/extensions/agentic/learning/scaffolding/client'
require 'legion/extensions/agentic/learning/learning_rate/client'

module Legion
  module Extensions
    module Agentic
      module Learning
        module OutcomeListener
          module Helpers
            # The runner and standalone clients share one delivery history. Keep
            # the same lock when replacing the models so a reset cannot race a delivery.
            module ListenerState
              class << self
                attr_reader :outcome_mutex, :meta_client, :scaffolding_client, :learning_rate_client, :domain_map, :processed_outcomes

                def reset!(**)
                  outcome_mutex.synchronize do
                    @meta_client = Legion::Extensions::Agentic::Learning::MetaLearning::Client.new
                    @scaffolding_client = Legion::Extensions::Agentic::Learning::Scaffolding::Client.new
                    @learning_rate_client = Legion::Extensions::Agentic::Learning::LearningRate::Client.new
                    @domain_map = {}
                    @processed_outcomes = {}
                  end
                end

                # Retain per-target locks across model resets so an in-flight
                # publication remains serialized with the next delivery.
                def target_lock(target:, **)
                  outcome_mutex.synchronize { @target_locks[target] ||= Mutex.new }
                end
              end

              @outcome_mutex = Mutex.new
              @target_locks = {} # rubocop:disable ThreadSafety/MutableClassInstanceVariable
              reset!
            end
          end
        end
      end
    end
  end
end
