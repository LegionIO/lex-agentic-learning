# frozen_string_literal: true

require 'legion/extensions/actors/every'
require 'legion/extensions/agentic/learning/settings'

module Legion
  module Extensions
    module Agentic
      module Learning
        module EpistemicCuriosity
          module Actor
            class Decay < Legion::Extensions::Actors::Every
              def runner_class
                Legion::Extensions::Agentic::Learning::EpistemicCuriosity::Runners::EpistemicCuriosity
              end

              def runner_function
                'decay_gaps'
              end

              def time(**)
                seconds = Legion::Extensions::Agentic::Learning.settings[:epistemic_curiosity][:decay_interval]
                return seconds if seconds.is_a?(Numeric) && seconds.real? && seconds.finite? && seconds.positive?

                raise ArgumentError, 'epistemic_curiosity.decay_interval must be a positive finite number of seconds'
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
