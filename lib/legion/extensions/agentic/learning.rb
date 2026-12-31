# frozen_string_literal: true

require 'legion/extensions/agentic/learning/version'
require 'legion/extensions/agentic/learning/settings'
require 'legion/extensions/agentic/learning/turn_jobs'
require 'legion/extensions/agentic/learning/plasticity'
require 'legion/extensions/agentic/learning/scaffolding'
require 'legion/extensions/agentic/learning/fermentation'
require 'legion/extensions/agentic/learning/chrysalis'
require 'legion/extensions/agentic/learning/catalyst'
require 'legion/extensions/agentic/learning/curiosity'
require 'legion/extensions/agentic/learning/epistemic_curiosity'
require 'legion/extensions/agentic/learning/habit'
require 'legion/extensions/agentic/learning/hebbian'
require 'legion/extensions/agentic/learning/learning_rate'
require 'legion/extensions/agentic/learning/meta_learning'
require 'legion/extensions/agentic/learning/preference_learning'
require 'legion/extensions/agentic/learning/procedural'
require 'legion/extensions/agentic/learning/anchoring'
require 'legion/extensions/agentic/learning/outcome_listener'

module Legion
  module Extensions
    module Agentic
      module Learning
        extend Legion::Extensions::Core if Legion::Extensions.const_defined? :Core, false

        def self.transport_required? = false
        def self.skills_required? = false
        def self.remote_invocable? = false
        def self.mcp_tools? = false
        def self.mcp_tools_deferred? = false
        def self.sticky_tools? = false
      end
    end
  end
end
