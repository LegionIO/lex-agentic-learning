# frozen_string_literal: true

require 'concurrent/atomic/atomic_reference'
require 'legion/extensions/actors/once'
require 'legion/extensions/agentic/learning/outcome_listener/helpers/listener_state'
require 'legion/extensions/agentic/learning/outcome_listener/runners/outcome_listener'

module Legion
  module Extensions
    module Agentic
      module Learning
        module OutcomeListener
          module Actor
            class OutcomeObserver < Legion::Extensions::Actors::Once
              use_runner false
              generate_task false
              check_subtask false
              remote_invocable false

              def initialize(**)
                @registration = Concurrent::AtomicReference.new
                super
              end

              def runner_class = self.class
              def runner_function = :action
              def args = {}

              # Only native settings and optional constants; subscription effects belong to action.
              def enabled? # rubocop:disable Legion/Extension/ActorEnabledSideEffects
                learning = Legion::Extensions::Agentic::Learning.settings
                return false if learning.key?(:enabled) && ![true, false].include?(learning[:enabled])

                policy = learning[:outcome_listener]
                if learning[:enabled] != false && policy.is_a?(Hash) && policy[:enabled] == true && policy[:local_events_enabled] == true &&
                   defined?(Legion::Events) && defined?(Legion::Dispatch) && defined?(Legion::Runner)
                  true
                else
                  false
                end
              rescue IOError, SystemCallError => e
                handle_exception(e, level: :warn, operation: :outcome_observer_enabled)
                false
              end

              def action(**)
                return unless enabled?

                Legion::Extensions::Agentic::Learning::OutcomeListener::Helpers::ListenerState.start_observing!(registration: @registration)
              end

              def cancel(**)
                @registration.get_and_set(false)
                Legion::Extensions::Agentic::Learning::OutcomeListener::Helpers::ListenerState.stop_observing!(registration: @registration)
              ensure
                super
              end
            end
          end
        end
      end
    end
  end
end
