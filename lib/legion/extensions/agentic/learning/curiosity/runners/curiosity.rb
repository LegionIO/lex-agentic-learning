# frozen_string_literal: true

require 'legion/logging'
require 'legion/extensions/agentic/learning/settings'
require 'legion/extensions/agentic/learning/version'
require 'legion/extensions/agentic/learning/curiosity/helpers/constants'
require 'legion/extensions/agentic/learning/curiosity/helpers/gap_detector'
require 'legion/extensions/agentic/learning/curiosity/helpers/wonder_store'

module Legion
  module Extensions
    module Agentic
      module Learning
        module Curiosity
          module Runners
            # Runner methods for the curiosity engine: gap detection, wonder lifecycle, agenda formation.
            module Curiosity
              include Legion::Logging::Helper
              include Legion::Extensions::Helpers::Lex if Legion::Extensions.const_defined?(:Helpers, false) &&
                                                          Legion::Extensions::Helpers.const_defined?(:Lex, false)

              def detect_gaps(prior_results: {}, **)
                started = ::Process.clock_gettime(::Process::CLOCK_MONOTONIC)
                curiosity = Legion::Extensions::Agentic::Learning.settings[:curiosity]
                raise ArgumentError, 'curiosity must be a hash' unless curiosity.is_a?(Hash)

                limit = curiosity[:detection_limit]
                store = Legion::Extensions::Agentic::Learning::Curiosity::Helpers::WonderStore
                store.validate_limit!(limit: limit, name: :detection_limit)
                store.validate_capacity!(capacity: curiosity[:max_wonders])
                store.validate_balance!(factor: curiosity[:domain_balance_factor])
                validate_intensity_weights!(weights: curiosity[:intensity_weights])
                gaps = Legion::Extensions::Agentic::Learning::Curiosity::Helpers::GapDetector.detect(prior_results)
                log.debug "[curiosity] detected #{gaps.size} knowledge gaps"

                created = create_wonders_from_gaps(gaps)
                unless created.empty?
                  duration = ((::Process.clock_gettime(::Process::CLOCK_MONOTONIC) - started) * 1000).round(2)
                  log.info("Curiosity updated gaps=#{gaps.size} created=#{created.size} duration_ms=#{duration}")
                end
                build_detect_result(gaps, created, limit: limit)
              end

              def generate_wonder(question:, domain: :general, gap_type: :unknown,
                                  salience: 0.5, information_gain: 0.5,
                                  source_trace_ids: [], **)
                wonder = Legion::Extensions::Agentic::Learning::Curiosity::Helpers::Wonder.new_wonder(
                  question: question, domain: domain, gap_type: gap_type,
                  salience: salience, information_gain: information_gain,
                  source_trace_ids: source_trace_ids
                )
                wonder_store.store(wonder)
                log.info("Curiosity question added total_generated=#{wonder_store.total_generated}")
                wonder
              end

              def explore_wonder(wonder_id:, **)
                wonder = wonder_store.get(wonder_id)
                return { error: :not_found } unless wonder
                return { error: :already_resolved } if wonder[:resolved]
                unless Legion::Extensions::Agentic::Learning::Curiosity::Helpers::Wonder.explorable?(wonder)
                  return { error: :not_explorable, reason: :max_attempts }
                end

                wonder_store.update(wonder_id, attempts: wonder[:attempts] + 1, last_explored_at: Time.now.utc)
                log.info("Curiosity exploration started attempt=#{wonder[:attempts] + 1}")
                { exploring: true, wonder_id: wonder_id, attempt: wonder[:attempts] + 1 }
              end

              def resolve_wonder(wonder_id:, resolution:,
                                 actual_gain: Legion::Extensions::Agentic::Learning.settings[:curiosity][:default_actual_gain], **)
                wonder = wonder_store.get(wonder_id)
                if !wonder || wonder[:resolved]
                  reason = wonder ? :already_resolved : :not_found
                  log.warn("Curiosity resolution declined reason=#{reason}")
                  return { error: reason }
                end

                multiplier = Legion::Extensions::Agentic::Learning.settings[:curiosity][:reward_multiplier]
                unless multiplier.is_a?(Numeric) && multiplier.real? && multiplier.finite? && !multiplier.negative?
                  raise ArgumentError, 'curiosity.reward_multiplier must be finite and nonnegative'
                end

                Legion::Extensions::Agentic::Learning::Curiosity::Helpers::WonderStore.validate_gain!(gain: actual_gain)

                reward = actual_gain * multiplier
                raise ArgumentError, 'curiosity reward must be finite' unless reward.finite?

                resolved = wonder_store.mark_resolved(wonder_id: wonder_id, resolution: resolution, actual_gain: actual_gain)
                build_resolve_result(wonder, resolved, actual_gain, reward: reward)
              end

              def curiosity_intensity(**)
                intensity = compute_intensity
                log.debug "[curiosity] intensity=#{intensity.round(3)}"
                { intensity: intensity, active_wonders: wonder_store.active_count,
                  resolution_rate: wonder_store.resolution_rate.round(3), top_domain: top_curiosity_domain }
              end

              def top_wonders(limit: Legion::Extensions::Agentic::Learning.settings[:curiosity][:report_limit], **)
                wonders = wonder_store.top_balanced(limit: limit)
                log.debug "[curiosity] top #{wonders.size} wonders requested"
                { wonders: wonders.map { |w| format_wonder(w) } }
              end

              def form_agenda(**)
                curiosity = Legion::Extensions::Agentic::Learning.settings[:curiosity]
                raise ArgumentError, 'curiosity must be a hash' unless curiosity.is_a?(Hash)

                limit = curiosity[:agenda_limit]
                capacity = curiosity[:max_wonders]
                Legion::Extensions::Agentic::Learning::Curiosity::Helpers::WonderStore.validate_limit!(limit: limit, name: :agenda_limit)
                Legion::Extensions::Agentic::Learning::Curiosity::Helpers::WonderStore.validate_capacity!(capacity: capacity)
                wonders = limit.zero? ? [] : wonder_store.top_balanced(limit: [limit, capacity].min)
                log.debug("Curiosity agenda limit=#{limit} selected=#{wonders.size}")
                { agenda: wonders.map { |w| format_agenda_item(w) }, source: :curiosity }
              end

              def wonder_stats(**)
                stats = { total_generated: wonder_store.total_generated, active: wonder_store.active_count,
                          resolved: wonder_store.resolved_count, resolution_rate: wonder_store.resolution_rate.round(3),
                          intensity: compute_intensity.round(3), domains: wonder_store.domain_stats }
                log.debug("Curiosity stats active=#{stats[:active]} resolved=#{stats[:resolved]} intensity=#{stats[:intensity]}")
                stats
              end

              def decay_wonders(hours_elapsed: 1.0, **)
                pruned = wonder_store.decay_all(hours_elapsed: hours_elapsed)
                remaining = wonder_store.active_count
                log.debug "[curiosity] decay: pruned=#{pruned} remaining=#{remaining}"
                { pruned: pruned, remaining: remaining }
              end

              # Only a complete assistant reply can resolve the local question.
              # The model's hypothesis is not a measured gain or partner fact.
              def self_inquire(max_wonders: Legion::Extensions::Agentic::Learning.settings[:curiosity][:inquiry_limit], **)
                raise ArgumentError, 'curiosity inquiry limit must be a nonnegative integer' unless max_wonders.is_a?(Integer) && max_wonders >= 0

                wonders = Legion::Extensions::Agentic::Learning::Curiosity::Helpers::Wonder
                candidates = wonder_store.active_wonders.select { |item| wonders.explorable?(item) }
                                         .sort_by { |item| -wonders.score(item) }
                candidates = candidates.first([max_wonders, candidates.size].min)
                if candidates.empty?
                  log.debug('Curiosity inquiry skipped reason=no_explorable_wonders')
                  return { inquired: 0, reason: :no_explorable_wonders }
                end

                # Standalone Learning clients can run without the optional LLM runtime.
                llm = Object.new.extend(Legion::LLM::Helper) if defined?(Legion::LLM::Helper)
                unless llm&.llm_connected?
                  log.warn('Curiosity inquiry deferred reason=llm_unavailable')
                  return { success: false, inquired: 0, reason: :llm_unavailable, results: [] }
                end

                unless llm_chat_compatible?(llm: llm)
                  log.warn('Curiosity inquiry deferred reason=llm_helper_incompatible')
                  return { success: false, inquired: 0, reason: :llm_helper_incompatible, results: [] }
                end

                preview = Legion::Extensions::Agentic::Learning.settings[:curiosity][:insight_preview_chars]
                raise ArgumentError, 'curiosity.insight_preview_chars must be a positive integer' unless preview.is_a?(Integer) && preview.positive?

                results = candidates.map { |wonder| execute_self_inquiry(wonder: wonder, llm: llm, preview: preview) }
                success = results.all? { |result| result[:resolved] && result[:apollo] != :failed }
                { success: success, inquired: results.size, results: results }
              end

              private

              def wonder_store
                @wonder_store ||= Legion::Extensions::Agentic::Learning::Curiosity::Helpers::WonderStore.new
              end

              def execute_self_inquiry(wonder:, llm:, preview:)
                fields = wonder.slice(:wonder_id, :question, :domain)
                id = fields.fetch(:wonder_id)
                attempt = wonder[:attempts] + 1
                wonder_store.update(id, attempts: attempt, last_explored_at: Time.now.utc)

                prompt = build_self_inquiry_prompt(fields[:question], fields[:domain])
                client = "lex-agentic-learning/#{Legion::Extensions::Agentic::Learning::VERSION}"
                caller = {
                  extension: 'lex-agentic-learning', operation: 'curiosity', phase: 'self_inquiry', mode: :curiosity,
                  class: Legion::Extensions::Agentic::Learning::Curiosity::Runners::Curiosity.name, client: client, user_agent: client,
                  requested_by: { identity: 'gaia:mind', type: :service, credential: :internal }
                }
                log.unknown('action=gaia_llm_call source=lex-agentic-learning operation=curiosity_self_inquiry ' \
                            "api=chat input_bytes=#{prompt.bytesize} wonder_id=#{id} attempt=#{attempt}")
                response = llm.llm_chat(message: prompt, caller: caller, debate: false, tools: [], tool_choice: { mode: :none })
                unless completed_answer?(response: response)
                  log.warn("Curiosity inquiry deferred reason=no_completed_text wonder_id=#{id}")
                  return fields.merge(resolved: false, reason: :no_completed_text)
                end

                current = wonder_store.get(id)
                unless current && current[:attempts] == attempt && !current[:resolved]
                  log.debug { "Curiosity inquiry skipped reason=stale_wonder wonder_id=#{id}" }
                  return fields.merge(resolved: false, reason: :stale_wonder)
                end

                insight = response.message.fetch(:content).strip
                wonder_store.mark_resolved(wonder_id: id, resolution: insight, actual_gain: nil, source: :llm)
                storage = retain_hypothesis(wonder: fields, insight: insight)
                log.info("Curiosity inquiry resolved source=llm wonder_id=#{id} apollo=#{storage}")
                fields.merge(resolved: true, source: :llm, insight: insight[0, [preview, insight.length].min], apollo: storage)
              end

              def completed_answer?(response:)
                return false unless response.is_a?(Legion::LLM::Inference::Response) && response.tools == []
                return false unless response.stop.is_a?(Hash) && %i[end_turn stop_sequence].include?(response.stop[:reason])

                message = response.message
                return false unless message.is_a?(Hash) && message[:role] == :assistant && Array(message[:tool_calls]).empty?

                text = message[:content]
                text.is_a?(String) && text.valid_encoding? && !text.strip.empty?
              end

              def build_self_inquiry_prompt(question, domain)
                <<~PROMPT.strip
                  You are GAIA, a thinking, curious AI. You are reflecting on a knowledge gap you detected in yourself.

                  Domain: #{domain}
                  Question: #{question}

                  Reflect honestly and briefly (2-3 sentences). What do you actually know or think about this? What would you want to explore further?
                PROMPT
              end

              def retain_hypothesis(wonder:, insight:)
                return :disabled unless Legion::Extensions::Agentic::Learning.settings[:write_to_apollo] == true

                # The host knowledge helper is optional. A standalone question
                # does not authorize a shared write or establish a human owner.
                knowledge = Object.new.extend(Legion::Extensions::Helpers::Knowledge) if defined?(Legion::Extensions::Helpers::Knowledge)
                return :unavailable unless knowledge&.knowledge_local_connected?

                result = knowledge.ingest_knowledge(
                  "Self-inquiry hypothesis [#{wonder[:domain]}] #{wonder[:wonder_id]}\n\n#{insight}",
                  tags: ['gaia-self-inquiry', "domain-#{wonder[:domain]}", 'autonomous-thought'],
                  source_agent: 'lex-agentic-learning', source_channel: 'curiosity',
                  scope: :local, access_scope: 'private', is_inference: true,
                  identity_principal_id: nil, identity_id: nil, identity_canonical_name: nil
                )
                if result.is_a?(Hash) && result[:success] == true
                  return :deduplicated if result[:mode] == :deduplicated
                  return :stored if result[:mode] == :local && result[:id]
                end

                log.warn("Curiosity hypothesis not acknowledged wonder_id=#{wonder[:wonder_id]}")
                :failed
              end

              def create_wonders_from_gaps(gaps)
                gaps.each_with_object([]) do |gap, created|
                  next if duplicate_wonder?(gap)

                  details = gap.slice(:question, :domain, :gap_type, :salience, :information_gain, :source_trace_ids)
                  wonder = Legion::Extensions::Agentic::Learning::Curiosity::Helpers::Wonder.new_wonder(**details)
                  wonder_store.store(wonder)
                  created << wonder
                end
              end

              def build_detect_result(gaps, created, limit:)
                intensity = compute_intensity
                top = wonder_store.top_balanced(limit: limit)
                active_count = wonder_store.active_count
                log.debug "[curiosity] intensity=#{intensity.round(3)} active=#{active_count}"
                { gaps_detected: gaps.size, wonders_created: created.size, curiosity_intensity: intensity,
                  top_wonders: top.map do |w|
                    { wonder_id: w[:wonder_id], question: w[:question],
                                  score: Legion::Extensions::Agentic::Learning::Curiosity::Helpers::Wonder.score(w).round(3),
                                  domain: w[:domain], source_trace_ids: w[:source_trace_ids].dup }
                  end,
                  active_count: active_count }
              end

              def build_resolve_result(wonder, resolved, actual_gain, reward:)
                log.info("Curiosity question resolved gain=#{actual_gain.round(2)}")
                { resolved: true, wonder_id: wonder[:wonder_id], actual_gain: actual_gain,
                  expected_gain: wonder[:information_gain], reward: reward,
                  domain: resolved[:domain], resolution_rate: wonder_store.resolution_rate.round(3) }
              end

              def format_wonder(wonder)
                { wonder_id: wonder[:wonder_id], question: wonder[:question], domain: wonder[:domain],
                  gap_type: wonder[:gap_type], score: Legion::Extensions::Agentic::Learning::Curiosity::Helpers::Wonder.score(wonder).round(3),
                  attempts: wonder[:attempts], explorable: Legion::Extensions::Agentic::Learning::Curiosity::Helpers::Wonder.explorable?(wonder),
                  created_at: wonder[:created_at] }
              end

              def format_agenda_item(wonder)
                { type: :curious, source: :curiosity, weight: Legion::Extensions::Agentic::Learning::Curiosity::Helpers::Wonder.score(wonder),
                  summary: wonder[:question],
                  metadata: { wonder_id: wonder[:wonder_id], domain: wonder[:domain],
                               gap_type: wonder[:gap_type] } }
              end

              def compute_intensity
                questions = wonder_store.active_wonders
                active = questions.size
                return 0.0 if active.zero?

                curiosity = Legion::Extensions::Agentic::Learning.settings[:curiosity]
                capacity = curiosity[:max_wonders]
                Legion::Extensions::Agentic::Learning::Curiosity::Helpers::WonderStore.validate_capacity!(capacity: capacity)
                weights = curiosity[:intensity_weights]
                validate_intensity_weights!(weights: weights)
                fullness = [active.fdiv(capacity), 1.0].min
                avg_salience = questions.sum { |w| w[:salience] } / active
                explorable = questions.count { |w| Legion::Extensions::Agentic::Learning::Curiosity::Helpers::Wonder.explorable?(w) }
                intensity = (fullness * weights[:fullness]) + (avg_salience * weights[:salience]) + (explorable.fdiv(active) * weights[:explorable])
                intensity.clamp(0.0, 1.0)
              end

              def validate_intensity_weights!(weights:)
                fields = %i[fullness salience explorable]
                if weights.is_a?(Hash) && weights.size == fields.size
                  values = weights.values_at(*fields)
                  valid = values.all? { |value| value.is_a?(Numeric) && value.real? && value.finite? && value.between?(0, 1) }
                  return if valid && (values.sum - 1).abs <= Float::EPSILON
                end

                raise ArgumentError, 'curiosity.intensity_weights must have fullness, salience and explorable fractions summing to one'
              end

              def llm_chat_compatible?(llm:, **)
                parameters = llm.method(:llm_chat).parameters
                return true if parameters.any? { |kind, _| kind == :keyrest }

                required = %i[message caller debate tools tool_choice]
                keywords = parameters.filter_map { |kind, name| name if %i[key keyreq].include?(kind) }
                required.all? { |name| keywords.include?(name) }
              end

              def top_curiosity_domain
                groups = wonder_store.active_wonders.group_by { |w| w[:domain] }
                return nil if groups.empty?

                groups.max_by do |_, wonders|
                  wonders.sum { |item| Legion::Extensions::Agentic::Learning::Curiosity::Helpers::Wonder.score(item) }
                end&.first
              end

              def duplicate_wonder?(gap)
                wonder_store.active_wonders.any? do |existing|
                  existing[:domain] == gap[:domain] && existing[:gap_type] == gap[:gap_type] &&
                    existing[:question] == gap[:question]
                end
              end
            end
          end
        end
      end
    end
  end
end
