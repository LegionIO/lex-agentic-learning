# frozen_string_literal: true

require 'legion/extensions/actors/every'
require 'legion/extensions/agentic/learning/settings'

module Legion
  module Extensions
    module Agentic
      module Learning
        module Curiosity
          module Actor
            class Decay < Legion::Extensions::Actors::Every
              # Every sets its cadence only once. Use the same duration for
              # decay until the host replaces this actor.
              def initialize(**)
                @scheduled_seconds = time
                super
              end

              def runner_class
                Legion::Extensions::Agentic::Learning::Curiosity::Runners::Curiosity
              end

              def runner_function
                'decay_wonders'
              end

              # Manual dispatch passes args to the local runner. Its rate is
              # per hour and the timer interval is expressed in seconds.
              def args(**)
                { hours_elapsed: time.fdiv(3600) }
              end

              def time(**)
                return @scheduled_seconds if @scheduled_seconds

                seconds = Legion::Extensions::Agentic::Learning.settings[:curiosity][:decay_interval]
                return seconds if seconds.is_a?(Numeric) && seconds.real? && seconds.finite? && seconds.positive?

                raise ArgumentError, 'curiosity.decay_interval must be a positive finite number of seconds'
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
