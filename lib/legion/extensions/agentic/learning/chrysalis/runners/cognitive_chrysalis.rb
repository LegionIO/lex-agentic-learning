# frozen_string_literal: true

require 'legion/logging'
require 'legion/extensions/agentic/learning/chrysalis/helpers/constants'
require 'legion/extensions/agentic/learning/chrysalis/helpers/metamorphosis_engine'

module Legion
  module Extensions
    module Agentic
      module Learning
        module Chrysalis
          module Runners
            module CognitiveChrysalis
              extend self

              include Legion::Logging::Helper

              def create_chrysalis(chrysalis_type: :silk, content: '', engine: nil, **)
                engine ||= default_engine
                type = chrysalis_type.to_sym
                types = Legion::Extensions::Agentic::Learning::Chrysalis::Helpers::Constants::CHRYSALIS_TYPES
                return { success: false, reason: :invalid_type, valid_types: types } unless types.include?(type)

                log.debug "[cognitive_chrysalis] creating chrysalis type=#{type}"
                engine.create_chrysalis(chrysalis_type: type, content: content)
              end

              def create_cocoon(environment: 'default', temperature: 0.5, humidity: 0.5, engine: nil, **)
                engine ||= default_engine
                log.debug "[cognitive_chrysalis] creating cocoon environment=#{environment}"
                engine.create_cocoon(environment: environment, temperature: temperature, humidity: humidity)
              end

              def spin(chrysalis_id:, engine: nil, **)
                return { success: false, reason: :missing_chrysalis_id } if chrysalis_id.nil?

                engine ||= default_engine
                log.debug "[cognitive_chrysalis] spinning chrysalis=#{chrysalis_id}"
                engine.spin(chrysalis_id: chrysalis_id)
              end

              def enclose(chrysalis_id:, cocoon_id:, engine: nil, **)
                return { success: false, reason: :missing_chrysalis_id } if chrysalis_id.nil?
                return { success: false, reason: :missing_cocoon_id }    if cocoon_id.nil?

                engine ||= default_engine
                log.debug "[cognitive_chrysalis] enclosing chrysalis=#{chrysalis_id} in cocoon=#{cocoon_id}"
                engine.enclose(chrysalis_id: chrysalis_id, cocoon_id: cocoon_id)
              end

              def incubate(chrysalis_id:, engine: nil, **)
                return { success: false, reason: :missing_chrysalis_id } if chrysalis_id.nil?

                engine ||= default_engine
                log.debug "[cognitive_chrysalis] incubating chrysalis=#{chrysalis_id}"
                engine.incubate(chrysalis_id: chrysalis_id)
              end

              def incubate_all(engine: nil, **)
                engine ||= default_engine
                log.debug '[cognitive_chrysalis] incubating all eligible chrysalises'
                engine.incubate_all!
              end

              def emerge(chrysalis_id:, force: false, engine: nil, **)
                return { success: false, reason: :missing_chrysalis_id } if chrysalis_id.nil?

                engine ||= default_engine
                log.debug "[cognitive_chrysalis] emerging chrysalis=#{chrysalis_id} force=#{force}"
                if force
                  engine.force_emerge(chrysalis_id: chrysalis_id)
                else
                  engine.natural_emerge(chrysalis_id: chrysalis_id)
                end
              end

              def disturb(cocoon_id:, force: 0.1, engine: nil, **)
                return { success: false, reason: :missing_cocoon_id } if cocoon_id.nil?

                engine ||= default_engine
                log.debug "[cognitive_chrysalis] disturbing cocoon=#{cocoon_id} force=#{force}"
                engine.disturb_cocoon(cocoon_id: cocoon_id, force: force)
              end

              def list_chrysalises(engine: nil, **)
                engine ||= default_engine
                all = engine.instance_variable_get(:@chrysalises) || {}
                log.debug("Chrysalises listed count=#{all.size}")
                { success: true, chrysalises: all.values.map(&:to_h), count: all.size }
              end

              def metamorphosis_status(engine: nil, **)
                engine ||= default_engine
                report = engine.metamorphosis_report
                log.debug("Metamorphosis total=#{report[:total_chrysalises]} transforming=#{report[:transforming_count]} emerged=#{report[:butterflies_count]}")
                { success: true }.merge(report)
              end

              private

              def default_engine
                @default_engine ||= Legion::Extensions::Agentic::Learning::Chrysalis::Helpers::MetamorphosisEngine.new
              end
            end
          end
        end
      end
    end
  end
end
