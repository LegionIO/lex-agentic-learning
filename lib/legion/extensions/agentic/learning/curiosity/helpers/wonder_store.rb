# frozen_string_literal: true

require 'legion/extensions/agentic/learning/settings'
require 'legion/extensions/agentic/learning/curiosity/helpers/wonder'

module Legion
  module Extensions
    module Agentic
      module Learning
        module Curiosity
          module Helpers
            # In-memory priority queue for wonder items with domain balancing and decay.
            class WonderStore
              attr_reader :resolved_count, :total_generated

              def self.validate_capacity!(capacity:, **)
                return if capacity.is_a?(Integer) && capacity.positive?

                raise ArgumentError, 'curiosity.max_wonders must be a positive integer'
              end

              def self.validate_limit!(limit:, name:, **)
                return if limit.is_a?(Integer) && limit >= 0

                raise ArgumentError, "curiosity.#{name} must be a nonnegative integer"
              end

              def self.validate_balance!(factor:, **)
                return if factor.is_a?(Numeric) && factor.real? && factor.finite? && factor.between?(0, 1)

                raise ArgumentError, 'curiosity.domain_balance_factor must be a fraction'
              end

              def self.validate_gain!(gain:, **)
                return if gain.is_a?(Numeric) && gain.real? && gain.finite?

                raise ArgumentError, 'curiosity.default_actual_gain and actual_gain must be finite numbers'
              end

              def initialize
                @wonders = {}
                @resolved_count = 0
                @total_generated = 0
                @domain_resolution_rates = Hash.new { |h, k| h[k] = { resolved: 0, total: 0 } }
              end

              def store(wonder)
                prune_if_full
                @wonders[wonder[:wonder_id]] = wonder
                @total_generated += 1
                @domain_resolution_rates[wonder[:domain]][:total] += 1
                wonder
              end

              def get(wonder_id)
                @wonders[wonder_id]
              end

              def update(wonder_id, attrs)
                wonder = @wonders[wonder_id]
                return nil unless wonder

                @wonders[wonder_id] = wonder.merge(attrs)
              end

              def delete(wonder_id)
                @wonders.delete(wonder_id)
              end

              def active_wonders
                @wonders.values.reject { |w| w[:resolved] }
              end

              def resolved_wonders
                @wonders.values.select { |w| w[:resolved] }
              end

              def top(limit: Legion::Extensions::Agentic::Learning.settings[:curiosity][:report_limit], exclude_domains: [], **)
                self.class.validate_limit!(limit: limit, name: :report_limit)
                active_wonders
                  .reject { |w| exclude_domains.include?(w[:domain]) }
                  .sort_by { |w| -Legion::Extensions::Agentic::Learning::Curiosity::Helpers::Wonder.score(w) }
                  .first([limit, @wonders.size].min)
              end

              def top_balanced(limit: Legion::Extensions::Agentic::Learning.settings[:curiosity][:report_limit], **)
                self.class.validate_limit!(limit: limit, name: :report_limit)
                return [] if limit.zero?

                factor = Legion::Extensions::Agentic::Learning.settings[:curiosity][:domain_balance_factor]
                self.class.validate_balance!(factor: factor)
                active = active_wonders
                domain_counts = active.group_by { |w| w[:domain] }.transform_values(&:size)
                max_domain = domain_counts.values.max

                active
                  .sort_by do |w|
                    domain_penalty = domain_counts[w[:domain]].fdiv(max_domain) * factor
                    -(Legion::Extensions::Agentic::Learning::Curiosity::Helpers::Wonder.score(w) - domain_penalty)
                  end
                  .first([limit, @wonders.size].min)
              end

              def by_domain(domain)
                active_wonders.select { |w| w[:domain] == domain.to_sym }
              end

              def mark_resolved(wonder_id:, resolution:,
                                actual_gain: Legion::Extensions::Agentic::Learning.settings[:curiosity][:default_actual_gain], source: nil, **)
                wonder = @wonders[wonder_id]
                return nil unless wonder

                self.class.validate_gain!(gain: actual_gain) unless actual_gain.nil?

                result = wonder.merge(resolved: true, resolution: resolution, actual_gain: actual_gain)
                result[:resolution_source] = source if source
                @wonders[wonder_id] = result
                @resolved_count += 1
                @domain_resolution_rates[wonder[:domain]][:resolved] += 1
                @wonders[wonder_id]
              end

              def decay_all(hours_elapsed: 1.0)
                pruned = 0
                @wonders.each do |id, wonder|
                  next if wonder[:resolved]

                  decayed = Legion::Extensions::Agentic::Learning::Curiosity::Helpers::Wonder.decay_salience(wonder, hours_elapsed: hours_elapsed)
                  if decayed[:salience] <= 0.0 || Legion::Extensions::Agentic::Learning::Curiosity::Helpers::Wonder.stale?(decayed)
                    @wonders.delete(id)
                    pruned += 1
                  else
                    @wonders[id] = decayed
                  end
                end
                pruned
              end

              def count
                @wonders.size
              end

              def active_count
                active_wonders.size
              end

              def domain_stats
                stats = Hash.new { |h, k| h[k] = { active: 0, resolved: 0 } }
                @wonders.each_value do |w|
                  key = w[:resolved] ? :resolved : :active
                  stats[w[:domain]][key] += 1
                end
                stats
              end

              def resolution_rate
                return 0.0 if @total_generated.zero?

                @resolved_count.to_f / @total_generated
              end

              def domain_resolution_rate(domain)
                rates = @domain_resolution_rates[domain.to_sym]
                return 0.0 if rates[:total].zero?

                rates[:resolved].to_f / rates[:total]
              end

              private

              def prune_if_full
                capacity = Legion::Extensions::Agentic::Learning.settings[:curiosity][:max_wonders]
                self.class.validate_capacity!(capacity: capacity)
                active = active_wonders
                return if active.size < capacity

                excess = active.size - capacity + 1
                # Preserve the original first-in tie break when a lower limit evicts several questions.
                lowest = active.each_with_index.min_by(excess) do |item, index|
                  [Legion::Extensions::Agentic::Learning::Curiosity::Helpers::Wonder.score(item), index]
                end
                lowest.each { |pair| @wonders.delete(pair.first[:wonder_id]) }
              end
            end
          end
        end
      end
    end
  end
end
