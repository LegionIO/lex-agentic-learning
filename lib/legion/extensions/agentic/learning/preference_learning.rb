# frozen_string_literal: true

require 'legion/extensions/agentic/learning/preference_learning/version'
require 'legion/extensions/agentic/learning/preference_learning/helpers/constants'
require 'legion/extensions/agentic/learning/preference_learning/helpers/option'
require 'legion/extensions/agentic/learning/preference_learning/helpers/preference_engine'
require 'legion/extensions/agentic/learning/preference_learning/helpers/strategy_choice'
require 'legion/extensions/agentic/learning/preference_learning/runners/preference_learning'
require 'legion/extensions/agentic/learning/preference_learning/client'

module Legion
  module Extensions
    module Agentic
      module Learning
        module PreferenceLearning
          # A read-only decision. The caller owns the evidence, relationship and lifecycle.
          def self.choose_strategy(task:, options:, evidence:, agent_id: nil, identity: nil, **)
            Legion::Extensions::Agentic::Learning::PreferenceLearning::Helpers::StrategyChoice.new(
              task: task, options: options, agent_id: agent_id, identity: identity
            ).choose(evidence: evidence)
          end
        end
      end
    end
  end
end
