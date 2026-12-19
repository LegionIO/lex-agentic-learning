# frozen_string_literal: true

require 'legion/extensions/agentic/learning/preference_learning/helpers/constants'
require 'legion/extensions/agentic/learning/preference_learning/helpers/option'
require 'legion/extensions/agentic/learning/preference_learning/helpers/preference_engine'

module Legion
  module Extensions
    module Agentic
      module Learning
        module PreferenceLearning
          module Helpers
            # Replay independent human decisions in order. Neither elapsed time nor
            # technical task completions count as evidence of what a human wants.
            class StrategyChoice
              LABEL = /\A[a-z][a-z0-9_.-]{0,63}\z/
              FIELDS = %i[id task agent_id identity source supersedes action outcome winner loser].freeze
              WINDOW = 32
              MIN_WINS = 2
              MIN_MARGIN = 0.08

              def initialize(task:, options:, agent_id: nil, identity: nil, **)
                @task = label(task)
                @options = options.map { |item| label(item) }.uniq if options.is_a?(Array)
                @agent_id = agent_id
                @identity = identity
              end

              def choose(evidence:, **)
                return abstain(:invalid_task) unless @task

                max_options = Legion::Extensions::Agentic::Learning::PreferenceLearning::Helpers::Constants::MAX_OPTIONS
                return abstain(:invalid_options) unless @options && !@options.include?(nil) && @options.size.between?(1, max_options)
                return abstain(:invalid_scope) unless valid_scope?
                return abstain(:invalid_evidence) unless evidence.is_a?(Array)

                events = active_events(evidence)
                policy = Legion::Extensions::Agentic::Learning::Helpers::PreferenceSettings.current
                ranked = replay(events, policy)
                return abstain(:no_evidence, ranked: ranked) if events.empty?

                decision(events, ranked, policy)
              end

              private

              def label(value)
                return unless value.is_a?(String) || value.is_a?(Symbol)

                text = value.to_s
                text.dup.freeze if text.ascii_only? && LABEL.match?(text)
              end

              def identifier(value)
                return unless value.is_a?(String) || value.is_a?(Symbol) || value.is_a?(Integer)

                text = value.to_s
                text.dup.freeze if text.bytesize <= 256 && text.valid_encoding? && !text.strip.empty?
              end

              def valid_scope?
                (@agent_id.nil? && @identity.nil?) || (identifier(@agent_id) && identifier(@identity))
              end

              # Unmarked events must have been pre-scoped by the caller. When
              # either owner is supplied, both must match on every observation.
              def relevant?(event)
                return false unless label(event[:task]) == @task
                return false if event.key?(:source) && !%w[explicit human].include?(event[:source].to_s)
                return event[:agent_id].nil? && event[:identity].nil? if @agent_id.nil?

                identifier(event[:agent_id]) == @agent_id.to_s && identifier(event[:identity]) == @identity.to_s
              end

              # One immutable ID per receipt. A correction has its own ID and
              # replaces an active event in this task. Re-delivery cannot revive it.
              def active_events(evidence)
                seen = {}
                active = {}
                evidence.each do |raw|
                  next unless raw.is_a?(Hash)

                  # Admit known string or symbol keys without interning arbitrary input.
                  event = raw.transform_keys { |key| FIELDS.find { |field| field == key || field.to_s == key } || key }
                  next unless event.size == raw.size && relevant?(event)

                  id = identifier(event[:id])
                  next unless id && !seen.key?(id)

                  pair = preference(event)
                  next unless pair

                  seen[id] = true
                  previous = event[:supersedes]
                  next unless previous.nil? || active.delete(identifier(previous))

                  active[id] = pair
                  active.shift if active.size > WINDOW
                end
                active
              end

              # [winner, loser]. A missing side means a single action was rated.
              def preference(event)
                if event[:winner] || event[:loser]
                  return if event[:action] || event[:outcome]

                  winner = label(event[:winner])
                  loser = label(event[:loser])
                  return unless winner != loser && @options.include?(winner) && @options.include?(loser)

                  return [winner, loser]
                end

                action = label(event[:action])
                return unless @options.include?(action)

                case event[:outcome].to_s
                when 'accepted' then [action, nil]
                when 'rejected' then [nil, action]
                end
              end

              def replay(events, policy)
                engine = Legion::Extensions::Agentic::Learning::PreferenceLearning::Helpers::PreferenceEngine.new(policy: policy)
                ids = @options.to_h { |name| [name, engine.register_option(label: name, domain: @task).fetch(:id)] }
                events.each_value do |winner, loser|
                  engine.decay_all(rate: policy[:decision_decay])
                  if winner && loser
                    engine.record_comparison(winner_id: ids.fetch(winner), loser_id: ids.fetch(loser))
                  else
                    engine.record_feedback(option_id: ids.fetch(winner || loser), outcome: winner ? :accepted : :rejected)
                  end
                end
                ranked = engine.preferences_by_domain(domain: @task).map do |option|
                  name = option.fetch(:label)
                  { action: name, score: option[:preference_score].round(6), wins: option[:wins], losses: option[:losses],
                    evidence_ids: events.filter_map { |id, pair| id if pair.include?(name) } }
                end
                ranked.sort_by { |row| [-row[:score], row[:action]] }
              end

              def decision(events, ranked, policy)
                best, alternative = ranked
                action = best.fetch(:action)
                # A direct rejection invalidates earlier support for that action.
                recent = events.values.reverse.take_while { |winner, loser| winner || loser != action }
                return abstain(:insufficient_support, ranked: ranked, events: events) if recent.count { |winner, _| winner == action } < MIN_WINS

                baseline = [policy[:default_preference], alternative&.fetch(:score).to_f].max
                margin = (best[:score] - baseline).round(6)
                return abstain(:uncertain, ranked: ranked, events: events) if margin < MIN_MARGIN

                confidence = margin.fdiv(policy[:preference_ceiling] - policy[:default_preference]).clamp(0.0, 1.0)
                { status: :chosen, choice: action, reason: :human_preference, confidence: confidence.round(6),
                  ranked: ranked, evidence_ids: events.keys }
              end

              def abstain(reason, ranked: [], events: {})
                { status: :abstained, choice: nil, reason: reason, confidence: 0.0, ranked: ranked, evidence_ids: events.keys }
              end
            end
          end
        end
      end
    end
  end
end
