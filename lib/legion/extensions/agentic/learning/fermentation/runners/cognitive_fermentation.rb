# frozen_string_literal: true

require 'legion/logging'

module Legion
  module Extensions
    module Agentic
      module Learning
        module Fermentation
          module Runners
            module CognitiveFermentation
              include Legion::Logging::Helper
              include Legion::Extensions::Helpers::Lex if defined?(Legion::Extensions::Helpers::Lex)

              def create_substrate(substrate_type:, domain:, content: '', potency: nil,
                                   volatility: nil, engine: nil, **)
                started = ::Process.clock_gettime(::Process::CLOCK_MONOTONIC)
                eng = engine || @default_engine
                sub = eng.create_substrate(substrate_type: substrate_type, domain: domain,
                                           content: content, potency: potency, volatility: volatility)
                unless sub
                  log.warn('Substrate creation declined reason=invalid_type')
                  return { success: false, error: 'invalid substrate type' }
                end

                duration = ((::Process.clock_gettime(::Process::CLOCK_MONOTONIC) - started) * 1000).round(2)
                log.info("Substrate created stage=#{sub.stage} duration_ms=#{duration}")
                { success: true, substrate: sub.to_h }
              end

              def ferment(substrate_id:, rate: nil, engine: nil, **)
                eng = engine || @default_engine
                sub = eng.ferment(substrate_id: substrate_id,
                                  rate:         rate || Legion::Extensions::Agentic::Learning::Fermentation::Helpers::Constants::MATURATION_RATE)
                unless sub
                  log.warn('Fermentation declined reason=substrate_not_found')
                  return { success: false, error: 'substrate not found' }
                end

                log.debug("Substrate fermented stage=#{sub.stage} maturity=#{sub.maturity.round(3)}")
                { success: true, substrate: sub.to_h }
              end

              def catalyze(substrate_id:, catalyst_type:, engine: nil, **)
                eng = engine || @default_engine
                sub = eng.catalyze(substrate_id: substrate_id, catalyst_type: catalyst_type)
                unless sub
                  log.warn('Catalysis declined reason=unknown_substrate_or_catalyst')
                  return { success: false, error: 'substrate not found' }
                end

                log.debug("Substrate catalyzed potency=#{sub.potency.round(3)}")
                { success: true, substrate: sub.to_h }
              end

              def ferment_all(rate: nil, engine: nil, **)
                eng = engine || @default_engine
                started = ::Process.clock_gettime(::Process::CLOCK_MONOTONIC)
                eng.ferment_all!(rate: rate || Legion::Extensions::Agentic::Learning::Fermentation::Helpers::Constants::MATURATION_RATE)
                duration = ((::Process.clock_gettime(::Process::CLOCK_MONOTONIC) - started) * 1000).round(2)
                log.info("Fermentation cycle completed duration_ms=#{duration}")
                { success: true }
              end

              def list_ripe(engine: nil, **)
                eng = engine || @default_engine
                ripe = eng.ripe_substrates
                log.debug("Ripe substrates count=#{ripe.size}")
                { success: true, count: ripe.size, substrates: ripe.map(&:to_h) }
              end

              def fermentation_status(engine: nil, **)
                eng = engine || @default_engine
                report = eng.fermentation_report
                log.debug("Fermentation report substrates=#{report[:total_substrates]} batches=#{report[:total_batches]} ripe=#{report[:ripe_count]}")
                { success: true, **report }
              end
            end
          end
        end
      end
    end
  end
end
