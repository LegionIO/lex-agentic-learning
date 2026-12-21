# frozen_string_literal: true

require 'legion/logging'
require 'legion/extensions/agentic/learning/learning_rate/helpers/constants'
require 'legion/extensions/agentic/learning/learning_rate/helpers/rate_model'
require 'legion/extensions/agentic/learning/learning_rate/runners/learning_rate'

module Legion
  module Extensions
    module Agentic
      module Learning
        module LearningRate
          class Client
            include Legion::Logging::Helper
            include Legion::Extensions::Agentic::Learning::LearningRate::Runners::LearningRate

            attr_reader :rate_model

            def initialize(rate_model: nil, **)
              @rate_model = rate_model || Legion::Extensions::Agentic::Learning::LearningRate::Helpers::RateModel.new
            end
          end
        end
      end
    end
  end
end
