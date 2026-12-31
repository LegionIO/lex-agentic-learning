# frozen_string_literal: true

require 'legion/extensions/agentic/learning/settings'
require 'legion/extensions/agentic/learning/preference_learning/helpers/scoring'
require 'legion/logging'

module Legion
  module Extensions
    module Agentic
      module Learning
        module PreferenceLearning
          module Helpers
            # Replay independent human decisions in order. Neither elapsed time nor
            # technical task completions count as evidence of what a human wants.
            module StrategyChoice
              extend Legion::Logging::Helper

              LABEL = /\A[a-z][a-z0-9_.-]{0,63}\z/
              FIELDS = %i[id task agent_id identity source supersedes action outcome winner loser].freeze

              def self.choose(task:, options:, evidence:, agent_id: nil, identity: nil, **)
                started = ::Process.clock_gettime(::Process::CLOCK_MONOTONIC)
                task = label(value: task)
                return abstain(reason: :invalid_task) unless task

                preferences = Legion::Extensions::Agentic::Learning.settings[:preference_learning].dup.freeze
                Legion::Extensions::Agentic::Learning::PreferenceLearning::Helpers::Scoring.validate!(values: preferences)
                offered = option_labels(options: options, limit: preferences[:max_options])
                return abstain(reason: :invalid_options) if offered.empty?

                owner = scope(agent_id: agent_id, identity: identity)
                return abstain(reason: :invalid_scope) unless owner
                return abstain(reason: :invalid_evidence) unless evidence.is_a?(Array)

                events = active_events(evidence: evidence, task: task, options: offered, owner: owner, window: preferences[:strategy_window])
                log.debug("Strategy input options=#{offered.size} evidence=#{evidence.size} eligible=#{events.size}")
                ranked = replay(events: events, options: offered, neutral: preferences[:default_preference], rate: preferences[:decision_decay],
                                boost: preferences[:win_boost], penalty: preferences[:loss_penalty],
                                bounds: preferences[:preference_floor]..preferences[:preference_ceiling])
                return abstain(reason: :no_evidence, ranked: ranked) if events.empty?

                result = decision(events: events, ranked: ranked, neutral: preferences[:default_preference], ceiling: preferences[:preference_ceiling],
                                  min_wins: preferences[:min_wins], min_margin: preferences[:min_margin])
                if result[:choice]
                  elapsed = ((::Process.clock_gettime(::Process::CLOCK_MONOTONIC) - started) * 1000).round(2)
                  log.info("Strategy chosen support=#{events.size} confidence=#{result[:confidence]} duration_ms=#{elapsed}")
                end
                result
              end

              def self.option_labels(options:, limit:, **)
                return [] unless options.is_a?(Array)

                unique = {}
                options.each do |item|
                  name = label(value: item)
                  return [] unless name

                  unique[name] = true
                  return [] if unique.size > limit
                end
                unique.keys
              end

              def self.label(value:, **)
                return unless value.is_a?(String) || value.is_a?(Symbol)

                text = value.to_s
                text.dup.freeze if text.ascii_only? && LABEL.match?(text)
              end

              def self.identifier(value:, **)
                return unless value.is_a?(String) || value.is_a?(Symbol) || value.is_a?(Integer)

                text = value.to_s
                text.dup.freeze if text.bytesize <= 256 && text.valid_encoding? && !text.strip.empty?
              end

              def self.scope(agent_id:, identity:, **)
                return {} if agent_id.nil? && identity.nil?

                agent = identifier(value: agent_id)
                principal = identifier(value: identity)
                { agent_id: agent, identity: principal } if agent && principal
              end

              # Unmarked events must have been pre-scoped by the caller. When
              # either owner is supplied, both must match on every observation.
              def self.relevant?(event:, task:, owner:, **)
                return false unless label(value: event[:task]) == task
                return false if event.key?(:source) && !%w[explicit human].include?(event[:source].to_s)
                return event[:agent_id].nil? && event[:identity].nil? if owner.empty?

                identifier(value: event[:agent_id]) == owner[:agent_id] && identifier(value: event[:identity]) == owner[:identity]
              end

              # One immutable ID per receipt. A correction has its own ID and
              # replaces an active event in this task. Re-delivery cannot revive it.
              def self.active_events(evidence:, task:, options:, owner:, window:, **)
                seen = {}
                active = {}
                evidence.each do |raw|
                  next unless raw.is_a?(Hash)

                  # Admit known string or symbol keys without interning arbitrary input.
                  event = raw.transform_keys { |key| FIELDS.find { |field| field == key || field.to_s == key } || key }
                  next unless event.size == raw.size && relevant?(event: event, task: task, owner: owner)

                  id = identifier(value: event[:id])
                  next unless id && !seen.key?(id)

                  pair = preference(event: event, options: options)
                  next unless pair

                  seen[id] = true
                  previous = event[:supersedes]
                  next unless previous.nil? || active.delete(identifier(value: previous))

                  active[id] = pair
                  active.shift if active.size > window
                end
                active
              end

              # [winner, loser]. A missing side means a single action was rated.
              def self.preference(event:, options:, **)
                if event[:winner] || event[:loser]
                  return if event[:action] || event[:outcome]

                  winner = label(value: event[:winner])
                  loser = label(value: event[:loser])
                  return unless winner != loser && options.include?(winner) && options.include?(loser)

                  return [winner, loser]
                end

                action = label(value: event[:action])
                return unless options.include?(action)

                case event[:outcome].to_s
                when 'accepted' then [action, nil]
                when 'rejected' then [nil, action]
                end
              end

              def self.replay(events:, options:, neutral:, rate:, boost:, penalty:, bounds:, **)
                scoring = Legion::Extensions::Agentic::Learning::PreferenceLearning::Helpers::Scoring
                ranked = options.map do |name|
                  score = neutral
                  wins = losses = 0
                  ids = []
                  events.each do |id, (winner, loser)|
                    score = scoring.decay(score: score, neutral: neutral, rate: rate, bounds: bounds)
                    next unless name == winner || name == loser

                    ids << id
                    if name == winner
                      wins += 1
                      score = scoring.adjust(score: score, change: boost, bounds: bounds)
                    else
                      losses += 1
                      score = scoring.adjust(score: score, change: -penalty, bounds: bounds)
                    end
                  end
                  { action: name, score: score.round(6), wins: wins, losses: losses, evidence_ids: ids }
                end
                ranked.sort_by { |row| [-row[:score], row[:action]] }
              end

              def self.decision(events:, ranked:, neutral:, ceiling:, min_wins:, min_margin:, **)
                best, alternative = ranked
                action = best.fetch(:action)
                # A direct rejection invalidates earlier support for that action.
                recent = events.values.reverse.take_while { |winner, loser| winner || loser != action }
                wins = recent.count { |winner, _| winner == action }
                return abstain(reason: :insufficient_support, ranked: ranked, events: events) if wins < min_wins

                baseline = [neutral, alternative&.fetch(:score).to_f].max
                margin = (best[:score] - baseline).round(6)
                return abstain(reason: :uncertain, ranked: ranked, events: events) if margin < min_margin

                confidence = margin.fdiv(ceiling - neutral).clamp(0.0, 1.0)
                { status: :chosen, choice: action, reason: :human_preference, confidence: confidence.round(6),
                  ranked: ranked, evidence_ids: events.keys }
              end

              def self.abstain(reason:, ranked: [], events: {}, **)
                case reason
                when :invalid_task, :invalid_options, :invalid_scope, :invalid_evidence
                  log.warn("Strategy declined reason=#{reason}")
                when :no_evidence, :insufficient_support, :uncertain
                  log.debug("Strategy abstained reason=#{reason} evidence=#{events.size}")
                end
                { status: :abstained, choice: nil, reason: reason, confidence: 0.0, ranked: ranked, evidence_ids: events.keys }
              end
            end
          end
        end
      end
    end
  end
end
