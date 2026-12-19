# frozen_string_literal: true

require 'digest/sha2'
require 'legion/json'
require 'legion/json/helper'

module Legion
  module Extensions
    module Agentic
      module Learning
        module OutcomeListener
          # Pure replay of already authenticated, chronological private work.
          # Never dispatches a task, updates the shared models or publishes a lesson.
          def self.initiative_attempts(scope:, history:, agent_id:, identity:, generation:, **)
            Legion::Extensions::Agentic::Learning::OutcomeListener::InitiativeAttempts.new(
              agent_id: agent_id, identity: identity, generation: generation
            ).replay(scope: scope, history: history)
          end

          class InitiativeAttempts
            include Legion::JSON::Helper

            LIMIT = 128
            DIGEST = /\A[0-9a-f]{64}\z/
            LABEL = /\A[a-z][a-z0-9_.-]{0,63}\z/
            FIELDS = %i[need_id domain focus approach].freeze
            EXCLUDED = %i[revoked resolved temporary replayed incognito withdrawn quoted forwarded generated internal].freeze
            SOURCES = { 'benefit' => 'human', 'check' => 'verified' }.freeze

            def initialize(agent_id:, identity:, generation:, **)
              return unless valid_agent?(agent_id) && digest?(identity) && digest?(generation)

              @owner = { agent_id: agent_id, identity: identity, generation: generation }
              @scope = Digest::SHA256.hexdigest(json_dump(@owner.values))
            end

            def replay(scope:, history:, **)
              return [] unless @scope && scope == @scope && history.is_a?(Array) && history.size <= LIMIT

              attempts = {}
              seen = {}
              history.each_with_index do |event, index|
                next unless scoped?(event) && !seen[event[:id]]

                # Replaying an early, uncorrelated receipt after verification cannot
                # turn it into a newly observed judgment.
                seen[event[:id]] = true
                if event[:kind] == 'attempt'
                  next unless valid_attempt?(event)

                  attempts[event[:id]] = event.slice(*FIELDS)
                else
                  attempt = attempts[event[:attempt_id]]
                  next unless attempt && attributable?(event, attempt)

                  # A failed re-check invalidates any benefit attached to an older verified result.
                  attempt.delete(:benefit) if event[:kind] == 'check' && !event[:success]
                  kind = event[:kind] == 'check' ? :check : :benefit
                  attempt[kind] = event.slice(:id, :success).merge(order: index)
                end
              end
              attempts.values
            end

            private

            def valid_agent?(id)
              id.is_a?(String) && id.bytesize.between?(1, 512) && id.valid_encoding? &&
                (id.encoding == Encoding::UTF_8 || id.ascii_only?) && !id.strip.empty? &&
                !%w[default unknown anonymous].include?(id.strip.downcase)
            end

            def digest?(id)
              id.is_a?(String) && id.bytesize == 64 && id.ascii_only? && DIGEST.match?(id)
            end

            def scoped?(event)
              event.is_a?(Hash) && event[:scope] == @scope && digest?(event[:id]) && event.values_at(*EXCLUDED).none? &&
                @owner.all? { |key, value| !event.key?(key) || event[key] == value }
            end

            def valid_attempt?(event)
              digest?(event[:need_id]) && event.values_at(:domain, :focus, :approach).all? do |value|
                value.is_a?(String) && value.bytesize <= 64 && value.ascii_only? && (LABEL.match?(value) || DIGEST.match?(value))
              end
            end

            def attributable?(event, attempt)
              source = SOURCES[event[:kind]]
              return false unless source && source == event[:source] && [true, false].include?(event[:success])
              return false unless event.fetch(:verified, true) == true
              return false if event[:kind] == 'benefit' && !attempt.dig(:check, :success)

              FIELDS.all? { |key| !event.key?(key) || event[key] == attempt[key] }
            end
          end
        end
      end
    end
  end
end
