# frozen_string_literal: true

require 'digest/sha2'
require 'legion/json'
require 'legion/json/helper'
require 'legion/logging'
require 'legion/extensions/agentic/learning/settings'

module Legion
  module Extensions
    module Agentic
      module Learning
        module OutcomeListener
          module Helpers
            module InitiativeAttempts
              extend Legion::JSON::Helper
              extend Legion::Logging::Helper

              DIGEST = /\A[0-9a-f]{64}\z/
              LABEL = /\A[a-z][a-z0-9_.-]{0,63}\z/
              FIELDS = %i[need_id domain focus approach].freeze
              EXCLUDED = %i[revoked resolved temporary replayed incognito withdrawn quoted forwarded generated internal].freeze
              SOURCES = { 'benefit' => 'human', 'check' => 'verified' }.freeze

              # Project authenticated, ordered receipts without retaining an owner or
              # publishing a lesson. Each replay has its own scope and delivery history.
              def self.replay(scope:, history:, agent_id:, identity:, generation:, **)
                started = ::Process.clock_gettime(::Process::CLOCK_MONOTONIC)
                initiative = Legion::Extensions::Agentic::Learning.settings[:initiative_attempts]
                raise ArgumentError, 'initiative_attempts must be a hash' unless initiative.is_a?(Hash)

                limit, input_limit = initiative.values_at(:report_limit, :input_limit)
                raise ArgumentError, 'initiative_attempts.report_limit must be a positive integer' unless limit.is_a?(Integer) && limit.positive?
                raise ArgumentError, 'initiative_attempts.input_limit must be a positive integer' unless input_limit.is_a?(Integer) && input_limit.positive?

                unless history.is_a?(Array) && history.size <= [input_limit, limit].max
                  log.warn('Initiative replay declined reason=invalid_history')
                  return []
                end

                owner = { agent_id: agent_id, identity: identity, generation: generation }
                unless valid_scope?(scope: scope, owner: owner)
                  log.warn('Initiative replay declined reason=invalid_scope')
                  return []
                end

                log.debug("Initiative replay receipts=#{history.size} report_limit=#{limit}")
                attempts = link_receipts(history: history, owner: owner, scope: scope)
                rows = limit_reports(attempts: attempts, limit: limit)
                unless rows.empty?
                  duration = ((::Process.clock_gettime(::Process::CLOCK_MONOTONIC) - started) * 1000).round(2)
                  log.info("Initiative replay attempts=#{rows.size} checks=#{rows.count { |row| row[:check] }} " \
                           "judgments=#{rows.count { |row| row[:benefit] }} duration_ms=#{duration}")
                end
                rows
              end

              def self.link_receipts(history:, owner:, scope:, **)
                attempts = {}
                seen = {}
                history.each_with_index do |event, index|
                  next unless scoped?(event: event, owner: owner, scope: scope) && !seen[event[:id]]

                  # Replaying an early, uncorrelated receipt after verification cannot
                  # turn it into a newly observed judgment.
                  seen[event[:id]] = true
                  if event[:kind] == 'attempt'
                    next unless valid_attempt?(event: event)

                    attempts[event[:id]] = event.slice(*FIELDS)
                  else
                    attempt = attempts[event[:attempt_id]]
                    next unless attempt && attributable?(event: event, attempt: attempt)

                    # A failed re-check invalidates any benefit attached to an older verified result.
                    attempt.delete(:benefit) if event[:kind] == 'check' && !event[:success]
                    kind = event[:kind] == 'check' ? :check : :benefit
                    attempt[kind] = event.slice(:id, :success).merge(order: index)
                  end
                end
                attempts.values
              end

              # Never trim raw receipts. Self needs prior attempts to prevent duplicate
              # work and a report can arrive long after its verified check. Keep the
              # latest direct judgment even when another topic has many newer reports.
              def self.limit_reports(attempts:, limit:, **)
                return attempts if attempts.size <= limit

                attempts.group_by { |row| row.values_at(:domain, :focus, :approach) }.each_value do |group|
                  reports = group.select { |row| row[:benefit] }
                  next if reports.size <= limit

                  recent = reports.sort_by { |row| row[:benefit][:order] }.last(limit)
                  # A late correction on an earlier attempt cannot make an answered
                  # clarification look pending. Preserve both facts when they differ.
                  (reports - recent).each { |row| row.delete(:benefit) unless row.equal?(group.last) }
                end
                attempts
              end

              def self.valid_scope?(scope:, owner:, **)
                valid_agent?(id: owner[:agent_id]) && digest?(id: owner[:identity]) && digest?(id: owner[:generation]) &&
                  digest?(id: scope) && scope == Digest::SHA256.hexdigest(json_dump(owner.values))
              end

              def self.valid_agent?(id:, **)
                id.is_a?(String) && id.bytesize.between?(1, 512) && id.valid_encoding? &&
                  (id.encoding == Encoding::UTF_8 || id.ascii_only?) && !id.strip.empty? &&
                  !%w[default unknown anonymous].include?(id.strip.downcase)
              end

              def self.digest?(id:, **)
                id.is_a?(String) && id.bytesize == 64 && id.ascii_only? && DIGEST.match?(id)
              end

              def self.scoped?(event:, scope:, owner:, **)
                event.is_a?(Hash) && event[:scope] == scope && digest?(id: event[:id]) && event.values_at(*EXCLUDED).none? &&
                  owner.all? { |key, value| !event.key?(key) || event[key] == value }
              end

              def self.valid_attempt?(event:, **)
                digest?(id: event[:need_id]) && event.values_at(:domain, :focus, :approach).all? do |value|
                  value.is_a?(String) && value.bytesize <= 64 && value.ascii_only? && (LABEL.match?(value) || DIGEST.match?(value))
                end
              end

              def self.attributable?(event:, attempt:, **)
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
end
