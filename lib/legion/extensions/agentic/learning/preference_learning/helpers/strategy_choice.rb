# frozen_string_literal: true

require 'legion/extensions/agentic/learning/helpers/preference_settings'
require 'legion/extensions/agentic/learning/preference_learning/helpers/constants'
require 'legion/extensions/agentic/learning/preference_learning/helpers/preference_engine'

module Legion
  module Extensions
    module Agentic
      module Learning
        module PreferenceLearning
          module Helpers
            # Replay independent human decisions in order. Neither elapsed time nor
            # technical task completions count as evidence of what a human wants.
            module StrategyChoice
              LABEL = /\A[a-z][a-z0-9_.-]{0,63}\z/
              FIELDS = %i[id task agent_id identity source supersedes action outcome winner loser].freeze

              def self.choose(task:, options:, evidence:, agent_id: nil, identity: nil, **)
                task = label(value: task)
                return abstain(reason: :invalid_task) unless task

                offered = options.map { |item| label(value: item) }.uniq if options.is_a?(Array)
                max_options = Legion::Extensions::Agentic::Learning::PreferenceLearning::Helpers::Constants::MAX_OPTIONS
                return abstain(reason: :invalid_options) unless offered && !offered.include?(nil) && offered.size.between?(1, max_options)

                owner = scope(agent_id: agent_id, identity: identity)
                return abstain(reason: :invalid_scope) unless owner
                return abstain(reason: :invalid_evidence) unless evidence.is_a?(Array)

                policy = Legion::Extensions::Agentic::Learning::Helpers::PreferenceSettings.current
                events = active_events(evidence: evidence, task: task, options: offered, owner: owner, window: policy[:strategy_window])
                ranked = replay(events: events, task: task, options: offered, policy: policy)
                return abstain(reason: :no_evidence, ranked: ranked) if events.empty?

                decision(events: events, ranked: ranked, policy: policy)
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

              def self.replay(events:, task:, options:, policy:, **)
                engine = Legion::Extensions::Agentic::Learning::PreferenceLearning::Helpers::PreferenceEngine.new(policy: policy)
                ids = options.to_h { |name| [name, engine.register_option(label: name, domain: task).fetch(:id)] }
                events.each_value do |winner, loser|
                  engine.decay_all(rate: policy[:decision_decay])
                  if winner && loser
                    engine.record_comparison(winner_id: ids.fetch(winner), loser_id: ids.fetch(loser))
                  else
                    engine.record_feedback(option_id: ids.fetch(winner || loser), outcome: winner ? :accepted : :rejected)
                  end
                end
                ranked = engine.preferences_by_domain(domain: task).map do |option|
                  name = option.fetch(:label)
                  { action: name, score: option[:preference_score].round(6), wins: option[:wins], losses: option[:losses],
                    evidence_ids: events.filter_map { |id, pair| id if pair.include?(name) } }
                end
                ranked.sort_by { |row| [-row[:score], row[:action]] }
              end

              def self.decision(events:, ranked:, policy:, **)
                best, alternative = ranked
                action = best.fetch(:action)
                # A direct rejection invalidates earlier support for that action.
                recent = events.values.reverse.take_while { |winner, loser| winner || loser != action }
                wins = recent.count { |winner, _| winner == action }
                return abstain(reason: :insufficient_support, ranked: ranked, events: events) if wins < policy[:min_wins]

                baseline = [policy[:default_preference], alternative&.fetch(:score).to_f].max
                margin = (best[:score] - baseline).round(6)
                return abstain(reason: :uncertain, ranked: ranked, events: events) if margin < policy[:min_margin]

                confidence = margin.fdiv(policy[:preference_ceiling] - policy[:default_preference]).clamp(0.0, 1.0)
                { status: :chosen, choice: action, reason: :human_preference, confidence: confidence.round(6),
                  ranked: ranked, evidence_ids: events.keys }
              end

              def self.abstain(reason:, ranked: [], events: {}, **)
                { status: :abstained, choice: nil, reason: reason, confidence: 0.0, ranked: ranked, evidence_ids: events.keys }
              end
            end
          end
        end
      end
    end
  end
end
