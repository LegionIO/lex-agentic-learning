# frozen_string_literal: true

require 'legion/extensions/actors/every'
require 'legion/extensions/agentic/learning/settings'
require 'legion/extensions/agentic/learning/preference_learning/runners/preference_learning'

module Legion
  module Extensions
    module Agentic
      module Learning
        module PreferenceLearning
          module Actor
            class Decay < Legion::Extensions::Actors::Every
              def runner_class
                Legion::Extensions::Agentic::Learning::PreferenceLearning::Runners::PreferenceLearning
              end

              def runner_function
                'update_preference_learning'
              end

              def time
                interval = Legion::Extensions::Agentic::Learning.settings[:preference_learning][:decay_interval]
                unless interval.is_a?(Numeric) && interval.real? && interval.finite? && interval.positive?
                  raise ArgumentError, 'preference_learning.decay_interval must be a positive number of seconds'
                end

                interval
              end

              # Decay only updates this process's preference scores. It has no
              # downstream task or relationship to dispatch.
              def use_runner?
                false
              end

              def check_subtask?
                false
              end
            end
          end
        end
      end
    end
  end
end
