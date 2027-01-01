# frozen_string_literal: true

require 'legion/logging'

module Legion
  module Extensions
    module Agentic
      module Learning
        module EpistemicCuriosity
          module Runners
            module EpistemicCuriosity
              include Legion::Logging::Helper
              include Legion::Extensions::Helpers::Lex if Legion::Extensions.const_defined?(:Helpers, false) &&
                                                          Legion::Extensions::Helpers.const_defined?(:Lex, false)

              def create_gap(question:, domain:, gap_type: :factual,
                             urgency: Legion::Extensions::Agentic::Learning::EpistemicCuriosity::Helpers::Constants::DEFAULT_URGENCY, **)
                result = engine.create_gap(question: question, domain: domain, gap_type: gap_type, urgency: urgency)
                if result[:created]
                  log.info "[epistemic_curiosity] gap created: id=#{result[:gap][:id]} domain=#{domain} type=#{gap_type}"
                else
                  log.debug "[epistemic_curiosity] gap not created: reason=#{result[:reason]}"
                end
                result
              end

              def explore_gap(gap_id:, **)
                result = engine.explore_gap(gap_id: gap_id)
                if result[:found]
                  gap = result[:gap]
                  log.debug "[epistemic_curiosity] explore: id=#{gap_id} explorations=#{gap[:explorations]} urgency=#{gap[:urgency]}"
                else
                  log.debug "[epistemic_curiosity] explore: id=#{gap_id} not found"
                end
                result
              end

              def satisfy_gap(gap_id:, amount: 0.3, **)
                result = engine.satisfy_gap(gap_id: gap_id, amount: amount)
                if result[:found]
                  gap = result[:gap]
                  log.debug "[epistemic_curiosity] satisfy: id=#{gap_id} satisfaction=#{gap[:satisfaction]} resolved=#{gap[:resolved]}"
                else
                  log.debug "[epistemic_curiosity] satisfy: id=#{gap_id} not found"
                end
                result
              end

              def resolve_gap(gap_id:, **)
                result = engine.resolve_gap(gap_id: gap_id)
                if result[:found]
                  log.info "[epistemic_curiosity] resolved: id=#{gap_id}"
                else
                  log.debug "[epistemic_curiosity] resolve: id=#{gap_id} not found"
                end
                result
              end

              def most_urgent_gaps(limit: 5, **)
                gaps = engine.most_urgent(limit: limit)
                log.debug "[epistemic_curiosity] most_urgent: limit=#{limit} returned=#{gaps.size}"
                { gaps: gaps.map(&:to_h), count: gaps.size }
              end

              def gaps_by_domain(domain:, **)
                gaps = engine.by_domain(domain)
                log.debug "[epistemic_curiosity] by_domain: domain=#{domain} count=#{gaps.size}"
                { gaps: gaps.map(&:to_h), count: gaps.size, domain: domain }
              end

              def gaps_by_type(gap_type:, **)
                gaps = engine.by_type(gap_type)
                log.debug "[epistemic_curiosity] by_type: gap_type=#{gap_type} count=#{gaps.size}"
                { gaps: gaps.map(&:to_h), count: gaps.size, gap_type: gap_type }
              end

              def decay_gaps(**)
                count = engine.decay_all
                log.debug "[epistemic_curiosity] decay cycle: gaps_updated=#{count}"
                { decayed: count }
              end

              def curiosity_report(**)
                report = engine.curiosity_report
                log.debug "[epistemic_curiosity] report: open=#{report[:open_gaps]} debt=#{report[:information_debt]}"
                report
              end

              def curiosity_status(**)
                open_count = engine.open_gaps.size
                resolved_count = engine.resolved_gaps.size
                log.debug("Knowledge gap status open=#{open_count} resolved=#{resolved_count}")
                {
                  total_gaps:             open_count + resolved_count,
                  open_gaps:              open_count,
                  resolved_gaps:          resolved_count,
                  information_debt:       engine.information_debt,
                  exploration_efficiency: engine.exploration_efficiency
                }
              end

              private

              def engine
                @engine ||= Legion::Extensions::Agentic::Learning::EpistemicCuriosity::Helpers::CuriosityEngine.new
              end
            end
          end
        end
      end
    end
  end
end
