# frozen_string_literal: true

require 'legion/extensions/actors/every'
require 'legion/extensions/agentic/learning/settings'

module Legion
  module Extensions
    module Agentic
      module Learning
        module Hebbian
          module Actor
            class Decay < Legion::Extensions::Actors::Every
              def runner_class
                Legion::Extensions::Agentic::Learning::Hebbian::Runners::HebbianAssembly
              end

              def runner_function
                'update_hebbian'
              end

              def time(**)
                seconds = Legion::Extensions::Agentic::Learning.settings[:hebbian][:decay_interval]
                return seconds if seconds.is_a?(Numeric) && seconds.real? && seconds.finite? && seconds.positive?

                raise ArgumentError, 'hebbian.decay_interval must be a positive finite number of seconds'
              end

              def run_now?
                false
              end

              def use_runner?
                false
              end

              def check_subtask?
                false
              end

              def generate_task?
                false
              end
            end
          end
        end
      end
    end
  end
end
