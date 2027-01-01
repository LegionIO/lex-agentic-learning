# frozen_string_literal: true

require 'legion/logging'

module Legion
  module Extensions
    module Agentic
      module Learning
        module Plasticity
          module Runners
            module CognitivePlasticity
              include Legion::Extensions::Agentic::Learning::Plasticity::Helpers::Constants

              include Legion::Logging::Helper
              include Legion::Extensions::Helpers::Lex if defined?(Legion::Extensions::Helpers::Lex)

              def create_pathway(label:, engine: nil, pathway_type: :synaptic, initial_strength: 0.3, **)
                started = ::Process.clock_gettime(::Process::CLOCK_MONOTONIC)
                eng = engine || default_engine
                pathway = eng.create_pathway(label: label, pathway_type: pathway_type,
                                             initial_strength: initial_strength)
                duration = ((::Process.clock_gettime(::Process::CLOCK_MONOTONIC) - started) * 1000).round(2)
                log.info("Pathway created strength=#{pathway.strength.round(3)} duration_ms=#{duration}")
                { success: true, pathway: pathway.to_h }
              end

              def strengthen_pathway(pathway_id:, engine: nil, amount: STRENGTHENING_RATE, **)
                eng = engine || default_engine
                result = eng.strengthen_pathway(pathway_id: pathway_id, amount: amount)
                unless result
                  log.warn('Pathway strengthening declined reason=not_found')
                  return { success: false, error: 'pathway not found' }
                end

                log.debug("Pathway strengthened strength=#{result.strength.round(3)} activations=#{result.activation_count}")
                { success: true, pathway: result.to_h }
              end

              def weaken_pathway(pathway_id:, engine: nil, amount: STRENGTHENING_RATE, **)
                eng = engine || default_engine
                result = eng.weaken_pathway(pathway_id: pathway_id, amount: amount)
                unless result
                  log.warn('Pathway weakening declined reason=not_found')
                  return { success: false, error: 'pathway not found' }
                end

                log.debug("Pathway weakened strength=#{result.strength.round(3)}")
                { success: true, pathway: result.to_h }
              end

              def rejuvenate_pathway(pathway_id:, engine: nil, amount: 0.1, **)
                eng = engine || default_engine
                result = eng.rejuvenate_pathway(pathway_id: pathway_id, amount: amount)
                unless result
                  log.warn('Pathway rejuvenation declined reason=not_found')
                  return { success: false, error: 'pathway not found' }
                end

                log.debug("Pathway rejuvenated plasticity=#{result.plasticity.round(3)}")
                { success: true, pathway: result.to_h }
              end

              def enter_critical_period(engine: nil, **)
                eng = engine || default_engine
                eng.enter_critical_period!
                log.info('Plasticity critical period started')
                { success: true, critical_period: true }
              end

              def exit_critical_period(engine: nil, **)
                eng = engine || default_engine
                eng.exit_critical_period!
                log.info('Plasticity critical period ended')
                { success: true, critical_period: false }
              end

              def prune_weak_pathways(engine: nil, **)
                eng = engine || default_engine
                started = ::Process.clock_gettime(::Process::CLOCK_MONOTONIC)
                pruned = eng.prune_weak_pathways!
                duration = ((::Process.clock_gettime(::Process::CLOCK_MONOTONIC) - started) * 1000).round(2)
                log.info("Pathway pruning completed removed=#{pruned} duration_ms=#{duration}")
                { success: true, pruned_count: pruned }
              end

              def strongest_pathways(engine: nil, limit: 5, **)
                eng = engine || default_engine
                pathways = eng.strongest_pathways(limit: limit).map(&:to_h)
                log.debug("Strongest pathways count=#{pathways.size}")
                { success: true, pathways: pathways, count: pathways.size }
              end

              def plasticity_report(engine: nil, **)
                eng = engine || default_engine
                report = eng.plasticity_report
                log.debug("Plasticity report pathways=#{report[:total_pathways]} average_plasticity=#{report[:average_plasticity]}")
                { success: true, report: report }
              end

              private

              def default_engine
                @default_engine ||= Legion::Extensions::Agentic::Learning::Plasticity::Helpers::PlasticityEngine.new
              end
            end
          end
        end
      end
    end
  end
end
