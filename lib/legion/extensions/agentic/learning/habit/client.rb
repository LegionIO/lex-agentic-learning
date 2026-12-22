# frozen_string_literal: true

require 'legion/logging'
require 'legion/extensions/agentic/learning/habit/helpers/constants'
require 'legion/extensions/agentic/learning/habit/helpers/action_sequence'
require 'legion/extensions/agentic/learning/habit/helpers/habit_store'
require 'legion/extensions/agentic/learning/habit/runners/habit'
require 'legion/extensions/agentic/learning/runners/forecast'

module Legion
  module Extensions
    module Agentic
      module Learning
        module Habit
          class Client
            include Legion::Logging::Helper
            include Legion::Extensions::Agentic::Learning::Habit::Runners::Habit
            include Legion::Extensions::Agentic::Learning::Runners::Forecast

            attr_reader :habit_store

            def initialize(habit_store: nil, **)
              @habit_store = habit_store || Legion::Extensions::Agentic::Learning::Habit::Helpers::HabitStore.new
            end
          end
        end
      end
    end
  end
end
