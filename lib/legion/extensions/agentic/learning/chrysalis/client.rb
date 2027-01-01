# frozen_string_literal: true

module Legion
  module Extensions
    module Agentic
      module Learning
        module Chrysalis
          class Client
            include Legion::Extensions::Agentic::Learning::Chrysalis::Runners::CognitiveChrysalis

            attr_reader :engine

            def initialize(**)
              @engine         = Legion::Extensions::Agentic::Learning::Chrysalis::Helpers::MetamorphosisEngine.new
              @default_engine = @engine
            end
          end
        end
      end
    end
  end
end
