# frozen_string_literal: true

require 'open3'
require 'rbconfig'
require 'legion/extensions/agentic/learning/settings'

RSpec.describe Legion::Extensions::Agentic::Learning, '.settings' do
  it 'loads native logging when fermentation and plasticity run as standalone clients' do
    examples = {
      'fermentation' => 'Fermentation::Client.new.create_substrate(substrate_type: :raw_idea, domain: :general)',
      'plasticity'   => 'Plasticity::Client.new.create_pathway(label: "example")'
    }
    examples.each do |component, operation|
      code = "abort 'failed action' unless Legion::Extensions::Agentic::Learning::#{operation}[:success]"
      _output, error, status = Open3.capture3({ 'LEGION_DNS_BOOTSTRAP' => 'false' }, RbConfig.ruby, '-Ilib',
                                              "-rlegion/extensions/agentic/learning/#{component}", '-e', code)
      expect(status).to be_success, error
    end
  end

  it 'installs the extension defaults under the canonical nested path before discovery' do
    expect(described_class.settings).to equal(Legion::Settings[:extensions][:agentic][:learning])
    expect(Legion::Settings.get.merged_modules[:extensions][:agentic][:learning]).to eq(described_class.default_settings)
    expect(described_class.settings[:enabled]).to be(true)
    expect(described_class.settings[:curiosity]).to include(
      agenda_limit: 5, max_wonders: 20, report_limit: 5, detection_limit: 3, domain_balance_factor: 0.7,
      default_actual_gain: 0.5, reward_multiplier: 1.5, intensity_weights: { fullness: 0.3, salience: 0.4, explorable: 0.3 }
    )
    expect(described_class.settings[:turn_jobs]).to eq(max_pending: 16, queue_timeout: 30)
    expect(described_class.settings[:forecast]).to eq(max_episodes: 256, min_support: 3, input_limit: 256, max_misses: 1, min_consecutive: 2)
    expect(described_class.settings[:initiative_attempts]).to eq(report_limit: 128, input_limit: 128)
    expect(described_class.settings[:outcome_listener]).to eq(
      enabled: true, local_events_enabled: true, history_limit: 1000, default_difficulty: 0.5, success_confidence: 0.7, failure_confidence: 0.5,
      observer_source: 'system:task_observer', history_scan_limit: 4096
    )
  end

  it 'preserves partial host configuration and siblings when loading standalone and after a forced settings reload' do
    # Exercise first require in a fresh interpreter. No loader replacement or
    # cached require flags leak into the process running the rest of the suite.
    script = <<~SCRIPT
      require 'legion/settings'
      require 'tempfile'

      Tempfile.create(['learning', '.json']) do |file|
        settings = { write_to_apollo: false, curiosity: { agenda_limit: 0, max_wonders: 2, reward_multiplier: 0 }, forecast: { max_episodes: 9, max_misses: 0 },
                     preference_learning: { decay_rate: 0, max_options: 1, label_thresholds: { neutral: 0.3 } } }
        file.write(Legion::JSON.dump({ extensions: { agentic: { learning: settings, sibling: { enabled: true } } } }))
        file.flush
        Legion::Settings.load(config_file: file.path, force: true)
        require 'legion/extensions/agentic/learning/curiosity/client'
        curiosity = Legion::Extensions::Agentic::Learning::Curiosity::Client.new
        curiosity.generate_wonder(question: 'What changed?')
        raise 'standalone limit lost' unless curiosity.form_agenda[:agenda].empty?
        require 'legion/extensions/agentic/learning/habit/client'
        require 'legion/extensions/agentic/learning/preference_learning/helpers/strategy_choice'
        require 'legion/extensions/agentic/learning/outcome_listener/helpers/initiative_attempts'
        learning = Legion::Extensions::Agentic::Learning
        2.times do |pass|
          Legion::Settings.load(config_file: file.path, force: true) if pass.positive?
          raise 'sibling lost' unless Legion::Settings[:extensions][:agentic][:sibling][:enabled]
          questions = learning.settings[:curiosity]
          raise 'agenda setting lost' unless questions[:agenda_limit] == 0
          raise 'curiosity settings lost' unless questions.values_at(:max_wonders, :reward_multiplier, :default_actual_gain) == [2, 0, 0.5]
          raise 'false lost' unless learning.settings[:write_to_apollo] == false
          raise 'zero lost' unless learning.settings[:preference_learning][:decay_rate] == 0
          raise 'capacity lost' unless learning.settings[:preference_learning][:max_options] == 1
          raise 'label override lost' unless learning.settings[:preference_learning][:label_thresholds][:neutral] == 0.3
          raise 'nested defaults lost' unless learning.settings[:preference_learning][:label_thresholds][:preferred] == 0.6
          raise 'disagreement limit lost' unless learning.settings[:forecast][:max_misses] == 0
          raise 'window lost' unless learning.settings[:forecast][:max_episodes] == 9
          raise 'partial defaults lost' unless learning.settings[:forecast][:min_support] == 3
          raise 'defaults overwritten' unless learning.default_settings[:forecast][:max_episodes] == 256
        end
      end
    SCRIPT
    _output, error, status = Open3.capture3({ 'LEGION_DNS_BOOTSTRAP' => 'false' }, RbConfig.ruby, '-Ilib', '-e', script)
    expect(status).to be_success, error
  end

  it 'keeps parallel request overlays independent on a shared hosted runner and a nested client' do
    runner = Object.new.extend(Legion::Extensions::Agentic::Learning::Runners::Forecast)
    client = Legion::Extensions::Agentic::Learning::Habit::Client.new
    rows = %w[a b].map { |id| { task: 'planning', id: id, conversation: id, follow_up: 'summary' } }
    workers = [2, 3].map do |support|
      Thread.new do
        Legion::Settings.with_overlay(extensions: { agentic: { learning: { forecast: { min_support: support } } } }) do
          [runner, client].map { |receiver| receiver.forecast_follow_up(task: 'planning', episodes: rows)[:status] }
        end
      end
    end
    expect(workers.map(&:value)).to eq([%i[predicted predicted], %i[abstained abstained]])
    expect(described_class.settings[:forecast][:min_support]).to eq(3)
  end

  it 'rejects malformed sections before computing evidence or changing any model' do
    forecast = Legion::Extensions::Agentic::Learning::Habit::Client.new
    attempts = Legion::Extensions::Agentic::Learning::OutcomeListener::Helpers::InitiativeAttempts
    listener = Legion::Extensions::Agentic::Learning::OutcomeListener::Client.new
    invalid = { forecast: false, initiative_attempts: '1', outcome_listener: nil }
    Legion::Settings.with_overlay(extensions: { agentic: { learning: invalid } }) do
      expect { forecast.forecast_follow_up(task: 'planning', episodes: []) }.to raise_error(ArgumentError, /forecast/)
      expect { attempts.replay(scope: nil, history: [], agent_id: nil, identity: nil, generation: nil) }.to raise_error(ArgumentError, /initiative_attempts/)
      expect { listener.process_outcome(status: 'task.completed', function: 'run', runner_class: 'Worker') }.to raise_error(ArgumentError, /outcome_listener/)
      expect { listener.technical_outcomes }.to raise_error(ArgumentError, /outcome_listener/)
    end
  end
end
