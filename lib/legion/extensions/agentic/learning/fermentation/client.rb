# frozen_string_literal: true

module Legion
  module Extensions
    module Agentic
      module Learning
        module Fermentation
          class Client
            include Legion::Extensions::Agentic::Learning::Fermentation::Runners::CognitiveFermentation

            def initialize
              @default_engine = Legion::Extensions::Agentic::Learning::Fermentation::Helpers::FermentationEngine.new
            end
          end
        end
      end
    end
  end
end
