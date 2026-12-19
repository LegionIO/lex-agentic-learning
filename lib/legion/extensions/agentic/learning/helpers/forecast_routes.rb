# frozen_string_literal: true

module Legion
  module Extensions
    module Agentic
      module Learning
        module Helpers
          # Only an authenticated local caller can supply a partnership's history.
          module ForecastRoutes
            def skip_routes(**) = [:forecast_follow_up]
          end
        end
      end
    end
  end
end
