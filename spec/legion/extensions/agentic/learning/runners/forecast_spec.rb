# frozen_string_literal: true

require 'legion/extensions/agentic/learning/runners/forecast'

RSpec.describe Legion::Extensions::Agentic::Learning::Runners::Forecast do
  subject(:runner) { Object.new.extend(described_class) }

  let(:task) { 'release_review' }
  let(:repeated) { [episode(number: 1), episode(number: 2), episode(number: 3)] }

  def episode(number:, **fields)
    { id: "event:#{number}", task: task, conversation: "thread-#{number}", follow_up: 'sources', predicted: nil }.merge(fields)
  end

  def predict(history:, domain: task, **)
    runner.forecast_follow_up(task: domain, episodes: history)
  end

  describe '#forecast_follow_up' do
    it 'logs an independent support count and a decision without conversation or evidence IDs' do
      messages = []
      %i[debug info warn].each do |level|
        allow(runner.log).to receive(level) { |message| messages << [level, message] }
      end
      expect(predict(history: repeated)).to include(status: :predicted)
      expect(predict(history: [], domain: 'private input')).to include(reason: :invalid_task)
      expect(messages.map(&:first)).to eq(%i[debug info warn])
      expect(messages.first.last).to include('independent=3')
      expect(messages[1].last).to include('support=3', 'duration_ms=')
      expect(messages.inspect).not_to include('private input', 'event:1', 'thread-1')
    end

    it 'declares one local operation without exposing validation helpers or routes' do
      expect(described_class.public_instance_methods(false)).to eq([:forecast_follow_up])
      expect(described_class.methods(false)).to be_empty
      expect(described_class.skip_routes).to eq([:forecast_follow_up])
      expect(Legion::Extensions::Agentic::Learning.remote_invocable?).to be(false)
      expect(Legion::Extensions::Agentic::Learning.mcp_tools?).to be(false)
    end

    it 'returns the same prediction through the standalone Habit client and a hosted receiver' do
      client = Legion::Extensions::Agentic::Learning::Habit::Client.new
      expect(client.forecast_follow_up(task: task, episodes: repeated)).to eq(predict(history: repeated))
      expect(described_class.forecast_follow_up(task: task, episodes: repeated, trace_id: 'test')).to eq(predict(history: repeated))
    end

    it 'requires three independent observations and reports only supporting receipt IDs' do
      expect(predict(history: [])).to include(success: true, status: :abstained, reason: :insufficient_history, support: 0, opportunities: 0)
      expect(predict(history: repeated.first(2))).to include(status: :abstained, focus: nil, support: 2, opportunities: 2)
      expect(predict(history: repeated)).to eq(
        success: true, status: :predicted, reason: :repeated_sequence, focus: 'sources', support: 3, opportunities: 3,
        evidence_ids: %w[event:1 event:2 event:3], correct: 0, evaluated: 0
      )
    end

    it 'never counts another exchange in the same conversation or another copy of the same event' do
      first = episode(number: 1, predicted: 'sources')
      same_event = first.merge(conversation: 'another')
      same_conversation = first.merge(id: 'changed')
      expect(predict(history: [first, same_event, same_conversation, first])).to include(
        status: :abstained, support: 1, opportunities: 1, correct: 1, evaluated: 1
      )
    end

    it 'grades only recorded forecasts that have a subsequent, independently observed outcome' do
      rows = [episode(number: 1, predicted: 'examples'), episode(number: 2, predicted: :sources), episode(number: 3),
              episode(number: 4, predicted: 'sources', follow_up: nil), episode(number: 5, predicted: nil, follow_up: nil)]
      expect(predict(history: rows)).to include(focus: 'sources', support: 3, opportunities: 3, correct: 1, evaluated: 2)
    end

    it 'abstains immediately on disagreement and recovers on renewed support' do
      changed = repeated + [episode(number: 4, follow_up: :examples)]
      expect(predict(history: changed)).to include(status: :abstained, reason: :uncertain, evidence_ids: [])
      expect(predict(history: changed + [episode(number: 5)])[:focus]).to be_nil
      expect(predict(history: changed + [episode(number: 5), episode(number: 6)])).to include(
        focus: 'sources', support: 3, opportunities: 4, evidence_ids: %w[event:3 event:5 event:6]
      )
    end

    it 'switches to a new habit despite a long contrary history and scores misses honestly' do
      history = Array.new(30) { |i| episode(number: i) }
      %w[examples examples examples examples].each do |label|
        pending = predict(history: history)
        history << episode(number: history.size, follow_up: label, predicted: pending[:focus])
      end
      expect(predict(history: history)).to include(
        status: :predicted, focus: 'examples', support: 4, opportunities: 4,
        evidence_ids: %w[event:30 event:31 event:32 event:33], correct: 1, evaluated: 2
      )
    end

    it 'does not break a tie by recency alone' do
      history = [episode(number: 1), episode(number: 2), episode(number: 3, follow_up: 'summary'), episode(number: 4, follow_up: 'summary')]
      expect(predict(history: history)).to include(status: :abstained, reason: :uncertain, focus: nil, support: 2)
    end

    it 'scopes each task independently without allowing another task to displace observations' do
      debugging = repeated.map { |row| row.merge(task: :debugging, follow_up: 'reproduction') }
      expect(predict(history: debugging + repeated)).to eq(predict(history: repeated))
      expect(predict(history: repeated + debugging, domain: :debugging)[:focus]).to eq('reproduction')
      expect(predict(history: repeated, domain: :planning)[:focus]).to be_nil
    end

    it 'excludes generated, untrusted, raw and malformed records' do
      ignored = [
        episode(number: 1, source: :system), episode(number: 2, source: :tool), episode(number: 3, source: 'agent'),
        episode(number: 4, generated: true), episode(number: 5, role: 'assistant'), episode(number: 6, content: 'private text'),
        episode(number: 7, follow_up: 'private text'), episode(number: 8, follow_up: 'unknown_label'),
        episode(number: 9, predicted: 'unknown_label'), episode(number: 10, conversation: ''), episode(number: 11, conversation: 'contains spaces'),
        episode(number: 12, id: 'x' * 129), episode(number: 13, id: nil), episode(number: 14, 'id' => 'conflict'), nil, []
      ]
      expect(predict(history: ignored)).to eq(predict(history: []))
      expect(predict(history: ignored + repeated)).to eq(predict(history: repeated))
    end

    it 'fails closed on invalid tasks and oversized or malformed input' do
      expect(predict(history: repeated, domain: 'unexpected_task')).to include(success: false, status: :abstained, reason: :invalid_task)
      expect(predict(history: {})).to include(success: false, status: :abstained, reason: :invalid_history)
      expect(predict(history: Array.new(257) { |i| episode(number: i) })).to include(status: :abstained, reason: :invalid_history)
    end

    it 'accepts a raised episode budget while counting only independent evidence and citing at most four IDs' do
      rows = Array.new(300) { |index| episode(number: index + 1, predicted: 'sources').freeze }.freeze
      expect(predict(history: rows)).to include(success: false, reason: :invalid_history)
      policy = { max_episodes: 300, min_support: 300 }
      Legion::Settings.with_overlay(extensions: { agentic: { learning: { forecast: policy } } }) do
        report = predict(history: rows)
        expect(report).to include(
          success: true, status: :predicted, support: 300, opportunities: 300, evaluated: 300, correct: 300,
          evidence_ids: %w[event:297 event:298 event:299 event:300]
        )
        repeated_id = rows[-2].merge(id: rows[0][:id])
        repeated_thread = rows[-1].merge(conversation: rows[1][:conversation])
        expect(predict(history: rows.first(298) + [repeated_id, repeated_thread])).to include(
          status: :abstained, reason: :insufficient_history, support: 298, evaluated: 298, evidence_ids: []
        )
        expect(predict(history: rows)).to eq(report)
      end
      expect(predict(history: rows)).to include(success: false, reason: :invalid_history)
    end

    it 'limits the raw batch independently of retained evidence before counting duplicates' do
      rows = repeated + [repeated.first]
      Legion::Settings.with_overlay(extensions: { agentic: { learning: { forecast: { max_episodes: 3, input_limit: 4 } } } }) do
        expect(predict(history: rows)).to include(success: true, support: 3)
        expect(predict(history: rows + [repeated.last])).to include(success: false, reason: :invalid_history)
      end
    end

    it 'checks the raw size before scanning for independent episodes' do
      expect(Legion::Extensions::Agentic::Learning::Habit::Helpers::ForecastHistory).not_to receive(:independent_episodes)
      Legion::Settings.with_overlay(extensions: { agentic: { learning: { forecast: { max_episodes: 300 } } } }) do
        expect(predict(history: Array.new(301, repeated.first))).to include(success: false, reason: :invalid_history)
      end
    end

    it 'bounds array slicing by the available records even with very large valid thresholds' do
      policy = { max_episodes: 2**80, min_support: 2**80 }
      Legion::Settings.with_overlay(extensions: { agentic: { learning: { forecast: policy } } }) do
        expect(predict(history: repeated)).to include(status: :abstained, opportunities: 3, reason: :insufficient_history)
      end
    end

    it 'replays attributed human episodes across JSON serialization without holding a shared habit store' do
      history = repeated.map { |row| row.merge(source: :human).freeze }.freeze
      forecast = predict(history: history)
      expect(forecast[:focus]).to eq('sources')
      restored = Legion::JSON.load(Legion::JSON.dump(history))
      expect(predict(history: restored)).to eq(forecast)
      expect(predict(history: restored.map { |row| row.transform_keys(&:to_s) })).to eq(forecast)
      expect(predict(history: [])[:focus]).to be_nil
    end
  end

  describe 'forecast settings' do
    include_context 'isolated learning settings'

    let(:forecast) { learning[:forecast] }

    it 'uses only recent independent episodes after filtering replay and unrelated tasks' do
      rows = (1..4).map { |n| episode(number: n, predicted: n == 1 ? 'examples' : 'sources') }
      rows << rows.first << episode(number: 5, task: 'debugging')
      expect(predict(history: rows)).to include(evaluated: 4, correct: 3, support: 4)
      forecast[:max_episodes] = 3
      expect(predict(history: rows)).to include(evaluated: 3, correct: 3, evidence_ids: %w[event:2 event:3 event:4])
      expect(forecast).to eq(max_episodes: 3, min_support: 3, input_limit: 256, max_misses: 1, min_consecutive: 2)
      expect(predict(history: rows)).to eq(Legion::Extensions::Agentic::Learning::Habit::Client.new.forecast_follow_up(task: task, episodes: rows))
    end

    it 'uses configurable disagreement tolerance and always requires recent corroboration' do
      history = [episode(number: 1), episode(number: 2, follow_up: 'examples'), episode(number: 3), episode(number: 4)]
      expect(predict(history: history)).to include(status: :predicted, support: 3, opportunities: 4)
      forecast[:max_misses] = 0
      expect(predict(history: history)).to include(status: :abstained, support: 2, opportunities: 3)
      forecast.merge!(max_misses: 1, min_consecutive: 3)
      expect(predict(history: history)).to include(status: :abstained, support: 3, opportunities: 4)
      expect(predict(history: history + [episode(number: 5)])).to include(status: :predicted, support: 3)
    end

    it 'accepts a larger majority window without increasing the stored evidence count' do
      forecast.merge!(max_misses: 2, min_support: 4)
      history = [episode(number: 1), episode(number: 2), episode(number: 3, follow_up: 'examples'),
                 episode(number: 4, follow_up: 'summary'), episode(number: 5), episode(number: 6)]
      expect(predict(history: history)).to include(status: :predicted, support: 4, opportunities: 6, evidence_ids: %w[event:1 event:2 event:5 event:6])
      extra = [episode(number: 7), episode(number: 8), episode(number: 9)]
      expect(predict(history: history + extra)).to include(support: 5, opportunities: 6, evidence_ids: %w[event:6 event:7 event:8 event:9])
    end

    it 'honors support separately from habit maturity without expanding the GAIA receipt' do
      forecast[:min_support] = 5
      expect(predict(history: repeated)).to include(status: :abstained, reason: :insufficient_history)
      history = (1..6).map { |n| episode(number: n) }
      expect(predict(history: history)).to include(support: 6, opportunities: 6, evidence_ids: %w[event:3 event:4 event:5 event:6])
      forecast.merge!(min_support: 2, max_episodes: 2)
      expect(predict(history: repeated)).to include(status: :predicted, support: 2, evidence_ids: %w[event:2 event:3])
      expect(predict(history: repeated + [episode(number: 4, follow_up: 'examples')])).to include(status: :abstained, reason: :uncertain)
    end

    it 'rejects invalid or unreachable thresholds and bounds raw input even with a smaller working window' do
      [{ min_support: 1 }, { max_episodes: 1 }, { max_episodes: 2 }, { max_episodes: '4' }, { min_support: 2.0 }, { input_limit: 0 },
       { min_consecutive: 1 }, { min_consecutive: 4 }, { min_consecutive: 2.0 }, { max_misses: -1 }, { max_misses: 3 },
       { max_misses: false }, { max_episodes: nil }].each do |invalid|
        forecast.replace(Legion::Extensions::Agentic::Learning.default_settings[:forecast].merge(invalid))
        expect { predict(history: repeated) }.to raise_error(ArgumentError, /forecast\./)
      end
      forecast[:max_episodes] = 3
      expect(predict(history: Array.new(257, repeated.first))).to include(success: false, reason: :invalid_history)
    end
  end
end
