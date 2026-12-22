# frozen_string_literal: true

require 'legion/logging'
require 'legion/extensions/agentic/learning/meta_learning/helpers/constants'
require 'legion/extensions/agentic/learning/meta_learning/helpers/learning_domain'
require 'legion/extensions/agentic/learning/meta_learning/helpers/strategy'
require 'legion/extensions/agentic/learning/meta_learning/helpers/meta_learning_engine'
require 'legion/extensions/agentic/learning/meta_learning/runners/meta_learning'

module Legion
  module Extensions
    module Agentic
      module Learning
        module MetaLearning
          class Client
            include Legion::Logging::Helper
            include Legion::Extensions::Agentic::Learning::MetaLearning::Runners::MetaLearning

            private

            def engine
              @engine ||= Legion::Extensions::Agentic::Learning::MetaLearning::Helpers::MetaLearningEngine.new
            end
          end
        end
      end
    end
  end
end
