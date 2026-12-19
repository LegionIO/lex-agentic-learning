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
end
