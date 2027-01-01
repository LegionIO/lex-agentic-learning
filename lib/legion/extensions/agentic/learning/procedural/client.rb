# frozen_string_literal: true

module Legion
  module Extensions
    module Agentic
      module Learning
        module Procedural
          class Client
            include Legion::Extensions::Agentic::Learning::Procedural::Runners::ProceduralLearning

            def initialize(engine: nil)
              @engine = engine || Legion::Extensions::Agentic::Learning::Procedural::Helpers::LearningEngine.new
            end
          end
        end
      end
    end
  end
end
