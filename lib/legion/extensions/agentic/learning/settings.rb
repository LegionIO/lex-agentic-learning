# frozen_string_literal: true

module Legion
  module Extensions
    module Agentic
      module Learning
        def self.default_settings(**)
          { write_to_apollo: true, min_lesson_severity: 0.3 }
        end
      end
    end
  end
end
